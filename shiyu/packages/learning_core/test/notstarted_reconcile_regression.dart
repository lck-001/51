import 'dart:async';
import 'dart:io';
import 'dart:convert';

import 'package:learning_core/learning_core.dart';

import 'narration_operation_regression.dart' as f;

int negativeChecks = 0;

final class ControlledNotStartedWorker implements NarrationWorker {
  NarrationWorkerInput? input;
  NarrationNotStarted? originalError;
  int calls = 0;
  NarrationNotStartedEvidence evidence(
    NarrationWorkerInput value, {
    String? requestSha,
    String? brokerSha,
  }) => NarrationNotStartedEvidence(
    input: value,
    requestSha256: requestSha ?? '1' * 64,
    brokerSourceSha256: brokerSha ?? '2' * 64,
    ownerContextSha256: '3' * 64,
    proofSha256: '4' * 64,
    sealed: true,
    nativeEntered: false,
    requestSettled: true,
    writersAdmitted: false,
    transportSettled: true,
  );
  @override
  Future<NarrationWorkerOutput> run(
    NarrationWorkerInput value, {
    required Future<void> stopRequested,
  }) async {
    calls++;
    input = value;
    originalError = NarrationNotStarted(evidence(value));
    throw originalError!;
  }
}

final class ControlledVerifier implements NarrationNotStartedVerifier {
  ControlledVerifier(this.worker);
  final ControlledNotStartedWorker worker;
  bool verifyInputIdentity = true;
  int calls = 0;
  @override
  Future<void> verify(NarrationNotStartedEvidence evidence) async {
    calls++;
    f.check(
      (!verifyInputIdentity || identical(evidence.input, worker.input)) &&
          evidence.requestSha256 == '1' * 64 &&
          evidence.brokerSourceSha256 == '2' * 64 &&
          evidence.ownerContextSha256 == '3' * 64 &&
          evidence.proofSha256 == '4' * 64,
      'synthetic exact original retained ticket/request/source/owner proof',
    );
  }
}

NarrationWorkerInput clone(
  NarrationWorkerInput x, {
  String? runId,
  String? attempt,
  String? source,
  String? snapshot,
  String? owner,
  String? operation,
  int? fence,
  int? epoch,
}) => NarrationWorkerInput(
  scope: NarrationScope(
    scopeId: x.scope.scopeId,
    ownerId: owner ?? x.scope.ownerId,
  ),
  operationId: operation ?? x.operationId,
  operationRevision: x.operationRevision,
  attemptId: attempt ?? x.attemptId,
  fence: fence ?? x.fence,
  consentId: x.consentId,
  consentEpoch: epoch ?? x.consentEpoch,
  runId: runId ?? x.runId,
  materialId: x.materialId,
  sourceVersionId: source ?? x.sourceVersionId,
  sourceTextSha256: x.sourceTextSha256,
  candidateId: x.candidateId,
  inputRevision: x.inputRevision,
  englishEpoch: x.englishEpoch,
  snapshotSha256: snapshot ?? x.snapshotSha256,
  englishSha256: x.englishSha256,
  englishSentences: x.englishSentences,
  voiceConfig: x.voiceConfig,
  processingChoice: x.processingChoice,
);
Future<void> rejected(Future<Object?> action) async {
  var denied = false;
  try {
    await action;
  } catch (_) {
    denied = true;
  }
  f.check(denied, 'negative must reject');
  negativeChecks++;
}

Future<void> main(List<String> args) async {
  final worker = ControlledNotStartedWorker();
  final actualVerifier = ControlledVerifier(worker);
  final lab = await f.Lab.open(worker: worker, verifier: actualVerifier);
  final prepared = await lab.learning.prepare(lab.request());
  await lab.learning.drainNarrationOperations();
  final queued = await lab.learning.read(prepared.operationId);
  await lab.learning.runNarration(
    operationId: queued.operationId,
    expectedOperationRevision: queued.revision,
  );
  Object? sticky;
  try {
    await lab.learning.drainNarrationOperations();
  } catch (e) {
    sticky = e;
  }
  f.check(
    identical(sticky, worker.originalError),
    'RED: old drain retains original typed failure',
  );
  lab.expectedCloseError = sticky;
  final op = await lab.learning.read(prepared.operationId),
      rawBefore = await lab.persisted();
  final before = rawBefore['narrationOperations'][op.operationId] as Map;
  f.check(
    op.state == NarrationOperationState.unknown &&
        op.revision == 4 &&
        before['fence'] == 2 &&
        worker.input!.operationRevision == 3 &&
        worker.input!.fence == 1 &&
        !op.activeConsent,
    'real queue produces rev4/current fence2 while original dispatch retains rev3/fence1',
  );
  final unresolvedReport = await lab.learning.readNarrationDrainReport();
  f.check(
    unresolvedReport.quiescent &&
        !unresolvedReport.semanticallySettled &&
        unresolvedReport.unresolvedOperations.contains(op.operationId),
    'unknown admission stays unresolved before authoritative reconcile',
  );
  final witness = worker.originalError!.evidence;
  for (final flags in [
    [false, false, true, false, true],
    [true, true, true, false, true],
    [true, false, false, false, true],
    [true, false, true, true, true],
    [true, false, true, false, false],
  ]) {
    var denied = false;
    try {
      NarrationNotStartedEvidence(
        input: worker.input!,
        requestSha256: '1' * 64,
        brokerSourceSha256: '2' * 64,
        ownerContextSha256: '3' * 64,
        proofSha256: '4' * 64,
        sealed: flags[0],
        nativeEntered: flags[1],
        requestSettled: flags[2],
        writersAdmitted: flags[3],
        transportSettled: flags[4],
      );
    } catch (_) {
      denied = true;
    }
    f.check(denied, 'unsealed/entered/unsettled proof construction refuses');
    negativeChecks++;
  }

  Future<NarrationOperationView> reconcile(
    NarrationNotStartedEvidence e, {
    int rev = 4,
    int fence = 2,
  }) => lab.learning.reconcileNarrationNotStarted(
    operationId: op.operationId,
    expectedOperationRevision: rev,
    expectedCurrentFence: fence,
    evidence: e,
  );
  await rejected(reconcile(witness, rev: 3));
  await rejected(reconcile(witness, fence: 1));
  await rejected(
    reconcile(worker.evidence(worker.input!, requestSha: '5' * 64)),
  );
  await rejected(
    reconcile(worker.evidence(worker.input!, brokerSha: '5' * 64)),
  );
  await rejected(
    reconcile(
      NarrationNotStartedEvidence(
        input: worker.input!,
        requestSha256: '1' * 64,
        brokerSourceSha256: '2' * 64,
        ownerContextSha256: '5' * 64,
        proofSha256: '4' * 64,
        sealed: true,
        nativeEntered: false,
        requestSettled: true,
        writersAdmitted: false,
        transportSettled: true,
      ),
    ),
  );
  actualVerifier.verifyInputIdentity =
      false; // Exercise Core checks past a synthetic verifier.
  for (final changed in [
    clone(worker.input!, runId: '6' * 32),
    clone(worker.input!, attempt: '6' * 32),
    clone(worker.input!, source: '6' * 32),
    clone(worker.input!, snapshot: '6' * 64),
    clone(worker.input!, owner: 'other-synthetic-owner'),
    clone(worker.input!, operation: '6' * 32),
    clone(worker.input!, fence: 2),
    clone(worker.input!, epoch: 9),
  ]) {
    await rejected(reconcile(worker.evidence(changed)));
  }
  actualVerifier.verifyInputIdentity = true;
  final still = await lab.learning.read(op.operationId);
  f.check(
    still.state == NarrationOperationState.unknown && still.revision == 4,
    'negatives do not write or revive operation',
  );
  final result = await reconcile(witness), persisted = await lab.persisted();
  final after = persisted['narrationOperations'][op.operationId] as Map;
  f.check(
    result.state == NarrationOperationState.cancelled &&
        result.revision == 5 &&
        !result.activeConsent &&
        result.workerTerminal == null &&
        after['fence'] == 2 &&
        after['runAdmission']['runId'] == worker.input!.runId,
    'CAS settles NotStarted without inventing exited process, resetting fence or deleting admission',
  );
  f.check(
    after['terminalEvidence']['kind'] == 'notStarted' &&
        after['terminalEvidence']['version'] == 1 &&
        after['terminalEvidence']['dispatchBinding']['fence'] == 1 &&
        after['terminalEvidence']['reconciledFrom']['revision'] == 4 &&
        after['terminalEvidence']['reconciledFrom']['fence'] == 2 &&
        !after['terminalEvidence'].containsKey('processExited'),
    'nested version preserves original dispatch and unknown history separately',
  );
  f.check(
    (persisted['versions'] as Map).isEmpty &&
        (persisted['narrationResultIntents'] as Map).isEmpty &&
        (persisted['narrationResultReceipts'] as Map).isEmpty &&
        worker.calls == 1,
    'no audio, learning version, resubmit or retry',
  );
  final unsealedReport = await lab.learning.readNarrationDrainReport();
  f.check(
    unsealedReport.quiescent && !unsealedReport.coreDrainSettled,
    'quiescent snapshot alone cannot certify sealed drain',
  );
  lab.learning.retireNarrationAdmission();
  try {
    await lab.learning.drainNarrationOperations();
  } catch (e) {
    f.check(identical(e, sticky), 'retirement keeps old error');
  }
  final report = await lab.learning.readNarrationDrainReport();
  f.check(
    report.quiescent &&
        report.settledWithHistoricalErrors &&
        !report.businessSucceeded &&
        report.historicalErrors.any((e) => identical(e.error, sticky)),
    'new report is settled-with-historical-errors, never historical-error deletion or business success',
  );
  Object? same;
  try {
    await lab.learning.drainNarrationOperations();
  } catch (e) {
    same = e;
  }
  f.check(
    identical(same, sticky),
    'old drain remains sticky after successful CAS',
  );
  await rejected(reconcile(witness));
  try {
    await lab.learning.close();
  } catch (e) {
    f.check(identical(e, sticky), 'same original sticky close failure');
  }
  lab.learning = await FileLearningStore.open(
    root: lab.learningRoot,
    materials: lab.materials,
    notStartedVerifier: actualVerifier,
  );
  final reopened = await lab.learning.read(op.operationId);
  f.check(
    reopened.state == NarrationOperationState.cancelled &&
        reopened.workerTerminal == null &&
        (await lab.persisted())['narrationOperations'][op
                .operationId]['terminalEvidence']['reconciledFrom']['reasonCode'] ==
            'worker_or_result_unconfirmed',
    'new schema5 reader reopens nested-version terminal and preserves prior unknown reason',
  );
  lab.expectedCloseError = null;
  await lab.close();
  final noAuthorityWorker = ControlledNotStartedWorker();
  final noAuthority = await f.Lab.open(worker: noAuthorityWorker);
  final p = await noAuthority.learning.prepare(noAuthority.request());
  await noAuthority.learning.drainNarrationOperations();
  final q = await noAuthority.learning.read(p.operationId);
  await noAuthority.learning.runNarration(
    operationId: q.operationId,
    expectedOperationRevision: q.revision,
  );
  try {
    await noAuthority.learning.drainNarrationOperations();
  } catch (e) {
    noAuthority.expectedCloseError = e;
  }
  await rejected(
    noAuthority.learning.reconcileNarrationNotStarted(
      operationId: q.operationId,
      expectedOperationRevision: 4,
      expectedCurrentFence: 2,
      evidence: noAuthorityWorker.originalError!.evidence,
    ),
  );
  f.check(
    (await noAuthority.learning.read(q.operationId)).state ==
        NarrationOperationState.unknown,
    'no owner-installed verifier means no default authority',
  );
  await noAuthority.close();
  if (args.isNotEmpty) {
    await File(args.single).writeAsString(
      jsonEncode({
        'syntheticOnly': true,
        'learningRoot': lab.learningRoot.path,
        'materialsRoot': '${lab.learningRoot.parent.path}/materials',
        'ownerId': lab.materials.trustedOwnerId,
        'operationId': op.operationId,
      }),
    );
  }
  stdout.writeln(
    'PASS real Store rev4/f2 CAS, $negativeChecks negative checks, original f1, no Native, sticky error retained',
  );
}
