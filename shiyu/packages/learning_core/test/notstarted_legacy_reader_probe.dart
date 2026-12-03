// Run only against a generated synthetic temp Store and pristine old package.
import 'dart:convert';
import 'dart:io';

import 'package:learning_core/learning_core.dart';
import 'package:material_core/material_core.dart';

Future<void> main(List<String> args) async {
  final v = jsonDecode(await File(args.single).readAsString()) as Map;
  if (v['syntheticOnly'] != true) throw StateError('synthetic fixture only');
  final materials = await FileMaterialStore.open(
    root: Directory(v['materialsRoot'] as String),
    trustedOwnerId: v['ownerId'] as String,
  );
  FileLearningStore? learning;
  var rejected = false;
  try {
    learning = await FileLearningStore.open(
      root: Directory(v['learningRoot'] as String),
      materials: materials,
    );
    try {
      await learning.read(v['operationId'] as String);
    } on LearningStoreException catch (e) {
      rejected =
          e.code == LearningErrorCode.recoveryHold ||
          e.code == LearningErrorCode.corruptStore;
    }
  } on LearningStoreException catch (e) {
    rejected =
        e.code == LearningErrorCode.recoveryHold ||
        e.code == LearningErrorCode.corruptStore;
  } finally {
    try {
      await learning?.close();
    } catch (_) {}
    await materials.close();
  }
  if (!rejected)
    throw StateError('old reader must not accept new nested terminal');
  stdout.writeln(
    'PASS pristine old schema5 reader fails closed or recovery-holds on new nested terminal; no writer downgrade',
  );
}
