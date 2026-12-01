import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:learning_core/learning_core.dart';
import 'package:material_core/material_core.dart';
import 'package:playback_core/playback_core.dart';

import '../lib/learning_playback.dart';
import '../../learning_core/test/wav_fixture.dart';

void check(bool ok, String reason) {
  if (!ok) throw StateError(reason);
}

Future<Object?> outcome(Future<Object?> future) => future.then<Object?>(
  (v) => v,
  onError: (Object error, StackTrace _) => error,
);
Future<Object> errorOf(Future<Object?> future) async {
  final value = await outcome(future);
  if (value is Exception || value is Error) return value!;
  throw StateError('expected refusal, got $value');
}

bool code(Object? value, LearningPlaybackErrorCode code) =>
    value is LearningPlaybackException && value.code == code;

final class Gate implements NarrationResourceGate {
  @override
  Future<void> requireAvailable({
    required NarrationSnapshot snapshot,
    required NarrationVoiceConfig voiceConfig,
    required NarrationProcessingChoice processingChoice,
  }) async {
    check(
      snapshot.sentences.single.english == 'An original cache sample.',
      'synthetic source only',
    );
  }
}

final class Worker implements NarrationWorker {
  @override
  Future<NarrationWorkerOutput> run(
    NarrationWorkerInput input, {
    required Future<void> stopRequested,
  }) async => NarrationWorkerOutput(
    wavBytes: pcmTone(const Duration(milliseconds: 800), sampleRate: 16000),
    actualEngineId: input.voiceConfig.engineFamily,
    actualVoiceId: input.voiceConfig.voiceId,
    actualVoiceName: input.voiceConfig.voiceName,
    actualCulture: 'en-US',
    terminalEvidence: NarrationWorkerTerminalEvidence(
      runId: input.runId,
      workerBuildSha256: input.voiceConfig.helperBuildSha256,
      processExitCode: 0,
      processExited: true,
      stdoutEof: true,
      stderrEof: true,
      outputClosed: true,
      writersSettled: true,
    ),
  );
}

final class Lab {
  Lab(this.root, this.materials, this.learning, this.permit, this.cacheRoot);
  final Directory root, cacheRoot;
  final FileMaterialStore materials;
  final FileLearningStore learning;
  final NarrationPreviewPermit permit;
  NarrationPreviewCache? cache;
  final releases = <Completer<void>>[];
  static Future<Lab> open() async {
    final root = await Directory.systemTemp.createTemp(
      'shiyu-n3-preview-cache-',
    );
    final materials = await FileMaterialStore.open(
      root: Directory('${root.path}/materials'),
      trustedOwnerId: 'synthetic-preview-cache-owner',
    );
    final draft = await materials.createDraft(
      title: 'Original cache fixture',
      text: '原创缓存机制样本。',
    );
    final source = await materials.confirmVersion(
      materialId: draft.materialId,
      expectedRevision: draft.revision,
    );
    final learning = await FileLearningStore.open(
      root: Directory('${root.path}/learning'),
      materials: materials,
      narrationResourceGate: Gate(),
      narrationWorker: Worker(),
    );
    final received = await learning.receiveCandidate(
      sender: const CandidateSender(
        integrationId: 'synthetic-cache',
        transport: CandidateTransport.controlledTest,
      ),
      input: LearningCandidateInput(
        materialId: source.materialId,
        materialVersionId: source.versionId,
        sourceTextSha256: sha256.convert(utf8.encode(source.text)).toString(),
        deliveryId: 'synthetic-cache-fixture',
        sentences: const [
          LearningSentenceInput(
            english: 'An original cache sample.',
            translation: '原创缓存样本。',
          ),
        ],
        declaration: const SourceDeclaration(
          preparation: 'Synthetic PCM mechanism only; no speech executed.',
        ),
      ),
    );
    final p = await learning.prepare(
      NarrationPrepareRequest(
        candidateId: received.candidateId,
        expectedRevision: 1,
        requestId: 'synthetic-cache-prepare',
        voiceConfig: NarrationVoiceConfig(
          engineFamily: 'SyntheticPCM',
          runtimeIdentity: 'no-engine-executed',
          runtimeEvidenceSha256: 'a' * 64,
          voiceId: 'synthetic-voice-id',
          voiceName: 'Synthetic fixture',
          helperBuildSha256: 'b' * 64,
        ),
        processingChoice: NarrationProcessingChoice(
          usePurpose: NarrationUsePurpose.originalSyntheticPrivateTest,
          rightsEvidence: 'Original synthetic fixture',
          disclosureId: 'synthetic-cache-v1',
        ),
      ),
    );
    await learning.drainNarrationOperations();
    final q = await learning.read(p.operationId);
    await learning.runNarration(
      operationId: q.operationId,
      expectedOperationRevision: q.revision,
    );
    await learning.drainNarrationOperations();
    final view = await learning.readCandidateNarration(received.candidateId);
    final permit = await learning.prepareNarrationPreview(
      candidateId: received.candidateId,
      expectedRevision: view.candidate.revision,
      resultDigest: view.resultDigest!,
    );
    final parent = Directory('${root.path}/playable-cache');
    await parent.create();
    return Lab(
      root,
      materials,
      learning,
      permit,
      Directory('${parent.path}/narration-preview'),
    );
  }

  NarrationPreviewCache create({
    PlayableCachePathGuard? guard,
    Directory? at,
  }) => cache = NarrationPreviewCache(
    root: at ?? cacheRoot,
    learning: learning,
    pathGuard: guard,
  );
  Future<Map<String, String>> authorityBytes() async => {
    for (final e in await root.list(recursive: true).toList())
      if (e is File &&
          [
            'learning.json',
            'learning.bak',
            'manifest.json',
            'manifest.bak',
            'store.marker',
          ].contains(e.path.replaceAll('\\', '/').split('/').last))
        e.path: sha256.convert(await e.readAsBytes()).toString(),
  };
  Future<void> close() async {
    for (final release in releases) {
      if (!release.isCompleted) release.complete();
    }
    cache?.retire();
    try {
      await cache?.drain();
    } catch (_) {
      /* Each failure is independently asserted by its test. */
    }
    await learning.close();
    await materials.close();
    // Preserve all new synthetic roots, including failed/cache evidence.
  }
}

final class GuardBarrier {
  bool enabled = false, used = false;
  final entered = Completer<void>(), release = Completer<void>();
  Future<void> call(FileSystemEntity path) async {
    if (enabled && !used && path is File && path.path.endsWith('.wav')) {
      used = true;
      entered.complete();
      await release.future;
    }
  }
}

final class WriteBarrier extends IOOverrides {
  final entered = Completer<void>(), release = Completer<void>();
  Object? error;
  @override
  File createFile(String path) {
    final file = super.createFile(path);
    return path.endsWith('.wav') ? BarrierFile(file, this) : file;
  }
}

final class BarrierFile implements File {
  BarrierFile(this.inner, this.barrier);
  final File inner;
  final WriteBarrier barrier;
  @override
  String get path => inner.path;
  @override
  Uri get uri => inner.uri;
  @override
  File get absolute => inner.absolute;
  @override
  Directory get parent => inner.parent;
  @override
  Future<String> resolveSymbolicLinks() => inner.resolveSymbolicLinks();
  @override
  Future<File> create({bool recursive = false, bool exclusive = false}) =>
      inner.create(recursive: recursive, exclusive: exclusive);
  @override
  Future<int> length() => inner.length();
  @override
  Future<Uint8List> readAsBytes() => inner.readAsBytes();
  @override
  Future<File> writeAsBytes(
    List<int> bytes, {
    FileMode mode = FileMode.write,
    bool flush = false,
  }) async {
    if (!barrier.entered.isCompleted) barrier.entered.complete();
    await barrier.release.future;
    if (barrier.error != null)
      Error.throwWithStackTrace(barrier.error!, StackTrace.current);
    return inner.writeAsBytes(bytes, mode: mode, flush: flush);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Future<void> main() async {
  var passed = 0, failed = 0;
  Future<void> run(String name, Future<void> Function(Lab) body) async {
    final lab = await Lab.open();
    try {
      await body(lab).timeout(const Duration(seconds: 20));
      passed++;
      stdout.writeln('PASS $name');
    } catch (error) {
      failed++;
      stderr.writeln('FAIL $name: $error');
    } finally {
      await lab.close();
    }
  }

  await run(
    'guarded prepare reads actual bytes and leaves all business authority unchanged',
    (lab) async {
      final guards = <String>[];
      final before = await lab.authorityBytes();
      final cache = lab.create(
        guard: (path) {
          guards.add(path.path);
        },
      );
      final prepared = await cache.prepare(lab.permit),
          uri = await cache.resolveForEngine(
            (await cache.prepare(lab.permit)).item,
          );
      final bytes = await File.fromUri(uri).readAsBytes();
      check(
        NarrationPreviewCache.isPreviewItem(prepared.item) &&
            prepared.item.itemRevision == lab.permit.resultDigest &&
            prepared.item.kind == MediaKind.audio &&
            sha256.convert(bytes).toString() == prepared.audioSha256 &&
            bytes.length == 44 + prepared.frameCount * 2 &&
            prepared.timings.single.endFrame == prepared.frameCount,
        'cache/media binding mismatch',
      );
      check(
        guards.contains(lab.cacheRoot.parent.path) &&
            guards.contains(lab.cacheRoot.path),
        'missing parent/root guard',
      );
      check(
        jsonEncode(before) == jsonEncode(await lab.authorityBytes()) &&
            (await lab.learning.listVersions()).isEmpty,
        'preview wrote a version checkpoint or manifest',
      );
    },
  );
  await run(
    'fresh opaque items reuse immutable audio bytes without duplicate files',
    (lab) async {
      final cache = lab.create(),
          a = await cache.prepare(lab.permit),
          b = await cache.prepare(lab.permit);
      final ua = await cache.resolveForEngine(a.item),
          ub = await cache.resolveForEngine(b.item);
      check(
        a.item.itemId != b.item.itemId &&
            ua == ub &&
            (await lab.cacheRoot
                        .list()
                        .where((p) => p is File && p.path.endsWith('.wav'))
                        .toList())
                    .length ==
                1,
        'same validated cache bytes should not grow one file per button click',
      );
    },
  );
  await run(
    'unknown preview namespace and forged item never fall back to formal media',
    (lab) async {
      final cache = lab.create(), p = await cache.prepare(lab.permit);
      var formalCalls = 0;
      Future<Uri> router(PlaybackItem item) {
        if (NarrationPreviewCache.isPreviewItem(item))
          return cache.resolveForEngine(item);
        formalCalls++;
        throw StateError('formal resolver must not be called');
      }

      final bad = PlaybackItem(
        ownerId: p.item.ownerId,
        itemId: 'narration-preview:../unknown',
        itemRevision: p.item.itemRevision,
        kind: MediaKind.audio,
      );
      final error = await errorOf(Future.sync(() => router(bad)));
      check(
        code(error, LearningPlaybackErrorCode.bindingMismatch) &&
            formalCalls == 0,
        'unknown prefix escaped resolver',
      );
      final wrongOwner = PlaybackItem(
        ownerId: 'other-owner',
        itemId: p.item.itemId,
        itemRevision: p.item.itemRevision,
        kind: MediaKind.audio,
      );
      check(
        code(
          await errorOf(Future.sync(() => cache.resolveForEngine(wrongOwner))),
          LearningPlaybackErrorCode.ownerMismatch,
        ),
        'cache accepted wrong owner',
      );
      await cache.resolveForEngine(p.item);
    },
  );
  await run(
    'revoke closes lookup synchronously without deleting possibly open bytes',
    (lab) async {
      final cache = lab.create(),
          p = await cache.prepare(lab.permit),
          uri = await cache.resolveForEngine(p.item);
      cache.revoke(p.item);
      check(
        code(
              await errorOf(Future.sync(() => cache.resolveForEngine(p.item))),
              LearningPlaybackErrorCode.bindingMismatch,
            ) &&
            await File.fromUri(uri).exists(),
        'revoke either accepted late lookup or deleted player source',
      );
      await cache.drain();
    },
  );
  await run(
    'cache corruption is refused and never overwritten while a player might read',
    (lab) async {
      final cache = lab.create(),
          p = await cache.prepare(lab.permit),
          file = File.fromUri(await cache.resolveForEngine(p.item));
      final changed = await file.readAsBytes();
      changed[44] ^= 255;
      await file.writeAsBytes(changed, flush: true);
      final first = await errorOf(cache.resolveForEngine(p.item));
      check(
        code(first, LearningPlaybackErrorCode.cacheCorrupt),
        'bad cache was accepted',
      );
      await errorOf(cache.prepare(lab.permit));
      check(
        sha256.convert(await file.readAsBytes()).toString() ==
            sha256.convert(changed).toString(),
        'corrupt source was silently replaced',
      );
      check(
        identical(await errorOf(cache.drain()), first),
        'drain replaced original corruption error',
      );
    },
  );
  await run('root creation requires an existing approved parent', (lab) async {
    final missing = Directory('${lab.root.path}/missing-parent/preview');
    final cache = lab.create(at: missing);
    check(
      code(
            await errorOf(cache.prepare(lab.permit)),
            LearningPlaybackErrorCode.cacheCorrupt,
          ) &&
          !await missing.parent.exists(),
      'cache recursively created an unapproved domain',
    );
  });
  await run(
    'retire does not complete drain until an actual cache writer ends',
    (lab) async {
      final barrier = WriteBarrier(), cache = lab.create();
      lab.releases.add(barrier.release);
      await IOOverrides.runZoned(() async {
        final pending = outcome(cache.prepare(lab.permit));
        await barrier.entered.future;
        cache.retire();
        var drained = false;
        final draining = cache.drain().then((_) => drained = true);
        await Future<void>.delayed(const Duration(milliseconds: 40));
        check(!drained, 'writer released before actual completion');
        barrier.release.complete();
        final result = await pending;
        await draining;
        check(
          code(result, LearningPlaybackErrorCode.closed) && drained,
          'retired writer published a new preview',
        );
      }, createFile: barrier.createFile);
    },
  );
  await run(
    'a real IO failure and its original identity survive prepare and drain',
    (lab) async {
      final barrier = WriteBarrier(),
          cache = lab.create(),
          original = const FileSystemException('synthetic cache write failure');
      barrier.error = original;
      lab.releases.add(barrier.release);
      barrier.release.complete();
      await IOOverrides.runZoned(() async {
        check(
          identical(await errorOf(cache.prepare(lab.permit)), original),
          'prepare normalized original IO failure',
        );
        check(
          identical(await errorOf(cache.drain()), original),
          'drain swallowed/replaced original IO failure',
        );
      }, createFile: barrier.createFile);
    },
  );
  await run(
    'revoke during pending resolver prevents late URI and retains its source',
    (lab) async {
      final barrier = GuardBarrier(),
          cache = lab.create(guard: barrier.call),
          p = await cache.prepare(lab.permit);
      lab.releases.add(barrier.release);
      barrier.enabled = true;
      final resolving = outcome(cache.resolveForEngine(p.item));
      await barrier.entered.future;
      cache.revoke(p.item);
      var drained = false;
      final draining = cache.drain().then((_) => drained = true);
      await Future<void>.delayed(const Duration(milliseconds: 40));
      check(!drained, 'resolver drain completed early');
      barrier.release.complete();
      check(
        code(await resolving, LearningPlaybackErrorCode.closed),
        'revoked lookup returned late URI',
      );
      await draining;
      check(
        (await lab.cacheRoot.list().toList()).isNotEmpty,
        'revoke deleted source bytes',
      );
    },
  );
  await run(
    'Core edit during file verification invalidates resolver without changing formal progress',
    (lab) async {
      final barrier = GuardBarrier(),
          cache = lab.create(guard: barrier.call),
          p = await cache.prepare(lab.permit);
      lab.releases.add(barrier.release);
      barrier.enabled = true;
      final resolving = outcome(cache.resolveForEngine(p.item));
      await barrier.entered.future;
      final current = await lab.learning.readCandidateNarration(
        lab.permit.candidateId,
      );
      await lab.learning.reviseCandidate(
        candidateId: current.candidate.candidateId,
        expectedRevision: current.candidate.revision,
        sentences: const [
          LearningSentenceInput(
            english: 'An original cache sample.',
            translation: '中文已更新。',
          ),
        ],
      );
      barrier.release.complete();
      final error = await resolving;
      check(
        code(error, LearningPlaybackErrorCode.bindingMismatch) &&
            (await lab.learning.listVersions()).isEmpty,
        'invalid Core permit still resolved or manufactured a formal version',
      );
      await cache.drain();
    },
  );
  await run(
    'active registry is bounded and revoke frees admission without deleting cached bytes',
    (lab) async {
      final cache = lab.create(), items = <PreparedNarrationPreview>[];
      for (var i = 0; i < NarrationPreviewCache.maxActivePreviews; i++) {
        items.add(await cache.prepare(lab.permit));
      }
      final full = await errorOf(cache.prepare(lab.permit));
      check(
        code(full, LearningPlaybackErrorCode.notReady),
        'registry limit not enforced',
      );
      cache.revoke(items.first.item);
      final next = await cache.prepare(lab.permit);
      check(
        next.item.itemId != items.first.item.itemId &&
            (await lab.cacheRoot.list().where((p) => p is File).toList())
                    .length ==
                1,
        'revoke did not free registry or grew duplicate cache',
      );
      await cache.drain();
    },
  );
  stdout.writeln(
    'RESULT passed=$passed failed=$failed total=${passed + failed}',
  );
  if (failed > 0) exitCode = 1;
}
