// Independent QA of Root's real manager/cache/player composition. No native
// engine, audio device, prebuilt ready model, or reused actual data root.
import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:client_runtime/client_runtime.dart';
import 'package:client_shell/client_shell.dart';
import 'package:learning_core/learning_core.dart';
import 'package:learning_playback/learning_playback.dart';
import 'package:playback_core/playback_core.dart';

import 'client_narration_controller_test.dart' as original;
import 'runtime_integration_test.dart' show TestSystem;
import '../../learning_core/test/wav_fixture.dart';

final class OpenFact {
  OpenFact(this.item, this.token, this.uri, this.bytes);
  final PlaybackItem item;
  final PlaybackToken token;
  final Uri uri;
  final Uint8List bytes;
  Duration get duration {
    final header = ByteData.sublistView(bytes);
    return Duration(
      milliseconds:
          (bytes.length - 44) * 1000 ~/ header.getUint32(28, Endian.little),
    );
  }
}

final class SeekFact {
  SeekFact(this.position, this.token, this.id);
  final Duration position;
  final PlaybackToken token;
  final int id;
}

final class ObservedFileEngine implements PlaybackEngineAdapter {
  final stream = StreamController<EngineEvent>.broadcast(sync: true);
  final opens = <OpenFact>[], seeks = <SeekFact>[];
  late Future<Uri> Function(PlaybackItem) resolve;
  late PlaybackSnapshot Function() current;
  Future<bool> Function(PlaybackToken)? playGuard;
  RandomAccessFile? reader;
  PlaybackToken? readerToken;
  int playCalls = 0, allowedPlays = 0, pauseCalls = 0, stopCalls = 0;
  bool autoStop = true, autoPause = true, autoSeek = false;
  @override
  Stream<EngineEvent> get events => stream.stream;
  @override
  Future<void> open(PlaybackItem item, PlaybackToken token) async {
    final uri = await resolve(item);
    final bytes = await File.fromUri(uri).readAsBytes();
    // A real read handle remains owned until a matching observed Stop.
    reader = await File.fromUri(uri).open(mode: FileMode.read);
    readerToken = token;
    opens.add(OpenFact(item, token, uri, bytes));
  }

  @override
  Future<void> play(PlaybackToken token) async {
    playCalls++;
    if (await playGuard?.call(token) ?? true) allowedPlays++;
  }

  @override
  Future<void> pause(PlaybackToken token) async {
    pauseCalls++;
    if (autoPause) stream.add(EngineStateChanged(token, PlaybackActual.paused));
  }

  @override
  Future<void> stop(PlaybackToken token) async {
    stopCalls++;
    if (readerToken != null && !readerToken!.sameSession(token)) return;
    if (autoStop) await observeStop(token);
  }

  Future<void> observeStop(PlaybackToken token) async {
    if (readerToken != null && !readerToken!.sameSession(token)) return;
    final held = reader;
    reader = null;
    readerToken = null;
    await held?.close();
    stream.add(EngineStateChanged(token, PlaybackActual.idle));
    stream.add(EngineProgress(token, position: Duration.zero));
  }

  @override
  Future<void> seek(
    Duration position,
    PlaybackToken token,
    int requestId,
  ) async {
    final fact = SeekFact(position, token, requestId);
    seeks.add(fact);
    if (autoSeek) settle(fact);
  }

  void settle(SeekFact fact) => stream.add(
    EngineSeekSettled(fact.token, requestId: fact.id, position: fact.position),
  );
  void loaded(PlaybackToken token, Duration duration) {
    stream.add(EngineStateChanged(token, PlaybackActual.paused));
    stream.add(
      EngineProgress(token, position: Duration.zero, duration: duration),
    );
  }

  void actual(PlaybackActual value) =>
      stream.add(EngineStateChanged(current().token, value));
  void progress(Duration position) =>
      stream.add(EngineProgress(current().token, position: position));
}

final class LostOpenAcknowledgement implements Playback {
  LostOpenAcknowledgement(this.real, this.engine);
  final Playback real;
  final ObservedFileEngine engine;
  bool throwOnce = true;
  @override
  PlaybackSnapshot get current => real.current;
  @override
  Stream<PlaybackSnapshot> get snapshots => real.snapshots;
  @override
  Future<CommandResult> dispatch(PlaybackCommand command) async {
    final result = await real.dispatch(command);
    if (command is Open && throwOnce) {
      throwOnce = false;
      await original.until(() => engine.opens.isNotEmpty);
      throw StateError('synthetic ACK lost after actual file reader opened');
    }
    return result;
  }
}

final class Integration {
  Integration(
    this.h,
    this.engine,
    this.system,
    this.player,
    this.cache,
    this.formalCache,
    this.coordinator,
    this.manager,
    this.runtime,
    this.suspensionCalls,
  );
  final original.Harness h;
  final ObservedFileEngine engine;
  final TestSystem system;
  final PlaybackController player;
  final NarrationPreviewCache cache;
  final FilePlayableCache formalCache;
  final LearningPlaybackCoordinator coordinator;
  final ClientNarrationPreviewController manager;
  final ShiyuClientRuntime runtime;
  final int Function() suspensionCalls;
  static Future<Integration> open({
    PlayableCachePathGuard? guard,
    bool lostAck = false,
  }) async {
    final h = await original.Harness.open(configured: true);
    final session = await h.controller.openCandidate(h.id);
    await session.prepareSavedNarration();
    await h.controller.drain();
    await h.learning.drainNarrationOperations();
    session.disposeView();
    h.controller.retire();
    expect(
      (await h.learning.readCandidateNarration(h.id)).operation!.state,
      NarrationOperationState.attached,
    );
    expect(await h.learning.listVersions(), isEmpty);
    await Directory('${h.root.path}/playable-cache').create();
    final cache = NarrationPreviewCache(
      root: Directory('${h.root.path}/playable-cache/narration-preview'),
      learning: h.learning,
      pathGuard: guard,
    );
    final formal = FilePlayableCache(
      root: Directory('${h.root.path}/playable-cache'),
      materials: h.materials,
      learning: h.learning,
    );
    final engine = ObservedFileEngine(), system = TestSystem();
    final player = PlaybackController(engine: engine, system: system);
    engine.current = () => player.current;
    engine.resolve = (item) => NarrationPreviewCache.isPreviewItem(item)
        ? cache.resolveForEngine(item)
        : formal.resolveForEngine(item);
    final coordinator = LearningPlaybackCoordinator(
      learning: h.learning,
      playback: player,
      mediaCache: formal,
      readinessTimeout: const Duration(milliseconds: 400),
    );
    var suspended = 0;
    final manager = ClientNarrationPreviewController(
      learning: h.learning,
      playback: lostAck ? LostOpenAcknowledgement(player, engine) : player,
      cache: cache,
      suspendFormalPlayback: () {
        suspended++;
        return coordinator.suspendForReadOnly(preserveProgress: true);
      },
      observationTimeout: const Duration(milliseconds: 160),
    );
    engine.playGuard = manager.allowsNativePlay;
    final runtime = ShiyuClientRuntime.attach(
      materials: h.materials,
      learning: h.learning,
      playback: player,
      coordinator: coordinator,
      beforeOpenLearning: () => manager.stop(),
    );
    return Integration(
      h,
      engine,
      system,
      player,
      cache,
      formal,
      coordinator,
      manager,
      runtime,
      () => suspended,
    );
  }

  Future<CandidateNarrationProjection> get projection =>
      h.learning.readCandidateNarration(h.id);
  Future<void> openPreview([String view = 'qa-view-a']) async {
    final allowedBefore = engine.allowedPlays;
    final count = engine.opens.length,
        pending = manager.open(viewId: view, expected: await projection);
    await original.until(() => engine.opens.length > count);
    final fact = engine.opens.last;
    engine.loaded(player.current.token, fact.duration);
    await pending;
    // Core ACK is earlier than its native-like beforePlay permit/readback work.
    await original.until(() => engine.allowedPlays > allowedBefore);
    await Future<void>.delayed(Duration.zero);
  }

  Future<LearningVersion> formalVersion() async {
    final draft = await h.materials.createDraft(
      title: 'Independent synthetic formal version',
      text: '自造正式版，用于位置隔离。',
    );
    final source = await h.materials.confirmVersion(
      materialId: draft.materialId,
      expectedRevision: draft.revision,
    );
    final artifact = await h.materials.importArtifact(
      pcmTone(const Duration(seconds: 2), sampleRate: 16000),
    );
    const provenance = ContentProvenance(
      origin: ContentOrigin.synthetic,
      reference: 'fixture:n3-independent-formal',
    );
    return h.learning.createVersion(
      materialVersionId: source.versionId,
      sentences: const [
        LearningSentenceInput(
          english: 'An independent formal edition.',
          translation: '独立正式版本。',
        ),
      ],
      textProvenance: provenance,
      media: LearningMediaInput(
        artifact: artifact,
        provenance: provenance,
        timings: [
          const SentenceTiming(sentenceIndex: 0, startMs: 0, endMs: 2000),
        ],
      ),
    );
  }

  Future<void> openFormal(LearningVersion version) async {
    final count = engine.opens.length, pending = runtime.openLearning(version);
    await original.until(() => engine.opens.length > count);
    engine.loaded(player.current.token, engine.opens.last.duration);
    // Formal restore may issue a seek to its persisted position.
    engine.autoSeek = true;
    await pending;
  }

  Future<void> close() async {
    engine.autoStop = true;
    engine.autoSeek = true;
    manager.retire();
    await manager.drain();
    cache.retire();
    await cache.drain();
    await runtime.detach();
    await coordinator.close();
    await player.dispose();
    await engine.reader?.close();
    await engine.stream.close();
    await system.stream.close();
    await h.close();
    // Preserve every new root, including failed runs. No old actual data touched.
  }
}

void main() {
  test(
    'foreign scope projection cannot suspend formal source or open preview',
    () async {
      final f = await Integration.open();
      try {
        final real = await f.projection;
        final foreign = CandidateNarrationProjection(
          scope: NarrationScope(scopeId: 'f' * 32, ownerId: real.scope.ownerId),
          candidate: real.candidate,
          hasDurableLocalChoice: real.hasDurableLocalChoice,
          selection: real.selection,
          operation: real.operation,
          resultDigest: real.resultDigest,
          attachedRevision: real.attachedRevision,
        );
        await expectLater(
          f.manager.open(viewId: 'foreign', expected: foreign),
          throwsA(isA<NarrationPreviewException>()),
        );
        expect(f.suspensionCalls(), 0);
        expect(f.engine.opens, isEmpty);
        expect(f.engine.playCalls, 0);
        expect(f.manager.view.value.phase, NarrationPreviewPhase.idle);
      } finally {
        await f.close();
      }
    },
  );
  test('double click opening the same current preview merges one Future and actual Open', () async {
    final f = await Integration.open();
    try {
      final state = await f.projection;
      final first = f.manager.open(viewId: 'double', expected: state),
          second = f.manager.open(viewId: 'double', expected: state);
      expect(identical(first, second), isTrue);
      await original.until(() => f.engine.opens.isNotEmpty);
      f.engine.loaded(f.player.current.token, f.engine.opens.last.duration);
      await Future.wait([first, second]);
      expect(f.engine.opens.length, 1);
      expect(f.suspensionCalls(), 1);
      expect(await f.h.learning.listVersions(), isEmpty);
    } finally {
      await f.close();
    }
  });
  test('explicit attached preview reads real cache and events, never creates a version or checkpoint', () async {
    final f = await Integration.open();
    try {
      expect(f.engine.opens, isEmpty);
      expect(f.engine.playCalls, 0);
      await f.openPreview();
      expect(f.manager.view.value.phase, NarrationPreviewPhase.ready);
      expect(f.engine.playCalls, 1);
      expect(f.engine.allowedPlays, 1);
      expect(
        f.player.current.actual,
        PlaybackActual.paused,
        reason: 'Play acceptance is not observed playback',
      );
      f.engine.actual(PlaybackActual.playing);
      f.engine.progress(const Duration(milliseconds: 120));
      expect(
        f.manager.view.value.snapshot!.position,
        const Duration(milliseconds: 120),
      );
      f.engine.autoPause = false;
      await f.manager.pause(viewId: 'qa-view-a');
      expect(f.manager.view.value.snapshot!.actual, PlaybackActual.playing);
      f.engine.actual(PlaybackActual.paused);
      await f.manager.seek(
        viewId: 'qa-view-a',
        position: const Duration(milliseconds: 500),
      );
      await original.until(() => f.engine.seeks.isNotEmpty);
      expect(f.player.current.position, const Duration(milliseconds: 120));
      f.engine.settle(f.engine.seeks.last);
      expect(
        f.manager.view.value.snapshot!.position,
        const Duration(milliseconds: 500),
      );
      final blob = (await f.h
          .persisted())['candidates'][f.h.id]['narrationBinding']['audioRef'];
      expect(f.engine.opens.single.bytes.length, blob['byteLength']);
      final state = await f.projection;
      final permit = await f.h.learning.prepareNarrationPreview(
        candidateId: f.h.id,
        expectedRevision: state.candidate.revision,
        resultDigest: state.resultDigest!,
      );
      final originalAudio = await f.h.learning.readNarrationPreview(permit);
      expect(
        f.engine.opens.single.bytes,
        orderedEquals(originalAudio.wavBytes),
      );
      expect(
        (f.engine.opens.single.bytes.length - 44) ~/ 2,
        originalAudio.frameCount,
      );
      expect(await f.h.learning.listVersions(), isEmpty);
      expect((await f.h.persisted())['checkpoints'], isEmpty);
    } finally {
      await f.close();
    }
  });
  test('same-tick revoke before active admission clears opening without opening media', () async {
    final f = await Integration.open();
    try {
      final opening = f.manager.open(
        viewId: 'pre-active',
        expected: await f.projection,
      );
      final stop = f.manager.invalidate(
        candidateId: f.h.id,
        viewId: 'pre-active',
      );
      await opening;
      await stop;
      expect(f.engine.opens, isEmpty);
      expect(f.manager.view.value.phase, NarrationPreviewPhase.idle);
      expect(await f.h.learning.listVersions(), isEmpty);
    } finally {
      await f.close();
    }
  });
  test('unobserved Stop retains real file reader and blocks next source until explicit retry', () async {
    final f = await Integration.open();
    try {
      await f.openPreview();
      f.engine.autoStop = false;
      await expectLater(
        f.manager.stop(viewId: 'qa-view-a'),
        throwsA(isA<NarrationPreviewException>()),
      );
      expect(f.manager.view.value.phase, NarrationPreviewPhase.unknown);
      expect(f.engine.reader, isNotNull);
      expect(
        await f.engine.reader!.length(),
        f.engine.opens.last.bytes.length,
        reason: 'unknown stop retains an actual usable file handle',
      );
      final count = f.engine.opens.length;
      await expectLater(
        f.manager.open(viewId: 'blocked-view', expected: await f.projection),
        throwsA(isA<NarrationPreviewException>()),
      );
      expect(f.engine.opens.length, count);
      expect(f.engine.reader, isNotNull);
      final stops = f.engine.stopCalls,
          retry = f.manager.stop(viewId: 'blocked-view');
      await original.until(() => f.engine.stopCalls > stops);
      await f.engine.observeStop(f.player.current.token);
      await retry;
      expect(f.engine.reader, isNull);
      expect(f.manager.view.value.phase, NarrationPreviewPhase.idle);
    } finally {
      await f.close();
    }
  });
  test('lost Open acknowledgement after accepted real reader never drops unsafe authority', () async {
    final f = await Integration.open(lostAck: true);
    try {
      f.engine.autoStop = false;
      await expectLater(
        f.manager.open(viewId: 'lost-ack', expected: await f.projection),
        throwsStateError,
      );
      expect(f.engine.opens.length, 1);
      expect(f.engine.reader, isNotNull);
      expect(f.manager.view.value.phase, NarrationPreviewPhase.unknown);
      final count = f.engine.opens.length;
      await expectLater(
        f.manager.open(viewId: 'next-after-lost', expected: await f.projection),
        throwsA(isA<NarrationPreviewException>()),
      );
      expect(f.engine.opens.length, count);
      f.engine.autoStop = true;
      await f.manager.stop(viewId: 'next-after-lost');
      expect(f.engine.reader, isNull);
    } finally {
      await f.close();
    }
  });
  test('new system Pause between Open and loaded cannot be overwritten by preview auto Play', () async {
    final f = await Integration.open();
    try {
      final opening = f.manager.open(
        viewId: 'paused-open',
        expected: await f.projection,
      );
      await original.until(() => f.engine.opens.isNotEmpty);
      f.system.stream.add(
        SystemMediaCommand(f.player.current.token, const Pause()),
      );
      f.engine.loaded(f.player.current.token, f.engine.opens.last.duration);
      await opening;
      expect(f.engine.playCalls, 0);
      expect(f.player.current.intent, PlaybackIntent.paused);
      expect(f.manager.view.value.phase, NarrationPreviewPhase.ready);
    } finally {
      await f.close();
    }
  });
  test('system Pause during ended rewind prevents a late Play after position observation', () async {
    final f = await Integration.open();
    try {
      await f.openPreview();
      f.engine.progress(const Duration(milliseconds: 800));
      f.engine.actual(PlaybackActual.ended);
      final plays = f.engine.playCalls,
          replay = f.manager.play(viewId: 'qa-view-a');
      await original.until(() => f.engine.seeks.isNotEmpty);
      f.system.stream.add(
        SystemMediaCommand(f.player.current.token, const Pause()),
      );
      f.engine.progress(Duration.zero);
      await replay;
      expect(f.engine.playCalls, plays);
      expect(f.player.current.intent, PlaybackIntent.paused);
    } finally {
      await f.close();
    }
  });
  test(
    'old view cannot revoke or stop the newer real preview source',
    () async {
      final f = await Integration.open();
      try {
        await f.openPreview('first');
        await f.openPreview('second');
        final token = f.player.current.token, reader = f.engine.reader;
        await f.manager.invalidate(candidateId: f.h.id, viewId: 'first');
        await f.manager.stop(viewId: 'first');
        expect(f.player.current.token, token);
        expect(identical(f.engine.reader, reader), isTrue);
        expect(f.manager.view.value.viewId, 'second');
      } finally {
        await f.close();
      }
    },
  );
  test('permit expiry after actual Open but before loaded prevents Play without retire', () async {
    final f = await Integration.open();
    try {
      final opening = f.manager
          .open(viewId: 'late-loaded', expected: await f.projection)
          .then<Object?>((_) => null, onError: (Object e) => e);
      await original.until(() => f.engine.opens.isNotEmpty);
      final state = await f.projection;
      await f.h.learning.reviseCandidate(
        candidateId: f.h.id,
        expectedRevision: state.candidate.revision,
        sentences: const [
          LearningSentenceInput(
            english: 'The permit is now stale.',
            translation: '使先前许可失效。',
          ),
        ],
      );
      f.engine.loaded(f.player.current.token, f.engine.opens.last.duration);
      expect(await opening, isA<NarrationPreviewException>());
      expect(f.engine.playCalls, 0);
      expect(f.engine.reader, isNull);
      expect(await f.h.learning.listVersions(), isEmpty);
    } finally {
      await f.close();
    }
  });
  test('permit invalidated during cache IO cannot Open or Play and drain waits the writer', () async {
    final entered = Completer<void>(), release = Completer<void>();
    var held = false;
    final f = await Integration.open(
      guard: (entity) async {
        if (!held && entity is File && entity.path.endsWith('.wav')) {
          held = true;
          entered.complete();
          await release.future;
        }
      },
    );
    try {
      final opening = f.manager
          .open(viewId: 'stale-cache', expected: await f.projection)
          .then<Object?>((_) => null, onError: (Object e) => e);
      await entered.future.timeout(const Duration(seconds: 3));
      final state = await f.projection;
      await f.h.learning.reviseCandidate(
        candidateId: f.h.id,
        expectedRevision: state.candidate.revision,
        sentences: const [
          LearningSentenceInput(
            english: 'Invalidates this permit.',
            translation: '使许可失效。',
          ),
        ],
      );
      var drained = false;
      f.manager.retire();
      final drain = f.manager.drain().then((_) => drained = true);
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(drained, isFalse);
      release.complete();
      await opening;
      await drain;
      expect(f.engine.opens, isEmpty);
      expect(f.engine.playCalls, 0);
    } finally {
      if (!release.isCompleted) release.complete();
      await f.close();
    }
  });
  test('preview saves formal observed progress and returns to that fixed version paused', () async {
    final f = await Integration.open();
    try {
      final version = await f.formalVersion();
      await f.openFormal(version);
      await f.runtime.command(version, const Play());
      f.engine.actual(PlaybackActual.playing);
      f.engine.progress(const Duration(milliseconds: 650));
      await f.openPreview();
      final checkpoint = await f.h.learning.restoreProgress(
        version.binding.learningVersionId,
      );
      expect(checkpoint!.position, const Duration(milliseconds: 650));
      expect(f.player.current.item!.itemId, startsWith('narration-preview:'));
      final checkpointBefore = (await f.h.persisted())['checkpoints'];
      f.engine.progress(const Duration(milliseconds: 200));
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect((await f.h.persisted())['checkpoints'], checkpointBefore);
      final plays = f.engine.playCalls;
      await f.openFormal(version);
      expect(f.player.current.item!.itemId, version.binding.learningVersionId);
      expect(f.player.current.intent, PlaybackIntent.paused);
      expect(f.engine.playCalls, plays);
      expect(f.player.current.position, const Duration(milliseconds: 650));
    } finally {
      await f.close();
    }
  });
  test('real review dirty, mutation and dispose synchronously fence their exact preview sessions', () async {
    final f = await Integration.open();
    final controller = ClientNarrationController(
      learning: f.h.learning,
      previewOwner: f.manager,
      pollInterval: const Duration(milliseconds: 20),
    );
    final session = await controller.openCandidate(f.h.id);
    try {
      final opening = session.previewStart();
      await original.until(() => f.engine.opens.isNotEmpty);
      f.engine.loaded(f.player.current.token, f.engine.opens.last.duration);
      await opening;
      final plays = f.engine.playCalls;
      session.editingChanged(true);
      await controller.drain();
      expect(f.engine.reader, isNull);
      session.editingChanged(false);
      expect(f.engine.playCalls, plays);
      expect(await f.h.learning.listVersions(), isEmpty);
      final again = session.previewStart();
      await original.until(() => f.engine.opens.length == 2);
      f.engine.loaded(f.player.current.token, f.engine.opens.last.duration);
      await again;
      session.disposeView();
      await controller.drain();
      expect(f.engine.reader, isNull);
      expect(await f.h.learning.listVersions(), isEmpty);
    } finally {
      session.disposeView();
      controller.retire();
      await controller.drain();
      await f.close();
    }
  });
}
