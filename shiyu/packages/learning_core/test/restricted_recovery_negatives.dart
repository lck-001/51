import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:learning_core/learning_core.dart';
import 'package:material_core/material_core.dart';

import 'narration_operation_regression.dart' as f;
import 'restricted_recovery_fixture.dart' as r;

int checks = 0;
Future<void> denied(Future<Object?> future) async {
  var caught = false;
  try {
    await future;
  } catch (_) {
    caught = true;
  }
  f.check(caught, 'must refuse');
  checks++;
}

Future<void> openDenied(
  r.RecoveryFixture x, {
  NarrationRecoveryTarget? target,
  MaterialStore? materials,
}) async {
  NarrationRestrictedRecoveryOpenFailure? failed;
  try {
    await x.open(target: target, materials: materials);
  } on NarrationRestrictedRecoveryOpenFailure catch (e) {
    failed = e;
  }
  f.check(failed != null, 'restricted open must refuse');
  checks++;
  await failed!.retainedRecovery.close();
}

NarrationRecoveryTarget target(
  r.RecoveryFixture x, {
  String? op,
  String? run,
  String? binding,
  int? rev,
  int? fence,
}) => NarrationRecoveryTarget(
  scope: x.target.scope,
  operationId: op ?? x.target.operationId,
  runId: run ?? x.target.runId,
  expectedRevision: rev ?? 4,
  expectedCurrentFence: fence ?? 2,
  requestSha256: x.target.requestSha256,
  ownerBindingSha256: binding ?? x.target.ownerBindingSha256,
);
Future<void> existingHolds() async {
  for (final body in [
    jsonEncode({'schema': 1, 'reason': 'authority_unavailable'}),
    jsonEncode({'schema': 1, 'reason': 'migration_uncertain'}),
    'untyped unknown bytes',
  ]) {
    final x = await r.RecoveryFixture.create();
    await x.hold.writeAsString(body, flush: true);
    final before = await x.hold.readAsBytes(),
        data = await x.primary.readAsBytes();
    await openDenied(x);
    f.check(
      jsonEncode(await x.hold.readAsBytes()) == jsonEncode(before) &&
          jsonEncode(await x.primary.readAsBytes()) == jsonEncode(data) &&
          x.owner.creates == 0 &&
          x.owner.removes == 0,
      'preexisting/untyped/other hold never adopted or cleared',
    );
    await x.cleanup();
  }
}

Future<void> openGuards() async {
  for (final mode in [
    'wrong-target',
    'wrong-run',
    'new-rev',
    'new-fence',
    'wrong-owner',
    'wrong-scope',
    'wrong-owner-name',
    'source-missing',
    'no-exclusive-g1',
    'checksum-corrupt',
    'pending-file',
  ]) {
    final x = await r.RecoveryFixture.create();
    NarrationRecoveryTarget? t;
    MaterialStore? materials;
    if (mode == 'wrong-target') t = target(x, op: 'f' * 32);
    if (mode == 'wrong-run') t = target(x, run: 'f' * 32);
    if (mode == 'new-rev') t = target(x, rev: 5);
    if (mode == 'new-fence') t = target(x, fence: 3);
    if (mode == 'wrong-owner') t = target(x, binding: 'b' * 64);
    if (mode == 'wrong-scope' || mode == 'wrong-owner-name')
      t = NarrationRecoveryTarget(
        scope: NarrationScope(
          scopeId: mode == 'wrong-scope' ? 'f' * 32 : x.target.scope.scopeId,
          ownerId: mode == 'wrong-owner-name'
              ? 'wrong-owner'
              : x.target.scope.ownerId,
        ),
        operationId: x.target.operationId,
        runId: x.target.runId,
        expectedRevision: 4,
        expectedCurrentFence: 2,
        requestSha256: x.target.requestSha256,
        ownerBindingSha256: x.target.ownerBindingSha256,
      );
    if (mode == 'source-missing') {
      final hook = HookMaterials(x.lab.materials);
      hook.missingSource = true;
      materials = hook;
    }

    if (mode == 'no-exclusive-g1') await x.owner.release();
    if (mode == 'checksum-corrupt') {
      final v = jsonDecode(await x.primary.readAsString()) as Map;
      v['sha256'] = '0' * 64;
      await x.primary.writeAsString(jsonEncode(v), flush: true);
    }
    if (mode == 'pending-file')
      await File('${x.primary.parent.path}/learning.next')
          .writeAsString('synthetic pending');
    final before = await x.primary.readAsBytes();
    await openDenied(x, target: t, materials: materials);
    f.check(
      !await x.hold.exists() &&
          x.owner.creates == 0 &&
          x.owner.removes == 0 &&
          jsonEncode(await x.primary.readAsBytes()) == jsonEncode(before),
      'open gate fails before new hold/mutation',
    );
    await x.cleanup();
  }
}

Future<void> heldCasGuards() async {
  for (final mode in [
    'other-run',
    'original-fence-forged',
    'historical-owner',
    'new-physical-fence',
    'other-hold-replaced',
    'g1-lost',
  ]) {
    final x = await r.RecoveryFixture.create(), h = await x.open();
    final hold = await x.hold.readAsBytes();
    var e = x.evidence;
    if (mode == 'other-run' || mode == 'original-fence-forged') {
      final request = jsonDecode(utf8.decode(x.raw)) as Map;
      request[mode == 'other-run' ? 'runId' : 'fence'] = mode == 'other-run'
          ? 'f' * 32
          : 2;
      e = r.witness(
        r.rebuild(Uint8List.fromList(utf8.encode(jsonEncode(request))), x.op),
        x.raw,
      );
    }
    if (mode == 'historical-owner')
      e = r.witness(x.rebuilt, x.raw, ownerContext: '9' * 64);
    if (mode == 'new-physical-fence') {
      final envelope = jsonDecode(await x.primary.readAsString()) as Map,
          payload = envelope['payload'] as Map;
      final op =
          (payload['narrationOperations'] as Map)[x.target.operationId] as Map;
      op['fence'] = 3;
      op['revision'] = 5;
      payload['sequence'] = (payload['sequence'] as int) + 1;
      envelope['sha256'] = r.hash(utf8.encode(jsonEncode(payload)));
      await x.primary.writeAsString(jsonEncode(envelope), flush: true);
    }
    if (mode == 'other-hold-replaced')
      await x.hold.writeAsString(
        jsonEncode({'schema': 1, 'reason': 'marker_invalid'}),
        flush: true,
      );
    if (mode == 'g1-lost') x.owner.verifyFails = true;
    await denied(h.reconcile(e));
    f.check(
      await x.hold.exists() && x.owner.removes == 0,
      'mismatch cannot clear owned or replacement hold',
    );
    if (mode != 'other-hold-replaced')
      f.check(
        jsonEncode(await x.hold.readAsBytes()) == jsonEncode(hold),
        'same hold bytes retained',
      );
    await h.close();
    await x.cleanup();
  }
}

final class HookMaterials implements MaterialStore {
  HookMaterials(this.real);
  final MaterialStore real;
  void Function()? hook;
  bool missingSource = false;
  @override
  String get trustedOwnerId {
    final h = hook;
    hook = null;
    if (h != null) h();
    return real.trustedOwnerId;
  }

  @override
  RecoveryReport get recoveryReport => real.recoveryReport;
  @override
  Future<MaterialVersion> readVersion(String id) {
    if (missingSource)
      throw const MaterialStoreException(MaterialErrorCode.notFound);
    return real.readVersion(id);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw StateError('restricted loader must not use other Material APIs');
}

Future<void> uncertainStages() async {
  for (final stage in ['commit', 'unlink']) {
    final x = await r.RecoveryFixture.create();
    final materials = HookMaterials(x.lab.materials);
    final h = await x.open(materials: materials);
    if (stage == 'commit')
      x.verifier.beforeVerify = () async {
        materials.hook = () {
          Directory('${x.primary.parent.path}/learning.next').createSync();
        };
      };
    if (stage == 'unlink') x.owner.deleteFails = true;
    final originalHold = await x.hold.readAsBytes();
    await denied(h.reconcile(x.evidence));
    f.check(
      await x.hold.exists() &&
          jsonEncode(await x.hold.readAsBytes()) == jsonEncode(originalHold),
      'commit/unlink fault preserves exact hold',
    );
    final v = await h.read();
    f.check(
      v.uncertainIO && v.logicalHoldRetained,
      'original uncertain scope retained',
    );
    f.check(
      v.durableCommit == (stage == 'unlink'),
      'known commit distinct from uncertain partial commit',
    );
    await denied(h.close());
    await denied(x.owner.release());
    f.check(
      x.owner.retained.isNotEmpty,
      'original handle remains owner-retained',
    );
    await x.cleanup(); // Explicit known injected-temp-fault teardown, not live recovery.
  }
}

Future<void> abandonedAndNarrow() async {
  final x = await r.RecoveryFixture.create(), h = await x.open();
  for (final name in ['store', 'prepare', 'run', 'submit']) {
    var deniedAccess = false;
    try {
      dynamic d = h;
      if (name == 'store') {
        d.store;
      } else if (name == 'prepare') {
        d.prepare();
      } else if (name == 'run') {
        d.run();
      } else {
        d.submit();
      }
    } catch (_) {
      deniedAccess = true;
    }
    f.check(deniedAccess, 'restricted interface cannot expose $name');
    checks++;
  }
  await denied(
    r.IoAuthority.acquire(x.lab.learningRoot, x.lab.materials.trustedOwnerId),
  );
  await openDenied(
    x,
  ); // Same-owner second open may not adopt first open's hold.
  await h.close();
  await openDenied(x); // Even known old owned hold is now preexisting.
  f.check(
    await x.hold.exists() && x.owner.creates == 1 && x.owner.removes == 0,
    'abandoned hold never auto-adopted',
  );
  await x.cleanup();
}

Future<void> main() async {
  await existingHolds();
  await openGuards();
  await heldCasGuards();
  await uncertainStages();
  await abandonedAndNarrow();
  stdout.writeln(
    'PASS $checks restricted real-IO refusal checks; existing/other hold never cleared; uncertain commit/unlink retains G1 and pins',
  );
}
