import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:material_core/material_core.dart';

import '../lib/learning_core.dart';
import 'narration_operation_regression.dart' as n1;
import 'narration_result_regression.dart' as n2;

void check(bool ok, String message) {
  if (!ok) throw StateError(message);
}

Future<Object?> outcome(Future<Object?> value) => value.then<Object?>(
  (v) => v,
  onError: (Object error, StackTrace _) => error,
);
Future<void> denied(Future<Object?> value, LearningErrorCode code) async {
  final actual = await outcome(value);
  check(
    actual is LearningStoreException && actual.code == code,
    'expected ${code.name}, got $actual',
  );
}

final class Lab {
  Lab(this.real, this.worker);
  final n1.Lab real;
  final n2.SyntheticWorker worker;
  FileLearningStore get store => real.learning;
  static Future<Lab> open({
    bool attached = false,
    bool mediaCandidate = false,
  }) async {
    final real = await n1.Lab.open(mediaCandidate: mediaCandidate),
        worker = n2.SyntheticWorker();
    await real.learning.close();
    real.learning = await FileLearningStore.open(
      root: real.learningRoot,
      materials: real.materials,
      narrationResourceGate: n1.SyntheticAvailableGate(real.source),
      narrationWorker: worker,
    );
    final lab = Lab(real, worker);
    if (attached) {
      await lab.attach();
    }
    return lab;
  }

  Future<CandidateNarrationProjection> projection() =>
      store.readCandidateNarration(real.candidateId);
  Future<void> attach() async {
    final p = await store.prepare(real.request());
    await store.drainNarrationOperations();
    final q = await store.read(p.operationId);
    await store.runNarration(
      operationId: q.operationId,
      expectedOperationRevision: q.revision,
    );
    await store.drainNarrationOperations();
  }

  Future<NarrationPreviewPermit> permit() async {
    final p = await projection();
    return store.prepareNarrationPreview(
      candidateId: real.candidateId,
      expectedRevision: p.candidate.revision,
      resultDigest: p.resultDigest!,
    );
  }

  Future<Map<String, String>> bytes() async {
    final root = real.learningRoot.parent;
    return {
      for (final entity in await root.list(recursive: true).toList())
        if (entity is File &&
            [
              'learning.json',
              'learning.bak',
              'manifest.json',
              'manifest.bak',
              'store.marker',
            ].contains(entity.path.replaceAll('\\', '/').split('/').last))
          entity.path: sha256.convert(await entity.readAsBytes()).toString(),
    };
  }

  Future<void> close() async {
    for (final c in [
      real.materials.releaseSourceRead,
      real.materials.releaseArtifactReads,
      real.materials.releaseLookup,
      real.materials.releaseRegistration,
      worker.release,
    ]) {
      if (!c.isCompleted) c.complete();
    }
    await real.close();
  }
}

final class ForgedPermit implements NarrationPreviewPermit {
  @override
  NarrationScope get scope =>
      throw StateError('must not read untrusted getters');
  @override
  String get candidateId => throw StateError('must not read untrusted getters');
  @override
  int get candidateRevision =>
      throw StateError('must not read untrusted getters');
  @override
  String get resultDigest =>
      throw StateError('must not read untrusted getters');
}

Future<void> main() async {
  var passed = 0, failed = 0;
  Future<void> run(
    String name,
    Future<void> Function(Lab) body, {
    bool attached = false,
  }) async {
    final lab = await Lab.open(attached: attached);
    try {
      await body(lab);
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
    'atomic initial projection is no-IO and leaves manifests unchanged',
    (lab) async {
      final before = await lab.bytes();
      lab.real.materials.blockSourceRead = true;
      lab.real.materials.blockArtifactReads = true;
      final p = await lab.projection().timeout(const Duration(seconds: 2));
      check(
        p.candidate.candidateId == lab.real.candidateId &&
            p.candidate.sentences.single.english == n1.sampleEnglish &&
            p.scope.scopeId == lab.store.narrationScopeId &&
            !p.hasDurableLocalChoice &&
            p.operation == null &&
            !p.hasRunAdmission &&
            p.resultDigest == null &&
            p.confirmationKind == null,
        'projection invents no narration',
      );
      check(
        jsonEncode(before) == jsonEncode(await lab.bytes()),
        'projection changed persisted data',
      );
    },
  );
  await run(
    'projection follows preparing running and attached real authority',
    (lab) async {
      lab.real.materials.blockLookup = true;
      final intent = await lab.store.prepare(lab.real.request());
      await lab.real.materials.lookupEntered.future;
      final preparing = await lab.projection();
      check(
        preparing.operation!.state == NarrationOperationState.preparing &&
            preparing.hasDurableLocalChoice &&
            preparing.selection == NarrationReviewSelection.localOsTts &&
            preparing.resultDigest == null &&
            !preparing.hasRunAdmission,
        'preparing must be persisted fact',
      );
      lab.real.materials.releaseLookup.complete();
      await lab.store.drainNarrationOperations();
      final q = await lab.store.read(intent.operationId);
      lab.worker.block = true;
      await lab.store.runNarration(
        operationId: q.operationId,
        expectedOperationRevision: q.revision,
      );
      await lab.worker.entered.future;
      final running = await lab.projection();
      check(
        running.operation!.state == NarrationOperationState.running &&
            running.operation!.workerTerminal == null &&
            running.resultDigest == null &&
            running.hasRunAdmission &&
            (await lab.store.listVersions()).isEmpty,
        'running is not audio or learning',
      );
      lab.worker.release.complete();
      await lab.store.drainNarrationOperations();
      final attached = await lab.projection();
      check(
        attached.operation!.state == NarrationOperationState.attached &&
            attached.operation!.currentlyApplicable &&
            attached.operation!.workerTerminal == true &&
            attached.operation!.resultReceipt!.accepted &&
            attached.resultDigest != null &&
            attached.attachedRevision == attached.candidate.revision &&
            attached.confirmedVersionId == null &&
            attached.hasRunAdmission,
        'attached view must be from same current candidate and receipt',
      );
    },
  );
  await run(
    'preview permit reads real copied bytes without versions or checkpoints',
    (lab) async {
      final before = await lab.bytes(), permit = await lab.permit();
      final audio = await lab.store.readNarrationPreview(permit);
      final first = audio.wavBytes[44];
      audio.wavBytes[44] = first ^ 255;
      check(
        audio.wavBytes[44] == first &&
            audio.frameCount > 0 &&
            audio.timings.single.endFrame == audio.frameCount &&
            await lab.store.isNarrationPreviewCurrent(permit),
        'private preview is immutable/current',
      );
      final persisted = await lab.real.persisted();
      check(
        (persisted['versions'] as Map).isEmpty &&
            (persisted['checkpoints'] as Map).isEmpty &&
            jsonEncode(before) == jsonEncode(await lab.bytes()),
        'preview wrote business state',
      );
    },
    attached: true,
  );
  await run(
    'forged and other-Store permits are rejected before arbitrary getters',
    (lab) async {
      await denied(
        Future.sync(() => lab.store.readNarrationPreview(ForgedPermit())),
        LearningErrorCode.bindingMismatch,
      );
      await denied(
        Future.sync(() => lab.store.isNarrationPreviewCurrent(ForgedPermit())),
        LearningErrorCode.bindingMismatch,
      );
      final other = await Lab.open(attached: true);
      try {
        final foreign = await other.permit();
        await denied(
          Future.sync(() => lab.store.readNarrationPreview(foreign)),
          LearningErrorCode.bindingMismatch,
        );
      } finally {
        await other.close();
      }
    },
    attached: true,
  );
  await run(
    'Chinese-only save preserves English binding but invalidates old preview permission',
    (lab) async {
      final permit = await lab.permit(), p = await lab.projection();
      await lab.store.reviseCandidate(
        candidateId: lab.real.candidateId,
        expectedRevision: p.candidate.revision,
        sentences: const [
          LearningSentenceInput(
            english: n1.sampleEnglish,
            translation: '新的中文校对。',
          ),
        ],
      );
      final current = await lab.projection();
      check(
        current.operation!.currentlyApplicable &&
            !await lab.store.isNarrationPreviewCurrent(permit),
        'preview revision is stricter than historical English applicability',
      );
      await denied(
        lab.store.readNarrationPreview(permit),
        LearningErrorCode.revisionConflict,
      );
      check(
        await lab.store.isNarrationPreviewCurrent(await lab.permit()),
        'latest saved Chinese can request fresh readonly permit',
      );
    },
    attached: true,
  );
  await run('English changed and restored cannot revive an old preview', (
    lab,
  ) async {
    final permit = await lab.permit(), p = await lab.projection();
    final changed = await lab.store.reviseCandidate(
      candidateId: lab.real.candidateId,
      expectedRevision: p.candidate.revision,
      sentences: const [
        LearningSentenceInput(
          english: 'Changed original sample.',
          translation: '合成改稿。',
        ),
      ],
    );
    await lab.store.reviseCandidate(
      candidateId: lab.real.candidateId,
      expectedRevision: changed.revision,
      sentences: const [n1.initialSentence],
    );
    check(
      !await lab.store.isNarrationPreviewCurrent(permit),
      'old permit revived by equal English',
    );
    await denied(lab.permit(), LearningErrorCode.invalidState);
  }, attached: true);
  await run(
    'preview prepare source IO releases Learning queue and CAS rejects later edit',
    (lab) async {
      final p = await lab.projection();
      lab.real.materials.blockSourceRead = true;
      final preparing = outcome(
        lab.store.prepareNarrationPreview(
          candidateId: lab.real.candidateId,
          expectedRevision: p.candidate.revision,
          resultDigest: p.resultDigest!,
        ),
      );
      await lab.real.materials.sourceReadEntered.future;
      final edited = await lab.store
          .reviseCandidate(
            candidateId: lab.real.candidateId,
            expectedRevision: p.candidate.revision,
            sentences: const [
              LearningSentenceInput(
                english: n1.sampleEnglish,
                translation: '读IO期间保存。',
              ),
            ],
          )
          .timeout(const Duration(seconds: 2));
      check(
        (await lab.projection()).candidate.revision == edited.revision,
        'read IO blocked atomic projection/edit',
      );
      lab.real.materials.releaseSourceRead.complete();
      final error = await preparing;
      check(
        error is LearningStoreException &&
            error.code == LearningErrorCode.revisionConflict,
        'late source read granted stale permit',
      );
    },
    attached: true,
  );
  await run('cancel during preview read cannot return late audio', (lab) async {
    final permit = await lab.permit(), p = await lab.projection();
    lab.real.materials.blockSourceRead = true;
    final reading = outcome(lab.store.readNarrationPreview(permit));
    await lab.real.materials.sourceReadEntered.future;
    await lab.store.cancel(
      operationId: p.operation!.operationId,
      expectedOperationRevision: p.operation!.revision,
    );
    lab.real.materials.releaseSourceRead.complete();
    final error = await reading;
    check(
      error is LearningStoreException &&
          error.code == LearningErrorCode.revisionConflict &&
          !await lab.store.isNarrationPreviewCurrent(permit),
      'cancelled preview returned audio permission',
    );
  }, attached: true);
  await run(
    'retire rejects late read and close waits its actual IO completion',
    (lab) async {
      final permit = await lab.permit();
      lab.real.materials.blockSourceRead = true;
      final reading = outcome(lab.store.readNarrationPreview(permit));
      await lab.real.materials.sourceReadEntered.future;
      var closed = false;
      final closing = lab.store.close().then((_) => closed = true);
      await Future<void>.delayed(const Duration(milliseconds: 40));
      check(
        !closed && !await lab.store.isNarrationPreviewCurrent(permit),
        'close released while admitted read remained',
      );
      lab.real.materials.releaseSourceRead.complete();
      final error = await reading;
      await closing;
      check(
        error is LearningStoreException &&
            error.code == LearningErrorCode.revisionConflict &&
            closed,
        'retired read was accepted',
      );
      await denied(
        lab.store.readNarrationPreview(permit),
        LearningErrorCode.closed,
      );
    },
    attached: true,
  );
  await run(
    'new operation projection never borrows a previous operation binding',
    (lab) async {
      final old = await lab.projection();
      final newer = await lab.store.prepare(
        NarrationPrepareRequest(
          candidateId: lab.real.candidateId,
          expectedRevision: old.candidate.revision,
          requestId: 'new-explicit-owner-intent',
          voiceConfig: n1.voice(),
          processingChoice: lab.real.request().processingChoice,
        ),
      );
      await lab.store.drainNarrationOperations();
      final p = await lab.projection();
      check(
        p.operation!.operationId == newer.operationId &&
            newer.operationId != old.operation!.operationId &&
            p.resultDigest == null &&
            p.attachedRevision == null,
        'new operation borrowed historical audio',
      );
    },
    attached: true,
  );
  await run('ready ACK projection survives reopening without provider', (
    lab,
  ) async {
    final p = await lab.projection();
    final version = await lab.store.confirmNarrationCandidate(
      candidateId: lab.real.candidateId,
      expectedRevision: p.candidate.revision,
      resultDigest: p.resultDigest!,
      confirmationRequestId: 'review-ready-once',
    );
    await lab.store.close();
    lab.real.learning = await FileLearningStore.open(
      root: lab.real.learningRoot,
      materials: lab.real.materials,
    );
    lab.real.materials.blockSourceRead = true;
    final confirmed = await lab.projection().timeout(
      const Duration(seconds: 2),
    );
    check(
      confirmed.confirmationKind == NarrationConfirmationKind.ready &&
          confirmed.confirmationReceipt!.accepted &&
          confirmed.confirmationReceipt!.resultDigest == p.resultDigest &&
          confirmed.confirmedVersionId == version.binding.learningVersionId &&
          !confirmed.operation!.currentlyApplicable,
      'historical ready ACK lost or revived current consent',
    );
  }, attached: true);
  await run(
    'legacy and explicit textOnly confirmations are distinct truthful projections',
    (lab) async {
      final legacy = await lab.store.confirmCandidate(
        candidateId: lab.real.candidateId,
        expectedRevision: 1,
      );
      final p = await lab.projection();
      check(
        p.confirmationKind == NarrationConfirmationKind.legacy &&
            p.confirmationReceipt == null &&
            p.confirmedVersionId == legacy.binding.learningVersionId &&
            !p.hasDurableLocalChoice,
        'legacy text fabricated narration ACK',
      );
      final other = await Lab.open(attached: true);
      try {
        final o = await other.projection();
        final partial = await other.store.confirmTextOnlyCandidate(
          candidateId: other.real.candidateId,
          expectedRevision: o.candidate.revision,
          confirmationRequestId: 'review-text-only-once',
        );
        final explicit = await other.projection();
        check(
          partial.state == LearningState.partial &&
              explicit.selection == NarrationReviewSelection.textOnly &&
              explicit.hasDurableLocalChoice &&
              explicit.confirmationKind == NarrationConfirmationKind.textOnly &&
              explicit.confirmationReceipt!.accepted,
          'explicit partial acknowledgement not recovered',
        );
      } finally {
        await other.close();
      }
    },
  );
  await run(
    'cancelled queued intent reports no run admission without inventing terminal proof',
    (lab) async {
      final intent = await lab.store.prepare(lab.real.request());
      await lab.store.drainNarrationOperations();
      final queued = await lab.store.read(intent.operationId);
      await lab.store.cancel(
        operationId: queued.operationId,
        expectedOperationRevision: queued.revision,
      );
      final p = await lab.projection();
      check(
        p.operation!.state == NarrationOperationState.cancelled &&
            !p.hasRunAdmission &&
            p.operation!.workerTerminal == null &&
            lab.worker.calls == 0,
        'cancel without a run must not look like an unknown process',
      );
    },
  );
  await run(
    'unavailable preview artifact preserves original typed error and all manifests',
    (lab) async {
      final permit = await lab.permit(), before = await lab.bytes();
      final binding =
          (await lab.real.persisted())['candidates'][lab
                  .real
                  .candidateId]['narrationBinding']
              as Map;
      lab.real.materials.unreadableArtifact =
          binding['audioRef']['artifactId'] as String;
      final error = await outcome(lab.store.readNarrationPreview(permit));
      check(
        error is MaterialStoreException &&
            error.code == MaterialErrorCode.missingArtifact &&
            jsonEncode(before) == jsonEncode(await lab.bytes()),
        'failed readonly audio read changed authority or hid original error',
      );
    },
    attached: true,
  );
  await run('a reopened Store cannot accept the previous issuer permit', (
    lab,
  ) async {
    final permit = await lab.permit(), scope = lab.store.narrationScopeId;
    await lab.store.close();
    lab.real.learning = await FileLearningStore.open(
      root: lab.real.learningRoot,
      materials: lab.real.materials,
    );
    check(
      lab.store.narrationScopeId == scope,
      'scope should stay stable while issuer changes',
    );
    await denied(
      Future.sync(() => lab.store.readNarrationPreview(permit)),
      LearningErrorCode.bindingMismatch,
    );
    await denied(
      Future.sync(() => lab.store.isNarrationPreviewCurrent(permit)),
      LearningErrorCode.bindingMismatch,
    );
  }, attached: true);
  await run(
    'artifact IO does not block editing and neither concurrent read can revive',
    (lab) async {
      final permit = await lab.permit(), p = await lab.projection();
      lab.real.materials.blockArtifactReads = true;
      final reads = [
        outcome(lab.store.readNarrationPreview(permit)),
        outcome(lab.store.readNarrationPreview(permit)),
      ];
      await lab.real.materials.artifactReadsEntered.future;
      await lab.store
          .reviseCandidate(
            candidateId: lab.real.candidateId,
            expectedRevision: p.candidate.revision,
            sentences: const [
              LearningSentenceInput(
                english: n1.sampleEnglish,
                translation: '音频读回期间保存。',
              ),
            ],
          )
          .timeout(const Duration(seconds: 2));
      lab.real.materials.releaseArtifactReads.complete();
      final results = await Future.wait(reads);
      check(
        results.every(
          (e) =>
              e is LearningStoreException &&
              e.code == LearningErrorCode.revisionConflict,
        ),
        'late artifact read returned a stale permit or blocked edit queue',
      );
    },
    attached: true,
  );
  final b2 = await Lab.open(mediaCandidate: true);
  try {
    final before = await b2.bytes();
    b2.real.materials.blockSourceRead = true;
    b2.real.materials.blockArtifactReads = true;
    final p = await b2.projection().timeout(const Duration(seconds: 2));
    check(
      p.selection == NarrationReviewSelection.externalB2 &&
          !p.hasDurableLocalChoice &&
          !p.hasRunAdmission &&
          p.candidate.mediaReview != null &&
          p.operation == null &&
          jsonEncode(before) == jsonEncode(await b2.bytes()),
      'B2 declaration projection cannot require media IO or drop its selection',
    );
    passed++;
    stdout.writeln(
      'PASS B2 selection and declarations project without media IO or implicit local choice',
    );
  } catch (error) {
    failed++;
    stderr.writeln('FAIL B2 atomic projection: $error');
  } finally {
    await b2.close();
  }
  stdout.writeln(
    'RESULT passed=$passed failed=$failed total=${passed + failed}',
  );
  if (failed > 0) exitCode = 1;
}
