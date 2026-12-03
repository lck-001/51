import 'dart:io';
import 'dart:convert';

import 'package:learning_core/learning_core.dart';

import 'narration_operation_regression.dart' as f;
import 'notstarted_reconcile_regression.dart' as n;

final class PlainNotStartedWorker implements NarrationWorker {
  NarrationWorkerInput? input;
  final StateError originalError = StateError(
    'narration_broker_rejected_before_start',
  );
  int calls = 0;
  NarrationNotStartedEvidence get evidence =>
      n.ControlledNotStartedWorker().evidence(input!);
  @override
  Future<NarrationWorkerOutput> run(
    NarrationWorkerInput value, {
    required Future<void> stopRequested,
  }) async {
    calls++;
    input = value;
    throw originalError;
  }
}

final class PlainVerifier implements NarrationNotStartedVerifier {
  PlainVerifier(this.worker);
  final PlainNotStartedWorker worker;
  @override
  Future<void> verify(NarrationNotStartedEvidence e) async {
    f.check(
      identical(e.input, worker.input) &&
          e.requestSha256 == '1' * 64 &&
          e.brokerSourceSha256 == '2' * 64 &&
          e.ownerContextSha256 == '3' * 64 &&
          e.proofSha256 == '4' * 64,
      'synthetic retained original run/request/source/owner witness, not absence',
    );
  }
}

Future<void> main() async {
  final worker = PlainNotStartedWorker(),
      verifier = PlainVerifier(PlainNotStartedWorker());
  final actualVerifier = PlainVerifier(worker),
      lab = await f.Lab.open(worker: worker, verifier: PlainVerifier(worker));
  final p = await lab.learning.prepare(lab.request());
  await lab.learning.drainNarrationOperations();
  final q = await lab.learning.read(p.operationId);
  await lab.learning.runNarration(
    operationId: q.operationId,
    expectedOperationRevision: q.revision,
  );
  Object? original;
  try {
    await lab.learning.drainNarrationOperations();
  } catch (e) {
    original = e;
  }
  f.check(
    identical(original, worker.originalError),
    'actual-shaped StateError retained before any close',
  );
  final before = jsonEncode(await lab.persisted());
  final openReport = await lab.learning.readNarrationDrainReport();
  f.check(
    openReport.quiescent &&
        openReport.pendingLifetimes == 0 &&
        !openReport.admissionSealed &&
        openReport.unresolvedOperations.single == q.operationId,
    'open + no lifetime + one historical error + semantic unknown shape',
  );
  lab.learning.retireNarrationAdmission();
  try {
    await lab.learning.drainNarrationOperations();
  } catch (_) {}
  await n.rejected(lab.learning.prepareNarrationClose());
  final intent = NarrationFailureCloseIntent(
    operationId: q.operationId,
    expectedOperationRevision: 4,
    expectedCurrentFence: 2,
    evidence: worker.evidence,
  );
  final stale = await lab.learning.prepareNarrationFailureClose(intent);
  await lab.learning.readNarrationDrainReport();
  await n.rejected(lab.learning.closeWithNarrationReport(stale));
  final token = await lab.learning.prepareNarrationFailureClose(intent);
  final receipt = await lab.learning.closeWithNarrationReport(token);
  f.check(
    !receipt.semanticReconciled &&
        receipt.report.unresolvedOperations.single == q.operationId &&
        receipt.report.settledWithHistoricalErrors &&
        receipt.report.historicalErrors.any(
          (e) => identical(e.error, original),
        ),
    'failure exit closes resources without pretending semantic reconcile or removing errors',
  );
  f.check(
    jsonEncode(await lab.persisted()) == before && worker.calls == 1,
    'target Store bytes/sequence unchanged and no re-run',
  );
  final reopened = await FileLearningStore.open(
    root: lab.learningRoot,
    materials: lab.materials,
    notStartedVerifier: actualVerifier,
  );
  await n.rejected(reopened.read(q.operationId));
  await n.rejected(
    reopened.reconcileNarrationNotStarted(
      operationId: q.operationId,
      expectedOperationRevision: 4,
      expectedCurrentFence: 2,
      evidence: worker.evidence,
    ),
  );
  f.check(
    reopened.recoveryReport.issues.any(
      (i) => i == 'recovery_hold:authority_unavailable',
    ),
    'ordinary reopen hold is not cleared by even a valid NotStarted witness',
  );
  await reopened.close();
  await lab.materials.close();
  stdout.writeln(
    'PASS actual-shaped open/admitted0/StateError1 failure-only close; unknown payload unchanged; ordinary reopen hold still blocks CAS',
  );
}
