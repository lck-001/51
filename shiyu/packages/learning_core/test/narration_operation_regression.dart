import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:material_core/material_core.dart';

import 'package:learning_core/learning_core.dart';
import 'wav_fixture.dart';

void check(bool condition, String message) {
  if (!condition) throw StateError(message);
}

const sampleEnglish = 'We process only new partitions.';
const initialSentence = LearningSentenceInput(
  english: sampleEnglish,
  translation: '只处理新增分区。',
);
NarrationVoiceConfig voice() => NarrationVoiceConfig(
  engineFamily: 'System.Speech',
  runtimeIdentity: 'synthetic-no-engine-execution',
  runtimeEvidenceSha256: 'a' * 64,
  voiceId: 'synthetic-not-a-real-voice',
  voiceName: 'Synthetic structure only',
  helperBuildSha256: 'b' * 64,
);

final class SyntheticAvailableGate implements NarrationResourceGate {
  SyntheticAvailableGate(this.source);
  final MaterialVersion source;
  @override
  Future<void> requireAvailable({
    required NarrationSnapshot snapshot,
    required NarrationVoiceConfig voiceConfig,
    required NarrationProcessingChoice processingChoice,
  }) async {
    check(
      snapshot.materialId == source.materialId &&
          snapshot.sourceVersionId == source.versionId &&
          snapshot.sourceTextSha256 ==
              sha256.convert(utf8.encode(source.text)).toString() &&
          snapshot.sentences.single.english == sampleEnglish,
      'trusted synthetic gate checks actual immutable source and English',
    );
  }
}

final class ControlledMaterials
    implements MaterialStore, IdempotentArtifactStore {
  ControlledMaterials(this.real);
  final FileMaterialStore real;
  bool blockSourceRead = false;
  String? unreadableArtifact;
  bool blockArtifactReads = false;
  int blockedArtifactReads = 0;
  final artifactReadsEntered = Completer<void>(),
      releaseArtifactReads = Completer<void>();
  bool blockLookup = false, blockRegistration = false;
  Object? lookupError;
  int registerCalls = 0;
  final sourceReadEntered = Completer<void>(),
      releaseSourceRead = Completer<void>();
  final lookupEntered = Completer<void>(), releaseLookup = Completer<void>();
  final registrationEntered = Completer<void>(),
      releaseRegistration = Completer<void>();
  @override
  String get trustedOwnerId => real.trustedOwnerId;
  @override
  RecoveryReport get recoveryReport => real.recoveryReport;
  @override
  Future<MaterialVersion> readVersion(String id) async {
    if (blockSourceRead) {
      if (!sourceReadEntered.isCompleted) sourceReadEntered.complete();
      await releaseSourceRead.future;
    }
    return real.readVersion(id);
  }

  @override
  Future<MaterialDraft> createDraft({
    required String title,
    String text = '',
    Iterable<ArtifactRef> artifacts = const [],
  }) => real.createDraft(title: title, text: text, artifacts: artifacts);
  @override
  Future<MaterialDraft> readDraft(String id) => real.readDraft(id);
  @override
  Future<List<MaterialDraft>> listDrafts() => real.listDrafts();
  @override
  Future<MaterialDraft> updateDraft({
    required String materialId,
    required int expectedRevision,
    String? title,
    String? text,
    Iterable<ArtifactRef>? artifacts,
  }) => real.updateDraft(
    materialId: materialId,
    expectedRevision: expectedRevision,
    title: title,
    text: text,
    artifacts: artifacts,
  );
  @override
  Future<MaterialVersion> confirmVersion({
    required String materialId,
    required int expectedRevision,
  }) => real.confirmVersion(
    materialId: materialId,
    expectedRevision: expectedRevision,
  );
  @override
  Future<List<MaterialVersion>> listVersions(String id) =>
      real.listVersions(id);
  @override
  Future<ArtifactRef> importArtifact(Uint8List bytes) =>
      real.importArtifact(bytes);
  @override
  Future<Uint8List> readArtifact(ArtifactRef ref) async {
    if (blockArtifactReads) {
      if (++blockedArtifactReads >= 2 && !artifactReadsEntered.isCompleted)
        artifactReadsEntered.complete();
      await releaseArtifactReads.future;
    }
    if (ref.artifactId == unreadableArtifact)
      throw const MaterialStoreException(MaterialErrorCode.missingArtifact);
    return real.readArtifact(ref);
  }

  @override
  Future<ArtifactRef> registerArtifactOnce({
    required String operationKey,
    required String expectedSha256,
    required Uint8List bytes,
  }) async {
    registerCalls++;
    if (blockRegistration) {
      if (!registrationEntered.isCompleted) registrationEntered.complete();
      await releaseRegistration.future;
    }
    return real.registerArtifactOnce(
      operationKey: operationKey,
      expectedSha256: expectedSha256,
      bytes: bytes,
    );
  }

  @override
  Future<ArtifactRef?> findArtifactRegistration(String key) async {
    if (blockLookup) {
      if (!lookupEntered.isCompleted) lookupEntered.complete();
      await releaseLookup.future;
    }
    if (lookupError != null) throw lookupError!;
    return real.findArtifactRegistration(key);
  }

  @override
  Future<void> close() => real.close();
}

final class Lab {
  Lab(
    this.materials,
    this.learning,
    this.learningRoot,
    this.source,
    this.candidateId,
  );
  final ControlledMaterials materials;
  FileLearningStore learning;
  final Directory learningRoot;
  final MaterialVersion source;
  final String candidateId;
  Object? expectedCloseError;
  static Future<Lab> open({
    bool mediaCandidate = false,
    NarrationWorker? worker,
    NarrationNotStartedVerifier? verifier,
  }) async {
    final root = await Directory.systemTemp.createTemp('shiyu-narration-qa-');
    final real = await FileMaterialStore.open(
      root: Directory('${root.path}/materials'),
      trustedOwnerId: 'narration-operation-synthetic-owner',
    );
    final materials = ControlledMaterials(real);
    final draft = await materials.createDraft(
      title: 'Original synthetic sample',
      text: '这是原创分区说明。',
    );
    final source = await materials.confirmVersion(
      materialId: draft.materialId,
      expectedRevision: draft.revision,
    );
    final learningRoot = Directory('${root.path}/learning');
    final learning = await FileLearningStore.open(
      root: learningRoot,
      materials: materials,
      narrationResourceGate: SyntheticAvailableGate(source),
      narrationWorker: worker,
      notStartedVerifier: verifier,
    );
    const sender = CandidateSender(
      integrationId: 'synthetic-only',
      transport: CandidateTransport.controlledTest,
    );
    final input = LearningCandidateInput(
      materialId: source.materialId,
      materialVersionId: source.versionId,
      sourceTextSha256: sha256.convert(utf8.encode(source.text)).toString(),
      deliveryId: 'synthetic-no-model-call',
      sentences: const [initialSentence],
      declaration: const SourceDeclaration(
        preparation: 'Synthetic structure only, not a model or audio effect.',
      ),
    );
    final received = mediaCandidate
        ? await learning.receiveMediaCandidate(
            sender: sender,
            input: LearningMediaCandidateInput(
              text: input,
              media: LearningCandidateMediaInput(
                artifact: await materials.importArtifact(
                  pcmTone(const Duration(seconds: 1), sampleRate: 16000),
                ),
                englishSha256: NarrationCodec.sha256Of(
                  NarrationEnglishText([sampleEnglish]),
                ),
                declaration: const SourceDeclaration(
                  preparation: 'Synthetic PCM tone, not speech or narration.',
                ),
                timingDeclaration: 'Synthetic exact one-second fixture only',
                timings: [
                  const SentenceTiming(
                    sentenceIndex: 0,
                    startMs: 0,
                    endMs: 1000,
                  ),
                ],
              ),
            ),
          )
        : await learning.receiveCandidate(sender: sender, input: input);
    return Lab(materials, learning, learningRoot, source, received.candidateId);
  }

  NarrationPrepareRequest request([String id = 'synthetic-narration-1']) =>
      NarrationPrepareRequest(
        candidateId: candidateId,
        expectedRevision: 1,
        requestId: id,
        voiceConfig: voice(),
        processingChoice: NarrationProcessingChoice(
          usePurpose: NarrationUsePurpose.originalSyntheticPrivateTest,
          rightsEvidence: 'synthetic test declaration only',
          disclosureId: 'n1-synthetic-v1',
          networkPolicy: NarrationNetworkPolicy.unknownEnginePublicSampleOnly,
        ),
      );
  Future<void> close() async {
    try {
      await learning.close();
    } catch (error) {
      check(
        expectedCloseError != null && identical(error, expectedCloseError),
        'unexpected close failure must not be swallowed',
      );
    }
    await materials.close();
  }

  Future<Map<String, dynamic>> persisted() async =>
      (jsonDecode(
            await File(
              '${learningRoot.path}/${sha256.convert(utf8.encode('learning-owner:${materials.trustedOwnerId}'))}/learning.json',
            ).readAsString(),
          ) as Map<String, dynamic>)['payload']
          as Map<String, dynamic>;
}

Future<void> main() async {
  var passed = 0, failed = 0;
  Future<void> run(
    String name,
    Future<void> Function(Lab) body, {
    bool mediaCandidate = false,
  }) async {
    final lab = await Lab.open(mediaCandidate: mediaCandidate);
    try {
      await body(lab);
      passed++;
      stdout.writeln('PASS $name');
    } catch (error) {
      failed++;
      stderr.writeln(
        'FAIL $name: ${error.runtimeType}${error is StateError ? ': ${error.message}' : ''}',
      );
    } finally {
      if (!lab.materials.releaseSourceRead.isCompleted)
        lab.materials.releaseSourceRead.complete();
      if (!lab.materials.releaseLookup.isCompleted)
        lab.materials.releaseLookup.complete();
      if (!lab.materials.releaseRegistration.isCompleted)
        lab.materials.releaseRegistration.complete();
      await lab.close();
    }
  }

  await run(
    'prepare intent becomes verified snapshot without permitting implicit partial',
    (lab) async {
      final intent = await lab.learning.prepare(lab.request());
      check(
        intent.state == NarrationOperationState.preparing &&
            !intent.snapshotReady &&
            !intent.activeConsent &&
            !intent.currentlyApplicable &&
            intent.historicalReceipt!.accepted,
        'intent ACK is not a ready snapshot or active consent',
      );
      await lab.learning.drainNarrationOperations();
      final current = await lab.learning.read(intent.operationId);
      check(
        current.state == NarrationOperationState.queued &&
            current.snapshotReady &&
            current.activeConsent &&
            current.currentlyApplicable &&
            (await lab.learning.listVersions()).isEmpty,
        'real artifact registration completes without inventing an audio learning version',
      );
      var denied = false;
      try {
        await lab.learning.confirmCandidate(
          candidateId: lab.candidateId,
          expectedRevision: 1,
        );
      } on LearningStoreException catch (error) {
        check(
          error.code == LearningErrorCode.invalidState,
          'explicit text-only choice required',
        );
        denied = true;
      }
      check(
        denied,
        'a selected narration flow must never silently confirm as partial',
      );
    },
  );
  await run('Material source read does not hold Learning editing queue', (
    lab,
  ) async {
    lab.materials.blockSourceRead = true;
    final pending = lab.learning
        .prepare(lab.request())
        .then<LearningStoreException?>(
          (_) => null,
          onError: (Object e, StackTrace _) {
            if (e is LearningStoreException) return e;
            throw e;
          },
        );
    await lab.materials.sourceReadEntered.future;
    final edit = lab.learning.reviseCandidate(
      candidateId: lab.candidateId,
      expectedRevision: 1,
      sentences: const [
        LearningSentenceInput(english: sampleEnglish, translation: '中文校对已更正。'),
      ],
    );
    final completedWhileHeld = await Future.any([
      edit.then((_) => true),
      Future<bool>.delayed(const Duration(milliseconds: 300), () => false),
    ]);
    lab.materials.releaseSourceRead.complete();
    await edit;
    final result = await pending;
    check(
      completedWhileHeld,
      'source-read latency must not block candidate editing',
    );
    check(
      result?.code == LearningErrorCode.revisionConflict,
      'full revision CAS rejects consent for the older Chinese snapshot',
    );
    await lab.learning.drainNarrationOperations();
    check(
      (await lab.learning.listVersions()).isEmpty,
      'conflict must not create learning content',
    );
  });
  await run(
    'explicit text-only confirmation is atomic and its ACK survives cancellation and reopening',
    (lab) async {
      final intent = await lab.learning.prepare(lab.request());
      await lab.learning.drainNarrationOperations();
      final queued = await lab.learning.read(intent.operationId);
      await lab.learning.cancel(
        operationId: intent.operationId,
        expectedOperationRevision: queued.revision,
      );
      final version = await (lab.learning as dynamic).confirmTextOnlyCandidate(
        candidateId: lab.candidateId,
        expectedRevision: 1,
        confirmationRequestId: 'synthetic-text-only-confirm-1',
      ) as LearningVersion;
      check(
        version.state == LearningState.partial &&
            version.media == null &&
            (await lab.learning.listVersions()).length == 1,
        'explicit opt-out creates exactly one partial version',
      );
      final replay = await (lab.learning as dynamic).confirmTextOnlyCandidate(
        candidateId: lab.candidateId,
        expectedRevision: 1,
        confirmationRequestId: 'synthetic-text-only-confirm-1',
      ) as LearningVersion;
      check(
        replay.binding.learningVersionId == version.binding.learningVersionId,
        'same request returns historical fixed version',
      );
      var conflict = false;
      try {
        await (lab.learning as dynamic).confirmTextOnlyCandidate(
          candidateId: lab.candidateId,
          expectedRevision: 2,
          confirmationRequestId: 'synthetic-text-only-confirm-1',
        );
      } on LearningStoreException catch (error) {
        conflict = error.code == LearningErrorCode.deliveryConflict;
      }
      check(
        conflict,
        'same request with changed payload conflicts before confirmed-state handling',
      );
      var newRequestDenied = false;
      try {
        await (lab.learning as dynamic).confirmTextOnlyCandidate(
          candidateId: lab.candidateId,
          expectedRevision: 1,
          confirmationRequestId: 'another-confirm-request',
        );
      } on LearningStoreException catch (error) {
        newRequestDenied = error.code == LearningErrorCode.invalidState;
      }
      check(
        newRequestDenied,
        'new request cannot manufacture another confirmation after confirmed',
      );
      await lab.learning.close();
      lab.learning = await FileLearningStore.open(
        root: lab.learningRoot,
        materials: lab.materials,
      );
      final reopened = await (lab.learning as dynamic).confirmTextOnlyCandidate(
        candidateId: lab.candidateId,
        expectedRevision: 1,
        confirmationRequestId: 'synthetic-text-only-confirm-1',
      ) as LearningVersion;
      check(
        reopened.binding.learningVersionId ==
                version.binding.learningVersionId &&
            (await lab.learning.listVersions()).length == 1,
        'durable ACK does not depend on current resource gate',
      );
    },
  );
  await run(
    'B2 text-only keeps original media declarations and ignores unavailable old audio for its historical ACK',
    (lab) async {
      final before =
          (await lab.persisted())['candidates'][lab.candidateId] as Map;
      final original = jsonEncode(before['originalMedia']);
      final intent = await lab.learning.prepare(lab.request());
      await lab.learning.drainNarrationOperations();
      final edition = await lab.learning.confirmTextOnlyCandidate(
        candidateId: lab.candidateId,
        expectedRevision: 1,
        confirmationRequestId: 'b2-text-only-1',
      );
      check(
        edition.state == LearningState.partial &&
            edition.media == null &&
            edition.candidateMediaReview == null,
        'explicit text-only does not select old B2 audio',
      );
      final after =
          (await lab.persisted())['candidates'][lab.candidateId] as Map;
      check(
        jsonEncode(after['originalMedia']) == original &&
            !after.containsKey('mediaInvalidation'),
        'do not forge an English change or rewrite original media declarations',
      );
      lab.materials.unreadableArtifact =
          (after['originalMedia'] as Map)['artifact']['artifactId'] as String;
      final replay = await lab.learning.confirmTextOnlyCandidate(
        candidateId: lab.candidateId,
        expectedRevision: 1,
        confirmationRequestId: 'b2-text-only-1',
      );
      final legacyAck = await lab.learning.confirmCandidate(
        candidateId: lab.candidateId,
        expectedRevision: 1,
      );
      check(
        replay.binding.learningVersionId == edition.binding.learningVersionId &&
            legacyAck.binding.learningVersionId ==
                edition.binding.learningVersionId,
        'confirmed ACK is not lost to later audio unavailability or local invalidity',
      );
      check(
        !(await lab.learning.read(intent.operationId)).currentlyApplicable,
        'textOnly fences prior local narration choice',
      );
    },
    mediaCandidate: true,
  );
  await run(
    'B2 without a local choice keeps its original ready confirmation behavior',
    (lab) async {
      final edition = await lab.learning.confirmCandidate(
        candidateId: lab.candidateId,
        expectedRevision: 1,
      );
      check(
        edition.state == LearningState.ready && edition.media != null,
        'legacy B2 is not silently downgraded',
      );
    },
    mediaCandidate: true,
  );
  await run(
    'cancel while registry lookup waits starts no Material registration',
    (lab) async {
      lab.materials.blockLookup = true;
      final intent = await lab.learning.prepare(lab.request());
      await lab.materials.lookupEntered.future;
      final cancelled = await lab.learning.cancel(
        operationId: intent.operationId,
        expectedOperationRevision: intent.revision,
      );
      check(
        cancelled.state == NarrationOperationState.cancelRequested,
        'pending admitted lookup is not invented as completed execution',
      );
      lab.materials.releaseLookup.complete();
      await lab.learning.drainNarrationOperations();
      final after = await lab.learning.read(intent.operationId);
      check(
        after.state == NarrationOperationState.cancelled &&
            !after.snapshotReady &&
            !after.activeConsent &&
            lab.materials.registerCalls == 0,
        'cancel before new write does not start it',
      );
    },
  );
  await run(
    'cancel during an admitted registration leaves its completed snapshot unattached',
    (lab) async {
      lab.materials.blockRegistration = true;
      final intent = await lab.learning.prepare(lab.request());
      await lab.materials.registrationEntered.future;
      await lab.learning.cancel(
        operationId: intent.operationId,
        expectedOperationRevision: intent.revision,
      );
      lab.materials.releaseRegistration.complete();
      await lab.learning.drainNarrationOperations();
      final after = await lab.learning.read(intent.operationId);
      check(
        after.state == NarrationOperationState.cancelled &&
            after.snapshotReady &&
            !after.activeConsent &&
            !after.currentlyApplicable &&
            after.historicalReceipt!.accepted &&
            lab.materials.registerCalls == 1,
        'late registration is real but cannot reactivate consent',
      );
      check(
        (await lab.learning.listVersions()).isEmpty,
        'no audio or ready learning is invented',
      );
    },
  );
  await run(
    'English changed and changed back never revives the old narration epoch',
    (lab) async {
      lab.materials.blockRegistration = true;
      final intent = await lab.learning.prepare(lab.request());
      await lab.materials.registrationEntered.future;
      await lab.learning.reviseCandidate(
        candidateId: lab.candidateId,
        expectedRevision: 1,
        sentences: const [
          LearningSentenceInput(
            english: 'A changed synthetic sentence.',
            translation: '合成改句。',
          ),
        ],
      );
      lab.materials.releaseRegistration.complete();
      await lab.learning.drainNarrationOperations();
      await lab.learning.reviseCandidate(
        candidateId: lab.candidateId,
        expectedRevision: 2,
        sentences: const [initialSentence],
      );
      final old = await lab.learning.read(intent.operationId);
      check(
        old.state == NarrationOperationState.stale &&
            !old.currentlyApplicable &&
            !old.activeConsent &&
            old.englishEpoch == 0,
        'historical binding remains invalid even if text returns',
      );
      final persisted =
          (await lab.persisted())['candidates'][lab.candidateId] as Map;
      check(
        persisted['englishEpoch'] == 2,
        'both English changes advance the durable epoch',
      );
      final replay = await lab.learning.prepare(lab.request());
      check(
        replay.operationId == intent.operationId &&
            !replay.currentlyApplicable &&
            lab.materials.registerCalls == 1,
        'historical ACK replay cannot resubmit or revive the snapshot',
      );
    },
  );
  await run(
    'Chinese-only change after consent activation preserves current English applicability',
    (lab) async {
      final intent = await lab.learning.prepare(lab.request());
      await lab.learning.drainNarrationOperations();
      await lab.learning.reviseCandidate(
        candidateId: lab.candidateId,
        expectedRevision: 1,
        sentences: const [
          LearningSentenceInput(english: sampleEnglish, translation: '新的中文校对。'),
        ],
      );
      final current = await lab.learning.read(intent.operationId);
      check(
        current.currentlyApplicable &&
            current.activeConsent &&
            current.inputRevision == 1 &&
            current.englishEpoch == 0,
        'Chinese-only edit does not pretend old snapshot is the current complete revision',
      );
    },
  );
  await run('retire before background start fences new Material IO', (
    lab,
  ) async {
    final intent = await lab.learning.prepare(lab.request());
    lab.learning.retireNarrationAdmission();
    await lab.learning.drainNarrationOperations();
    final current = await lab.learning.read(intent.operationId);
    check(
      current.state == NarrationOperationState.stale &&
          !current.currentlyApplicable &&
          !current.activeConsent &&
          lab.materials.registerCalls == 0,
      'retire cannot start a new write after returning the intent',
    );
  });
  await run(
    'close waits admitted Material IO outside Learning queue and never activates its late result',
    (lab) async {
      lab.materials.blockRegistration = true;
      final intent = await lab.learning.prepare(lab.request());
      await lab.materials.registrationEntered.future;
      var closed = false;
      final closing = lab.learning.close().then((_) {
        closed = true;
      });
      await Future<void>.delayed(const Duration(milliseconds: 100));
      check(!closed, 'close must await actual admitted registration');
      lab.materials.releaseRegistration.complete();
      await closing;
      lab.learning = await FileLearningStore.open(
        root: lab.learningRoot,
        materials: lab.materials,
      );
      final current = await lab.learning.read(intent.operationId);
      check(
        current.state == NarrationOperationState.stale &&
            current.snapshotReady &&
            !current.activeConsent &&
            !current.currentlyApplicable &&
            (await lab.learning.listVersions()).isEmpty,
        'late result remains unattached after closing and reopening',
      );
    },
  );
  await run(
    'registry hold is not interpreted as absent and drain rejects uncertain work',
    (lab) async {
      final original = const MaterialStoreException(
        MaterialErrorCode.recoveryHold,
      );
      lab.materials.lookupError = original;
      lab.expectedCloseError = original;
      final intent = await lab.learning.prepare(lab.request());
      Object? actual;
      try {
        await lab.learning.drainNarrationOperations();
      } catch (error) {
        actual = error;
      }
      check(
        identical(actual, original) && lab.materials.registerCalls == 0,
        'lookup failure does not create a second write',
      );
      final current = await lab.learning.read(intent.operationId);
      check(
        current.state == NarrationOperationState.unknown &&
            !current.activeConsent &&
            !current.currentlyApplicable,
        'unknown is not converted to queued or cancelled',
      );
    },
  );
  await run(
    'cross-candidate text-only request conflict has no implicit cancellation',
    (lab) async {
      await lab.learning.prepare(lab.request());
      await lab.learning.drainNarrationOperations();
      await lab.learning.confirmTextOnlyCandidate(
        candidateId: lab.candidateId,
        expectedRevision: 1,
        confirmationRequestId: 'shared-owner-request',
      );
      final received = await lab.learning.receiveCandidate(
        sender: const CandidateSender(
          integrationId: 'synthetic-only',
          transport: CandidateTransport.controlledTest,
        ),
        input: LearningCandidateInput(
          materialId: lab.source.materialId,
          materialVersionId: lab.source.versionId,
          sourceTextSha256: sha256
              .convert(utf8.encode(lab.source.text))
              .toString(),
          deliveryId: 'second-candidate',
          sentences: const [initialSentence],
          declaration: const SourceDeclaration(
            preparation: 'Synthetic structure only.',
          ),
        ),
      );
      final original = lab.request('second-operation');
      final intent = await lab.learning.prepare(
        NarrationPrepareRequest(
          candidateId: received.candidateId,
          expectedRevision: 1,
          requestId: original.requestId,
          voiceConfig: original.voiceConfig,
          processingChoice: original.processingChoice,
        ),
      );
      await lab.learning.drainNarrationOperations();
      final before = jsonEncode(await lab.persisted());
      var conflict = false;
      try {
        await lab.learning.confirmTextOnlyCandidate(
          candidateId: received.candidateId,
          expectedRevision: 1,
          confirmationRequestId: 'shared-owner-request',
        );
      } on LearningStoreException catch (error) {
        check(
          error.code == LearningErrorCode.deliveryConflict,
          'must reject changed delivery',
        );
        conflict = true;
      }
      check(
        conflict &&
            (await lab.learning.read(intent.operationId)).currentlyApplicable &&
            before == jsonEncode(await lab.persisted()),
        'failed request changes neither memory authority nor persisted state',
      );
      final queued = await lab.learning.read(intent.operationId);
      var revisionConflict = false;
      try {
        await lab.learning.cancel(
          operationId: intent.operationId,
          expectedOperationRevision: queued.revision - 1,
        );
      } on LearningStoreException catch (error) {
        check(
          error.code == LearningErrorCode.revisionConflict,
          'must reject stale cancel',
        );
        revisionConflict = true;
      }
      check(
        revisionConflict &&
            (await lab.learning.read(intent.operationId)).currentlyApplicable &&
            before == jsonEncode(await lab.persisted()),
        'stale cancel also has no authority side effect',
      );
    },
  );
  await run('failed drain close still terminates all Learning admission', (
    lab,
  ) async {
    final original = const MaterialStoreException(
      MaterialErrorCode.recoveryHold,
    );
    lab.materials.lookupError = original;
    lab.expectedCloseError = original;
    await lab.learning.prepare(lab.request());
    try {
      await lab.learning.drainNarrationOperations();
    } catch (error) {
      check(identical(error, original), 'actual lookup failed before close');
    }
    Object? actual;
    try {
      await lab.learning.close();
    } catch (error) {
      actual = error;
    }
    check(
      identical(actual, original),
      'close preserves original admitted work failure',
    );
    var readClosed = false, writeClosed = false;
    try {
      await lab.learning.readCandidate(lab.candidateId);
    } on LearningStoreException catch (error) {
      readClosed = error.code == LearningErrorCode.closed;
    }
    try {
      await lab.learning.reviseCandidate(
        candidateId: lab.candidateId,
        expectedRevision: 1,
        sentences: const [initialSentence],
      );
    } on LearningStoreException catch (error) {
      writeClosed = error.code == LearningErrorCode.closed;
    }
    check(
      readClosed && writeClosed,
      'failed close remains terminal for reads and writes',
    );
  });
  await run(
    'unknown persistence failure preserves the original Material diagnostic',
    (lab) async {
      final original = const MaterialStoreException(
        MaterialErrorCode.recoveryHold,
      );
      lab.materials.blockLookup = true;
      lab.materials.lookupError = original;
      lab.expectedCloseError = original;
      await lab.learning.prepare(lab.request());
      await lab.materials.lookupEntered.future;
      final before = jsonEncode(await lab.persisted());
      final partition =
          '${lab.learningRoot.path}/${sha256.convert(utf8.encode('learning-owner:${lab.materials.trustedOwnerId}'))}';
      // A real, retained filesystem conflict affects only the unknown-journal write.
      await Directory('$partition/learning.next').create();
      lab.materials.releaseLookup.complete();
      Object? actual;
      try {
        await lab.learning.drainNarrationOperations();
      } catch (error) {
        actual = error;
      }
      check(
        identical(actual, original),
        'secondary writeFailed must not replace original registry error',
      );
      check(
        await File('$partition/learning.recovery.hold').exists() &&
            before == jsonEncode(await lab.persisted()) &&
            lab.materials.registerCalls == 0,
        'injected write failure actually reached persistent hold without changing primary authority',
      );
    },
  );
  stdout.writeln('RESULT passed=$passed failed=$failed');
  if (failed > 0) exitCode = 1;
}
