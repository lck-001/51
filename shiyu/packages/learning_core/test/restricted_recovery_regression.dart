import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:learning_core/learning_core.dart';

import 'narration_operation_regression.dart' as f;
import 'restricted_recovery_fixture.dart' as r;

Future<void> main() async {
  final x = await r.RecoveryFixture.create(withUnrelatedReadyA: true);
  final before = await x.lab.persisted();
  f.check(
    (before['versions'] as Map).length == 1,
    'unrelated ready A is real synthetic external-media Core data, no process evidence fabricated',
  );
  final handle = await x.open();
  f.check(
    await x.hold.exists(),
    'RED: real derived authority_unavailable hold created by this open',
  );
  final read = await handle.read();
  f.check(
    read.revision == 4 && read.fence == 2 && read.logicalHoldRetained,
    'read single fixed target',
  );
  // Both values are rebuilt from original raw request + canonical stored voice,
  // not an assertion that an old NarrationWorkerInput object survived.
  final evidence = x.evidence;
  f.check(
    !identical(evidence.input, x.rebuilt) && evidence.input.fence == 1,
    'typed reconstruction retains original dispatch fence',
  );
  final results = await Future.wait([
    handle
        .reconcile(evidence)
        .then((v) => v.holdRemoved, onError: (Object _) => false),
    handle
        .reconcile(evidence)
        .then((v) => v.holdRemoved, onError: (Object _) => false),
  ]);
  f.check(
    results.where((v) => v).length == 1 &&
        x.owner.creates == 1 &&
        x.owner.removes == 1 &&
        x.owner.pinCloses == 1,
    'same queue concurrent CAS admits exactly one durable mutation and unlink',
  );
  final view = await handle.read();
  f.check(
    view.revision == 5 &&
        view.fence == 2 &&
        view.state == NarrationOperationState.cancelled &&
        !view.logicalHoldRetained &&
        view.durableCommit,
    'GREEN restricted CAS settles target and releases only owned hold',
  );
  final after = await x.lab.persisted();
  final unchangedBefore = jsonDecode(jsonEncode(before)) as Map,
      unchangedAfter = jsonDecode(jsonEncode(after)) as Map;
  unchangedBefore.remove('sequence');
  unchangedAfter.remove('sequence');
  (unchangedBefore['narrationOperations'] as Map).remove(x.target.operationId);
  (unchangedAfter['narrationOperations'] as Map).remove(x.target.operationId);
  f.check(
    jsonEncode(unchangedBefore) == jsonEncode(unchangedAfter),
    'all unrelated A/candidate/version/checkpoint/ACK maps preserved',
  );
  await handle.close();
  final normal = await FileLearningStore.open(
    root: x.lab.learningRoot,
    materials: x.lab.materials,
  );
  f.check(
    (await normal.read(x.target.operationId)).state ==
            NarrationOperationState.cancelled &&
        !normal.recoveryReport.issues.any(
          (s) => s.startsWith('recovery_hold:'),
        ),
    'ordinary reopen succeeds only after durable CAS and known owned-hold removal',
  );
  await normal.close();
  await x.cleanup();
  stdout.writeln(
    'PASS real derived hold RED -> same-queue durable CAS GREEN -> normal reopen; concurrent CAS exactly once; rebuilt request values only',
  );
}
