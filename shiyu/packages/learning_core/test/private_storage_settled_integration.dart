import 'dart:io';

import 'package:learning_core/learning_core.dart';
import 'package:storage_lifecycle/client_private_storage_lifecycle.dart';

import 'narration_operation_regression.dart' as f;
import 'notstarted_reconcile_regression.dart' as n;

Future<void> main() async {
  final worker = n.ControlledNotStartedWorker();
  final actualVerifier = n.ControlledVerifier(worker);
  final lab = await f.Lab.open(worker: worker, verifier: actualVerifier);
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
  lab.expectedCloseError = original;
  await lab.learning.reconcileNarrationNotStarted(
    operationId: q.operationId,
    expectedOperationRevision: 4,
    expectedCurrentFence: 2,
    evidence: worker.originalError!.evidence,
  );
  var rootHeld = true, releaseCalls = 0, materialCloses = 0, otherDrains = 0;
  late ClientPrivateStorageLifecycle storage;
  storage = ClientPrivateStorageLifecycle(
    learning: lab.learning,
    retireOwner: lab.learning.retireNarrationAdmission,
    drainOtherWriters: () async {
      otherDrains++;
    },
    closeMaterialStore: () async {
      await lab.materials.close();
      materialCloses++;
    },
    releaseRootAuthority: () async {
      f.check(
        storage.storesClosed,
        'actual stores closed before fake root release',
      );
      releaseCalls++;
      rootHeld = false;
    },
  );
  final report = await storage.drainWritersWithReport();
  f.check(
    report.settledWithHistoricalErrors && !storage.writersDrained && rootHeld,
    'settled report preserves historical failure and original root',
  );
  try {
    final receipt = await storage.closeStoresAndAuthorityWithReport();
    f.check(
      lab.learning.isNarrationCloseReceiptCurrent(receipt) &&
          receipt.report.historicalErrors.any(
            (e) => identical(e.error, original),
          ) &&
          storage.storesClosed &&
          storage.authorityReleased &&
          !rootHeld &&
          releaseCalls == 1 &&
          materialCloses == 1 &&
          otherDrains == 1,
      'Core opaque close receipt permits once-only real stores close and counted root release',
    );
    await storage.closeStoresAndAuthorityWithReport();
    f.check(
      releaseCalls == 1 && materialCloses == 1,
      'idempotent original close future only',
    );
    stdout.writeln(
      'GREEN actual production storage lifecycle + real Core/Material IO + fake counted root lease closed once; historical errors retained',
    );
  } catch (e) {
    f.check(
      rootHeld &&
          releaseCalls == 0 &&
          materialCloses == 0 &&
          !storage.storesClosed,
      'RED old learning.close remains sticky after settledReport and G1 must stay held',
    );
    stdout.writeln(
      'RED PrivateStorage legacy learning.close after settledReport still throws; root retained',
    );
    exitCode = 1;
  }
}
