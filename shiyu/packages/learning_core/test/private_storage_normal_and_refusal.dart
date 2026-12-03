import 'dart:io';

import 'package:storage_lifecycle/client_private_storage_lifecycle.dart';

import 'narration_operation_regression.dart' as f;

Future<void> main() async {
  final clean = await f.Lab.open();
  var released = 0, materialsClosed = 0;
  final normal = ClientPrivateStorageLifecycle(
    learning: clean.learning,
    retireOwner: clean.learning.retireNarrationAdmission,
    drainOtherWriters: () async {},
    closeMaterialStore: () async {
      await clean.materials.close();
      materialsClosed++;
    },
    releaseRootAuthority: () async {
      released++;
    },
  );
  await normal.drainWriters();
  await normal.closeStoresAndAuthority();
  await normal.closeStoresAndAuthority();
  f.check(
    normal.writersDrained &&
        normal.storesClosed &&
        normal.authorityReleased &&
        released == 1 &&
        materialsClosed == 1,
    'fresh ordinary production lifecycle closes real Stores and counted lease once',
  );
  final held = await f.Lab.open();
  var forbiddenRelease = 0, forbiddenMaterialClose = 0;
  final bad = ClientPrivateStorageLifecycle(
    learning: held.learning,
    retireOwner: held.learning.retireNarrationAdmission,
    drainOtherWriters: () async {
      throw StateError('synthetic non-Core writer failure');
    },
    closeMaterialStore: () async {
      forbiddenMaterialClose++;
      await held.materials.close();
    },
    releaseRootAuthority: () async {
      forbiddenRelease++;
    },
  );
  var refused = false;
  try {
    await bad.drainWriters();
  } catch (_) {
    refused = true;
  }
  f.check(
    refused && !bad.writersSettled,
    'other writer failure never becomes settled',
  );
  refused = false;
  try {
    await bad.drainWritersWithReport();
  } catch (_) {
    refused = true;
  }
  f.check(refused, 'old cached drain mode cannot be replaced by report mode');
  for (final action in [bad.closeStoresAndAuthority, bad.releaseAuthority]) {
    refused = false;
    try {
      await action();
    } catch (_) {
      refused = true;
    }
    f.check(refused, 'release denied before complete close chain');
  }
  f.check(
    forbiddenRelease == 0 && forbiddenMaterialClose == 0,
    'unresolved non-Core failure keeps original authority',
  );
  await held.close();
  stdout.writeln(
    'PASS fresh normal chain + sticky-mode/refusal/non-Core failure gates; real Store IO; fake root lease counts only',
  );
}
