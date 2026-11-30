import 'dart:convert';
import 'dart:io';
import 'dart:async';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:material_core/material_core.dart';

import '../lib/learning_core.dart';
import 'narration_operation_regression.dart' as n1;
import 'wav_fixture.dart';

final class SyntheticWorker implements NarrationWorker {
  int calls = 0;
  NarrationWorkerInput? input;
  bool block = false;
  bool stopReceived = false,
      badVoice = false,
      badTerminal = false,
      silent = false;
  final entered = Completer<void>(), release = Completer<void>();
  @override
  Future<NarrationWorkerOutput> run(
    NarrationWorkerInput value, {
    required Future<void> stopRequested,
  }) async {
    calls++;
    input = value;
    if (!entered.isCompleted) entered.complete();
    stopRequested.then((_) => stopReceived = true);
    if (block) await release.future;
    final wave = pcmTone(const Duration(milliseconds: 800), sampleRate: 16000);
    if (silent) wave.fillRange(44, wave.length, 0);
    return NarrationWorkerOutput(
      wavBytes: wave,
      actualEngineId: value.voiceConfig.engineFamily,
      actualVoiceId: badVoice ? 'wrong' : value.voiceConfig.voiceId,
      actualVoiceName: value.voiceConfig.voiceName,
      actualCulture: 'en-US',
      terminalEvidence: NarrationWorkerTerminalEvidence(
        runId: value.runId,
        workerBuildSha256: value.voiceConfig.helperBuildSha256,
        processExitCode: 0,
        processExited: true,
        stdoutEof: true,
        stderrEof: true,
        outputClosed: true,
        writersSettled: !badTerminal,
      ),
    );
  }
}

Future<void> withWorker(
  String name,
  Future<void> Function(n1.Lab, SyntheticWorker, NarrationOperationView) body, {
  bool mediaCandidate = false,
}) async {
  final lab = await n1.Lab.open(mediaCandidate: mediaCandidate),
      worker = SyntheticWorker();
  try {
    await lab.learning.close();
    lab.learning = await FileLearningStore.open(
      root: lab.learningRoot,
      materials: lab.materials,
      narrationResourceGate: n1.SyntheticAvailableGate(lab.source),
      narrationWorker: worker,
    );
    final intent = await lab.learning.prepare(lab.request());
    await lab.learning.drainNarrationOperations();
    await body(lab, worker, await lab.learning.read(intent.operationId));
    stdout.writeln('PASS $name');
  } finally {
    if (!worker.release.isCompleted) worker.release.complete();
    if (!lab.materials.releaseRegistration.isCompleted)
      lab.materials.releaseRegistration.complete();
    if (!lab.materials.releaseLookup.isCompleted)
      lab.materials.releaseLookup.complete();
    if (!lab.materials.releaseArtifactReads.isCompleted)
      lab.materials.releaseArtifactReads.complete();
    await lab.close();
  }
}

Future<NarrationOperationView> start(
  n1.Lab lab,
  NarrationOperationView queued,
) => lab.learning.runNarration(
  operationId: queued.operationId,
  expectedOperationRevision: queued.revision,
);

final class CommitBarrier extends IOOverrides {
  final entered = Completer<void>(), release = Completer<void>();
  bool used = false;
  @override
  File createFile(String path) => BarrierFile(super.createFile(path), this);
}

final class BarrierFile implements File {
  BarrierFile(this.inner, this.barrier);
  final File inner;
  final CommitBarrier barrier;
  @override
  String get path => inner.path;
  @override
  Uri get uri => inner.uri;
  @override
  Future<String> readAsString({Encoding encoding = utf8}) =>
      inner.readAsString(encoding: encoding);
  @override
  Future<Uint8List> readAsBytes() => inner.readAsBytes();
  @override
  Future<int> length() => inner.length();
  @override
  Stream<List<int>> openRead([int? start, int? end]) =>
      inner.openRead(start, end);
  @override
  Future<RandomAccessFile> open({FileMode mode = FileMode.read}) =>
      inner.open(mode: mode);
  @override
  Future<File> writeAsString(
    String contents, {
    FileMode mode = FileMode.write,
    Encoding encoding = utf8,
    bool flush = false,
  }) async {
    if (!barrier.used &&
        path.replaceAll('\\', '/').endsWith('/learning.next') &&
        contents.contains('"status":"attached"')) {
      barrier.used = true;
      barrier.entered.complete();
      await barrier.release.future;
    }
    return inner.writeAsString(
      contents,
      mode: mode,
      encoding: encoding,
      flush: flush,
    );
  }

  @override
  Future<File> writeAsBytes(
    List<int> bytes, {
    FileMode mode = FileMode.write,
    bool flush = false,
  }) => inner.writeAsBytes(bytes, mode: mode, flush: flush);
  @override
  Future<File> rename(String path) => inner.rename(path);
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Future<void> main(List<String> args) async {
  if (args.contains('--unknown-terminal-child')) {
    final lab = await n1.Lab.open(),
        worker = SyntheticWorker()..badTerminal = true;
    await lab.learning.close();
    lab.learning = await FileLearningStore.open(
      root: lab.learningRoot,
      materials: lab.materials,
      narrationResourceGate: n1.SyntheticAvailableGate(lab.source),
      narrationWorker: worker,
    );
    final intent = await lab.learning.prepare(lab.request());
    await lab.learning.drainNarrationOperations();
    final queued = await lab.learning.read(intent.operationId);
    await start(lab, queued);
    for (var i = 0; i < 50; i++) {
      if ((await lab.learning.read(queued.operationId)).state ==
          NarrationOperationState.unknown)
        break;
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    final unknown = await lab.learning.read(queued.operationId);
    var drained = false, closed = false;
    lab.learning.drainNarrationOperations().then(
      (_) => drained = true,
      onError: (Object _) => drained = true,
    );
    lab.learning.close().then(
      (_) => closed = true,
      onError: (Object _) => closed = true,
    );
    await Future<void>.delayed(const Duration(milliseconds: 80));
    n1.check(
      unknown.state == NarrationOperationState.unknown &&
          unknown.workerTerminal == null &&
          unknown.resultReceipt == null &&
          !drained &&
          !closed &&
          worker.calls == 1 &&
          (await lab.learning.listVersions()).isEmpty,
      'unproven terminal keeps admitted drain/close pending, no result or ready',
    );
    stdout.writeln(
      'PASS isolated pure unproven-terminal retains pending authority',
    );
    await stdout.flush();
    // Synthetic-only child has no native worker, handle or media device.
    // Its explicit exit terminates the test harness, never the production wait.
    exit(0);
  }
  final lab = await n1.Lab.open();
  try {
    final scope = lab.learning.narrationScopeId;
    await lab.learning.prepare(lab.request());
    await lab.learning.drainNarrationOperations();
    final path =
        '${lab.learningRoot.path}/${sha256.convert(utf8.encode('learning-owner:${lab.materials.trustedOwnerId}'))}';
    n1.check(
      (jsonDecode(await File('$path/learning.json').readAsString())
              as Map)['schema'] ==
          5,
      'N2 writer must use schema5',
    );
    await lab.learning.close();
    final before = await lab.persisted();
    lab.learning = await FileLearningStore.open(
      root: lab.learningRoot,
      materials: lab.materials,
    );
    n1.check(
      lab.learning.narrationScopeId == scope &&
          jsonEncode(await lab.persisted()) == jsonEncode(before),
      'schema5 reopen preserves authority',
    );
    stdout.writeln(
      'PASS schema5 preserves stable scope and original preparation journal',
    );
  } finally {
    await lab.close();
  }
  final real = await n1.Lab.open();
  final worker = SyntheticWorker();
  try {
    await real.learning.close();
    real.learning = await FileLearningStore.open(
      root: real.learningRoot,
      materials: real.materials,
      narrationResourceGate: n1.SyntheticAvailableGate(real.source),
      narrationWorker: worker,
    );
    final preparing = await real.learning.prepare(real.request());
    await real.learning.drainNarrationOperations();
    final queued = await real.learning.read(preparing.operationId);
    final running = await (real.learning as dynamic).runNarration(
      operationId: queued.operationId,
      expectedOperationRevision: queued.revision,
    ) as NarrationOperationView;
    n1.check(
      running.state == NarrationOperationState.running,
      'run ACK is running only',
    );
    await real.learning.drainNarrationOperations();
    final attached = await real.learning.read(queued.operationId);
    n1.check(
      attached.state == NarrationOperationState.attached &&
          attached.currentlyApplicable &&
          worker.calls == 1 &&
          attached.workerTerminal == true &&
          attached.resultReceipt?.accepted == true &&
          (await real.learning.listVersions()).isEmpty,
      'worker result attached without learning version',
    );
    final p = await real.persisted();
    final binding =
        (p['candidates'] as Map)[real.candidateId]['narrationBinding'] as Map;
    final digest = binding['resultDigest'] as String;
    final candidate = await real.learning.readCandidate(real.candidateId);
    final version = await (real.learning as dynamic).confirmNarrationCandidate(
      candidateId: real.candidateId,
      expectedRevision: candidate.revision,
      resultDigest: digest,
      confirmationRequestId: 'ready-owner-confirm-1',
    ) as LearningVersion;
    n1.check(
      version.state == LearningState.ready &&
          version.media!.provenance.origin == ContentOrigin.localOsTts,
      'one ready version has truthful local media provenance',
    );
    final replay = await (real.learning as dynamic).confirmNarrationCandidate(
      candidateId: real.candidateId,
      expectedRevision: candidate.revision,
      resultDigest: digest,
      confirmationRequestId: 'ready-owner-confirm-1',
    ) as LearningVersion;
    n1.check(
      replay.binding.learningVersionId == version.binding.learningVersionId &&
          (await real.learning.listVersions()).length == 1,
      'same request same version',
    );
    final beforeConflict = jsonEncode(await real.persisted());
    var conflict = false, duplicate = false;
    try {
      await real.learning.confirmNarrationCandidate(
        candidateId: real.candidateId,
        expectedRevision: candidate.revision,
        resultDigest: 'f' * 64,
        confirmationRequestId: 'ready-owner-confirm-1',
      );
    } on LearningStoreException catch (e) {
      conflict = e.code == LearningErrorCode.deliveryConflict;
    }
    try {
      await real.learning.confirmNarrationCandidate(
        candidateId: real.candidateId,
        expectedRevision: candidate.revision,
        resultDigest: digest,
        confirmationRequestId: 'ready-owner-confirm-2',
      );
    } on LearningStoreException catch (e) {
      duplicate = e.code == LearningErrorCode.invalidState;
    }
    n1.check(
      conflict &&
          duplicate &&
          beforeConflict == jsonEncode(await real.persisted()),
      'changed payload and new confirmed request do not mutate or create another edition',
    );
    await real.learning.close();
    real.learning = await FileLearningStore.open(
      root: real.learningRoot,
      materials: real.materials,
    );
    final reopened = await (real.learning as dynamic).confirmNarrationCandidate(
      candidateId: real.candidateId,
      expectedRevision: candidate.revision,
      resultDigest: digest,
      confirmationRequestId: 'ready-owner-confirm-1',
    ) as LearningVersion;
    n1.check(
      reopened.binding.learningVersionId == version.binding.learningVersionId &&
          worker.calls == 1,
      'reopen returns historical ready ACK without resource',
    );
    stdout.writeln(
      'PASS synthetic worker real IO three-stage result and one ready confirmation reopen',
    );
  } finally {
    if (!worker.release.isCompleted) worker.release.complete();
    await real.close();
  }
  await withWorker(
    'default null worker rejects before any persistent running write',
    (lab, worker, queued) async {
      // Reopen is not needed: a second Store with no worker would violate authority.
      final other = await n1.Lab.open();
      try {
        final intent = await other.learning.prepare(other.request());
        await other.learning.drainNarrationOperations();
        final q = await other.learning.read(intent.operationId),
            before = jsonEncode(await other.persisted());
        var denied = false;
        try {
          await other.learning.runNarration(
            operationId: q.operationId,
            expectedOperationRevision: q.revision,
          );
        } on NarrationException catch (e) {
          denied = e.code == NarrationErrorCode.resourceUnavailable;
        }
        n1.check(
          denied &&
              before == jsonEncode(await other.persisted()) &&
              worker.calls == 0,
          'null adapter creates no fake running task',
        );
      } finally {
        await other.close();
      }
    },
  );
  await withWorker('running ACK and duplicate request start only one worker', (
    lab,
    worker,
    queued,
  ) async {
    worker.block = true;
    final running = await start(lab, queued);
    await worker.entered.future;
    final before = jsonEncode(await lab.persisted());
    final replay = await lab.learning.runNarration(
      operationId: running.operationId,
      expectedOperationRevision: running.revision,
    );
    n1.check(
      replay.state == NarrationOperationState.running &&
          worker.calls == 1 &&
          before == jsonEncode(await lab.persisted()),
      'repeat no second run/no write',
    );
    var rejected = false;
    try {
      await lab.learning.cancel(
        operationId: running.operationId,
        expectedOperationRevision: queued.revision,
      );
    } on LearningStoreException catch (e) {
      rejected = e.code == LearningErrorCode.revisionConflict;
    }
    n1.check(
      rejected &&
          !worker.stopReceived &&
          (await lab.learning.read(running.operationId)).currentlyApplicable,
      'failed CAS does not request stop',
    );
    worker.release.complete();
    await lab.learning.drainNarrationOperations();
  });
  await withWorker(
    'Chinese-only editing while worker waits preserves fresh English and current translation',
    (lab, worker, queued) async {
      worker.block = true;
      await start(lab, queued);
      await worker.entered.future;
      await lab.learning.reviseCandidate(
        candidateId: lab.candidateId,
        expectedRevision: 1,
        sentences: const [
          LearningSentenceInput(
            english: n1.sampleEnglish,
            translation: '校对后的中文。',
          ),
        ],
      );
      n1.check(
        worker.input!.englishSentences.single == n1.sampleEnglish,
        'worker only received frozen English',
      );
      worker.release.complete();
      await lab.learning.drainNarrationOperations();
      final p = await lab.persisted(),
          c = (p['candidates'] as Map)[lab.candidateId] as Map,
          b = c['narrationBinding'] as Map;
      n1.check(
        c['revision'] == 3 &&
            b['inputRevision'] == 1 &&
            b['attachedRevision'] == 3 &&
            c['sentences'][0]['translation'] == '校对后的中文。',
        'attach current revision without replacing Chinese',
      );
    },
  );
  await withWorker('English changed and changed back cannot attach old epoch', (
    lab,
    worker,
    queued,
  ) async {
    worker.block = true;
    await start(lab, queued);
    await worker.entered.future;
    await lab.learning.reviseCandidate(
      candidateId: lab.candidateId,
      expectedRevision: 1,
      sentences: const [
        LearningSentenceInput(english: 'Changed English.', translation: '改变。'),
      ],
    );
    await lab.learning.reviseCandidate(
      candidateId: lab.candidateId,
      expectedRevision: 2,
      sentences: const [n1.initialSentence],
    );
    worker.release.complete();
    await lab.learning.drainNarrationOperations();
    final p = await lab.persisted(),
        c = (p['candidates'] as Map)[lab.candidateId] as Map;
    n1.check(
      c['englishEpoch'] == 2 &&
          !c.containsKey('narrationBinding') &&
          (p['narrationResultReceipts'] as Map)[queued.operationId]['status'] ==
              'stale' &&
          (await lab.learning.read(queued.operationId)).workerTerminal ==
              true &&
          (await lab.learning.read(queued.operationId))
                  .resultReceipt
                  ?.accepted ==
              false &&
          (await lab.learning.listVersions()).isEmpty,
      'old result remains unattached with sticky epoch',
    );
  });
  await withWorker(
    'cancel requests stop but waits worker true completion and keeps late audio unattached',
    (lab, worker, queued) async {
      worker.block = true;
      final running = await start(lab, queued);
      await worker.entered.future;
      final cancelled = await lab.learning.cancel(
        operationId: running.operationId,
        expectedOperationRevision: running.revision,
      );
      await Future<void>.delayed(Duration.zero);
      n1.check(
        worker.stopReceived &&
            cancelled.state == NarrationOperationState.cancelRequested,
        'cancel is not worker completion',
      );
      var drained = false;
      final drain = lab.learning.drainNarrationOperations().then(
        (_) => drained = true,
      );
      await Future<void>.delayed(const Duration(milliseconds: 40));
      n1.check(!drained, 'drain waits actual worker future');
      worker.release.complete();
      await drain;
      final p = await lab.persisted();
      n1.check(
        (await lab.learning.read(running.operationId)).state ==
                NarrationOperationState.cancelled &&
            !(p['candidates'][lab.candidateId] as Map).containsKey(
              'narrationBinding',
            ) &&
            (await lab.learning.listVersions()).isEmpty,
        'late output not learning',
      );
    },
  );
  await withWorker(
    'audio registration wait does not block Learning editing and CAS',
    (lab, worker, queued) async {
      lab.materials.blockRegistration = true;
      await start(lab, queued);
      await lab.materials.registrationEntered.future;
      final edited = await lab.learning
          .reviseCandidate(
            candidateId: lab.candidateId,
            expectedRevision: 1,
            sentences: const [
              LearningSentenceInput(
                english: n1.sampleEnglish,
                translation: '登记期间仍可编辑。',
              ),
            ],
          )
          .timeout(const Duration(seconds: 2));
      n1.check(
        edited.revision == 2,
        'Learning queue is not held by Material registration',
      );
      lab.materials.releaseRegistration.complete();
      await lab.learning.drainNarrationOperations();
      n1.check(
        (await lab.learning.read(queued.operationId)).state ==
            NarrationOperationState.attached,
        'current Chinese revision attached',
      );
    },
  );
  for (final bad in ['voice', 'silent']) {
    await withWorker('bad $bad output never becomes attached or ready', (
      lab,
      worker,
      queued,
    ) async {
      worker.badVoice = bad == 'voice';
      worker.badTerminal = bad == 'terminal';
      worker.silent = bad == 'silent';
      await start(lab, queued);
      Object? error;
      try {
        await lab.learning.drainNarrationOperations();
      } catch (e) {
        error = e;
        lab.expectedCloseError = e;
      }
      final p = await lab.persisted();
      n1.check(
        error != null &&
            (p['narrationResultIntents'] as Map).isEmpty &&
            (await lab.learning.listVersions()).isEmpty &&
            (await lab.learning.read(queued.operationId)).state ==
                NarrationOperationState.unknown &&
            (await lab.learning.read(queued.operationId)).workerTerminal ==
                true &&
            (await lab.learning.read(queued.operationId)).resultReceipt == null,
        'invalid output is not a success receipt, despite known worker termination',
      );
    });
  }
  await withWorker(
    'B2 local narration preserves old media and creates truthful local ready provenance',
    (lab, worker, queued) async {
      final original = jsonEncode(
        (await lab.persisted())['candidates'][lab.candidateId]['originalMedia'],
      );
      await start(lab, queued);
      await lab.learning.drainNarrationOperations();
      final c = await lab.learning.readCandidate(lab.candidateId),
          p = await lab.persisted(),
          b = p['candidates'][lab.candidateId]['narrationBinding'];
      final v = await lab.learning.confirmNarrationCandidate(
        candidateId: lab.candidateId,
        expectedRevision: c.revision,
        resultDigest: b['resultDigest'] as String,
        confirmationRequestId: 'b2-local-ready',
      );
      n1.check(
        v.state == LearningState.ready &&
            v.media!.provenance.origin == ContentOrigin.localOsTts &&
            v.candidateMediaReview == null &&
            original ==
                jsonEncode(
                  (await lab.persisted())['candidates'][lab
                      .candidateId]['originalMedia'],
                ),
        'new local media does not overwrite B2 or mislabel it',
      );
      lab.materials.unreadableArtifact =
          (jsonDecode(original) as Map)['artifact']['artifactId'] as String;
      final historical = await lab.learning.confirmCandidate(
        candidateId: lab.candidateId,
        expectedRevision: c.revision,
      );
      n1.check(
        historical.binding.learningVersionId == v.binding.learningVersionId &&
            historical.state == LearningState.ready,
        'legacy confirmation returns local historical edition without reading the old B2 artifact',
      );
    },
    mediaCandidate: true,
  );
  await withWorker(
    'close cannot finish until worker and output registration finish',
    (lab, worker, queued) async {
      worker.block = true;
      await start(lab, queued);
      await worker.entered.future;
      var closed = false;
      final closing = lab.learning.close().then((_) => closed = true);
      await Future<void>.delayed(const Duration(milliseconds: 40));
      n1.check(
        !closed && worker.stopReceived,
        'retire signals stop but keeps admitted ownership',
      );
      worker.release.complete();
      await closing;
      lab.learning = await FileLearningStore.open(
        root: lab.learningRoot,
        materials: lab.materials,
      );
      final p = await lab.persisted();
      n1.check(
        !(p['candidates'][lab.candidateId] as Map).containsKey(
              'narrationBinding',
            ) &&
            (await lab.learning.listVersions()).isEmpty,
        'close never attaches late result across reopen',
      );
    },
  );
  await withWorker(
    'cancel queued behind actual attached commit fails CAS without stopping or fencing',
    (lab, worker, queued) async {
      final barrier = CommitBarrier();
      await IOOverrides.runWithIOOverrides(() async {
        final running = await start(lab, queued);
        await barrier.entered.future;
        final pending = lab.learning
            .cancel(
              operationId: running.operationId,
              expectedOperationRevision: running.revision,
            )
            .then<LearningStoreException?>(
              (_) => null,
              onError: (Object e, StackTrace _) {
                if (e is LearningStoreException) return e;
                throw e;
              },
            );
        barrier.release.complete();
        final conflict = await pending;
        await lab.learning.drainNarrationOperations();
        n1.check(
          conflict?.code == LearningErrorCode.revisionConflict &&
              !worker.stopReceived &&
              (await lab.learning.read(running.operationId))
                  .currentlyApplicable,
          'failed in-flight CAS cannot leave transient memory fence',
        );
      }, barrier);
    },
  );
  await withWorker(
    'Material registry error stays original when unknown-journal persistence also fails',
    (lab, worker, queued) async {
      final original = const MaterialStoreException(
        MaterialErrorCode.recoveryHold,
      );
      lab.materials.blockLookup = true;
      lab.materials.lookupError = original;
      lab.expectedCloseError = original;
      await start(lab, queued);
      await lab.materials.lookupEntered.future;
      final partition =
          '${lab.learningRoot.path}/${sha256.convert(utf8.encode('learning-owner:${lab.materials.trustedOwnerId}'))}';
      final before = jsonEncode(await lab.persisted());
      await Directory('$partition/learning.next').create();
      lab.materials.releaseLookup.complete();
      Object? actual;
      try {
        await lab.learning.drainNarrationOperations();
      } catch (e) {
        actual = e;
      }
      n1.check(
        identical(actual, original) &&
            await File('$partition/learning.recovery.hold').exists() &&
            before == jsonEncode(await lab.persisted()) &&
            (await lab.learning.listVersions()).isEmpty,
        'original registry failure wins secondary journal writeFailed',
      );
    },
  );
  await withWorker(
    'two concurrent same-request ready confirmations return one historical version',
    (lab, worker, queued) async {
      await start(lab, queued);
      await lab.learning.drainNarrationOperations();
      final c = await lab.learning.readCandidate(lab.candidateId),
          p = await lab.persisted(),
          digest =
              p['candidates'][lab
                      .candidateId]['narrationBinding']['resultDigest']
                  as String;
      lab.materials.blockArtifactReads = true;
      Future<LearningVersion> confirm() =>
          lab.learning.confirmNarrationCandidate(
            candidateId: lab.candidateId,
            expectedRevision: c.revision,
            resultDigest: digest,
            confirmationRequestId: 'concurrent-owner-ready',
          );
      final first = confirm(), second = confirm();
      await lab.materials.artifactReadsEntered.future.timeout(
        const Duration(seconds: 3),
      );
      lab.materials.releaseArtifactReads.complete();
      final both = await Future.wait([first, second]);
      n1.check(
        both[0].binding.learningVersionId ==
                both[1].binding.learningVersionId &&
            (await lab.learning.listVersions()).length == 1,
        'reentry historical ACK wins before stale current revision or state',
      );
    },
  );
  final child = await Process.run(Platform.resolvedExecutable, [
    '--packages=${Uri.parse(Platform.packageConfig!).toFilePath()}',
    Platform.script.toFilePath(),
    '--unknown-terminal-child',
  ]);
  n1.check(
    child.exitCode == 0 &&
        child.stdout.toString().contains(
          'PASS isolated pure unproven-terminal retains pending authority',
        ),
    'isolated unknown terminal child must prove pending without releasing authority',
  );
  stdout.write(child.stdout);
}
