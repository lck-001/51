import 'dart:io';

import 'package:learning_core/learning_core.dart';

import 'narration_operation_regression.dart' as f;
import 'notstarted_reconcile_regression.dart' as n;

final class ForgedPermit implements NarrationClosePermit {}

final class ForgedReceipt implements NarrationStoreCloseReceipt {
  @override
  bool get semanticReconciled => false;
  @override
  NarrationDrainReport get report => NarrationDrainReport(
    quiescent: true,
    admissionSealed: true,
    pendingLifetimes: 0,
    unresolvedOperations: [],
    historicalErrors: [],
  );
}

Future<void> main() async {
  final first = await f.Lab.open(), other = await f.Lab.open();
  first.learning.retireNarrationAdmission();
  other.learning.retireNarrationAdmission();
  await first.learning.drainNarrationOperations();
  await other.learning.drainNarrationOperations();
  final token = await first.learning.prepareNarrationClose();
  f.check(
    !first.learning.isNarrationCloseReceiptCurrent(ForgedReceipt()),
    'JSON-like report is not a Store-issued close receipt',
  );
  await n.rejected(other.learning.closeWithNarrationReport(token));
  await n.rejected(first.learning.closeWithNarrationReport(ForgedPermit()));
  await first.learning.readNarrationDrainReport(); // New real queue work invalidates generation.
  await n.rejected(first.learning.closeWithNarrationReport(token));
  final fresh = await first.learning.prepareNarrationClose();
  final receipt = await first.learning.closeWithNarrationReport(fresh);
  f.check(
    first.learning.isNarrationCloseReceiptCurrent(receipt) &&
        !other.learning.isNarrationCloseReceiptCurrent(receipt),
    'receipt belongs to exactly the closed original Store',
  );
  f.check(
    identical(await first.learning.closeWithNarrationReport(fresh), receipt),
    'same original close ack is idempotent',
  );
  await n.rejected(first.learning.closeWithNarrationReport(token));
  await first.materials.close();
  await other.close();
  final worker = n.ControlledNotStartedWorker();
  final legacy = await f.Lab.open(
    worker: worker,
    verifier: n.ControlledVerifier(worker),
  );
  final p = await legacy.learning.prepare(legacy.request());
  await legacy.learning.drainNarrationOperations();
  final q = await legacy.learning.read(p.operationId);
  await legacy.learning.runNarration(
    operationId: q.operationId,
    expectedOperationRevision: q.revision,
  );
  try {
    await legacy.learning.drainNarrationOperations();
  } catch (_) {}
  await legacy.learning.reconcileNarrationNotStarted(
    operationId: q.operationId,
    expectedOperationRevision: 4,
    expectedCurrentFence: 2,
    evidence: worker.originalError!.evidence,
  );
  Object? sticky;
  try {
    await legacy.learning.close();
  } catch (e) {
    sticky = e;
  }
  f.check(
    identical(sticky, worker.originalError),
    'legacy close stays failed, never silently replaced',
  );
  await n.rejected(legacy.learning.prepareNarrationClose());
  await legacy.materials.close();
  stdout.writeln(
    'PASS forged/wrong-owner/stale/duplicate-close permits refused; new queue work fences token; old closed sticky object is not rescued',
  );
}
