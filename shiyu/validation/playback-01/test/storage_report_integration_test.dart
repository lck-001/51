import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:learning_core/learning_core.dart';
import 'package:shiyu_playback_probe/client_private_storage.dart';

import '../../../packages/learning_core/test/narration_operation_regression.dart'
    as f;
import '../../../packages/learning_core/test/notstarted_reconcile_regression.dart'
    as n;
import '../../../packages/learning_core/test/notstarted_failure_close_regression.dart'
    as exit_only;

final class DeferredGate implements NarrationResourceGate {
  NarrationResourceGate? delegate;
  @override
  Future<void> requireAvailable({
    required NarrationSnapshot snapshot,
    required NarrationVoiceConfig voiceConfig,
    required NarrationProcessingChoice processingChoice,
  }) async {
    final gate = delegate;
    if (gate == null) throw StateError('synthetic gate not initialized');
    await gate.requireAvailable(
      snapshot: snapshot,
      voiceConfig: voiceConfig,
      processingChoice: processingChoice,
    );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('real PrivateStorage Core Material and temporary G1 close-with-report preserve historical errors', () async {
    final parent = await Directory.systemTemp.createTemp(
      'synthetic-storage-report-',
    );
    final worker = n.ControlledNotStartedWorker(), gate = DeferredGate();
    final storage = await ClientPrivateStorage.open(
      root: Directory('${parent.path}/profile'),
      proxyCommand: ['absent-proxy-never-started.exe'],
      selection: (_) async => null,
      narrationWorker: worker,
      notStartedVerifier: n.ControlledVerifier(worker),
      narrationResourceGate: gate,
    );
    expect(storage.rootLock.isHeld, isTrue);
    final d = await storage.materials.createDraft(
      title: 'Synthetic source',
      text: 'Synthetic source only',
    );
    final source = await storage.materials.confirmVersion(
      materialId: d.materialId,
      expectedRevision: d.revision,
    );
    gate.delegate = f.SyntheticAvailableGate(source);
    final c = await storage.learning.receiveCandidate(
      sender: const CandidateSender(
        integrationId: 'synthetic',
        transport: CandidateTransport.controlledTest,
      ),
      input: LearningCandidateInput(
        materialId: source.materialId,
        materialVersionId: source.versionId,
        sourceTextSha256: sha256.convert(utf8.encode(source.text)).toString(),
        deliveryId: 'synthetic-storage-report',
        sentences: const [
          LearningSentenceInput(
            english: f.sampleEnglish,
            translation: 'Synthetic only',
          ),
        ],
        declaration: const SourceDeclaration(
          preparation: 'Synthetic structure only; no Native or speech',
        ),
      ),
    );
    final p = await storage.learning.prepare(
      NarrationPrepareRequest(
        candidateId: c.candidateId,
        expectedRevision: 1,
        requestId: 'synthetic-storage-prepare',
        voiceConfig: f.voice(),
        processingChoice: NarrationProcessingChoice(
          usePurpose: NarrationUsePurpose.originalSyntheticPrivateTest,
          rightsEvidence: 'synthetic only',
          disclosureId: 'synthetic',
          networkPolicy: NarrationNetworkPolicy.unknownEnginePublicSampleOnly,
        ),
      ),
    );
    await storage.learning.drainNarrationOperations();
    final q = await storage.learning.read(p.operationId);
    await storage.learning.runNarration(
      operationId: q.operationId,
      expectedOperationRevision: q.revision,
    );
    Object? original;
    try {
      await storage.learning.drainNarrationOperations();
    } catch (e) {
      original = e;
    }
    expect(original, same(worker.originalError));
    expect(storage.writersDrained, isFalse);
    expect(storage.storesClosed, isFalse);
    expect(storage.authorityReleased, isFalse);
    await storage.learning.reconcileNarrationNotStarted(
      operationId: q.operationId,
      expectedOperationRevision: 4,
      expectedCurrentFence: 2,
      evidence: worker.originalError!.evidence,
    );
    final report = await storage.drainWritersWithReport();
    expect(report.settledWithHistoricalErrors, isTrue);
    expect(storage.writersDrained, isFalse);
    expect(storage.writersSettled, isTrue);
    expect(storage.rootLock.isHeld, isTrue);
    final receipt = await storage.closeStoresAndAuthorityWithReport();
    expect(storage.learning.isNarrationCloseReceiptCurrent(receipt), isTrue);
    expect(
      receipt.report.historicalErrors.any((e) => identical(e.error, original)),
      isTrue,
    );
    expect(storage.storesClosed, isTrue);
    expect(storage.authorityReleased, isTrue);
    expect(storage.rootLock.isHeld, isFalse);
    expect(await storage.closeStoresAndAuthorityWithReport(), same(receipt));
    expect(worker.calls, 1);
  });
  test('actual-shaped StateError admission0 failure exit keeps unknown Store unchanged', () async {
    final parent = await Directory.systemTemp.createTemp(
      'synthetic-storage-failure-exit-',
    );
    final worker = exit_only.PlainNotStartedWorker(), gate = DeferredGate();
    var pickerCalls = 0;
    final storage = await ClientPrivateStorage.open(
      root: Directory('${parent.path}/profile'),
      proxyCommand: ['absent-proxy-never-started.exe'],
      selection: (_) async {
        pickerCalls++;
        return null;
      },
      narrationWorker: worker,
      notStartedVerifier: exit_only.PlainVerifier(worker),
      narrationResourceGate: gate,
    );
    final d = await storage.materials.createDraft(
      title: 'Synthetic source',
      text: 'Synthetic source only',
    );
    final source = await storage.materials.confirmVersion(
      materialId: d.materialId,
      expectedRevision: d.revision,
    );
    gate.delegate = f.SyntheticAvailableGate(source);
    final c = await storage.learning.receiveCandidate(
      sender: const CandidateSender(
        integrationId: 'synthetic',
        transport: CandidateTransport.controlledTest,
      ),
      input: LearningCandidateInput(
        materialId: source.materialId,
        materialVersionId: source.versionId,
        sourceTextSha256: sha256.convert(utf8.encode(source.text)).toString(),
        deliveryId: 'synthetic-storage-failure',
        sentences: const [
          LearningSentenceInput(
            english: f.sampleEnglish,
            translation: 'Synthetic only',
          ),
        ],
        declaration: const SourceDeclaration(
          preparation: 'Synthetic only, no Native speech',
        ),
      ),
    );
    final p = await storage.learning.prepare(
      NarrationPrepareRequest(
        candidateId: c.candidateId,
        expectedRevision: 1,
        requestId: 'synthetic-failure-prepare',
        voiceConfig: f.voice(),
        processingChoice: NarrationProcessingChoice(
          usePurpose: NarrationUsePurpose.originalSyntheticPrivateTest,
          rightsEvidence: 'synthetic only',
          disclosureId: 'synthetic',
          networkPolicy: NarrationNetworkPolicy.unknownEnginePublicSampleOnly,
        ),
      ),
    );
    await storage.learning.drainNarrationOperations();
    final q = await storage.learning.read(p.operationId);
    await storage.learning.runNarration(
      operationId: q.operationId,
      expectedOperationRevision: q.revision,
    );
    Object? original;
    try {
      await storage.learning.drainNarrationOperations();
    } catch (e) {
      original = e;
    }
    expect(original, same(worker.originalError));
    final report = await storage.learning.readNarrationDrainReport();
    expect(report.quiescent, isTrue);
    expect(report.pendingLifetimes, 0);
    expect(report.admissionSealed, isFalse);
    expect(report.unresolvedOperations, [q.operationId]);
    expect(storage.storesClosed, isFalse);
    expect(storage.rootLock.isHeld, isTrue);
    final manifest = File(
      '${storage.rootLock.rootDirectory.path}/learning/${sha256.convert(utf8.encode('learning-owner:${storage.materials.trustedOwnerId}'))}/learning.json',
    );
    final before = await manifest.readAsBytes();
    final intent = NarrationFailureCloseIntent(
      operationId: q.operationId,
      expectedOperationRevision: 4,
      expectedCurrentFence: 2,
      evidence: worker.evidence,
    );
    await storage.drainWritersWithReport(failureCloseIntent: intent);
    final receipt = await storage.closeStoresAndAuthorityWithReport();
    expect(receipt.semanticReconciled, isFalse);
    expect(receipt.report.unresolvedOperations, [q.operationId]);
    expect(receipt.report.historicalErrors.single.error, same(original));
    expect(storage.storesClosed, isTrue);
    expect(storage.authorityReleased, isTrue);
    expect(storage.rootLock.isHeld, isFalse);
    expect(await manifest.readAsBytes(), before);
    expect(worker.calls, 1);
    expect(pickerCalls, 0);
  });
}
