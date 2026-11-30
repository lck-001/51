import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:material_core/material_core.dart';

import '../lib/learning_core.dart';

void check(bool condition, String message) {
  if (!condition) throw StateError(message);
}

Future<void> main() async {
  // New synthetic data only. Preserve it; never migrate or remove an actual root.
  final root = await Directory.systemTemp.createTemp('shiyu-narration-qa-');
  final materialsRoot = Directory('${root.path}/materials');
  final learningRoot = Directory('${root.path}/learning');
  const owner = 'narration-scope-synthetic-owner';
  final material = await FileMaterialStore.open(
    root: materialsRoot,
    trustedOwnerId: owner,
  );
  final partition = Directory(
    '${learningRoot.path}/${sha256.convert(utf8.encode('learning-owner:$owner'))}',
  );
  await partition.create(recursive: true);
  final payload = <String, dynamic>{
    'ownerId': owner,
    'sequence': 0,
    'versions': <String, dynamic>{},
    'checkpoints': <String, dynamic>{},
    'candidates': <String, dynamic>{},
    'candidateDeliveries': <String, dynamic>{},
  };
  final legacy = jsonEncode({
    'schema': 3,
    'payload': payload,
    'sha256': sha256.convert(utf8.encode(jsonEncode(payload))).toString(),
  });
  await File('${partition.path}/learning.json')
      .writeAsString(legacy, flush: true);
  await File('${partition.path}/learning.bak')
      .writeAsString(legacy, flush: true);
  await File('${partition.path}/store.marker')
      .writeAsString('learning_core:3', flush: true);
  FileLearningStore? learning;
  try {
    learning = await FileLearningStore.open(
      root: learningRoot,
      materials: material,
    );
    // Agreed concrete Store seam. Dynamic keeps the old implementation runnable
    // for a meaningful missing-capability red, rather than a missing DTO import.
    final scope = (learning as dynamic).narrationScopeId as String;
    check(
      RegExp(r'^[0-9a-f]{32}$').hasMatch(scope),
      'persisted scope identity required',
    );
    check(
      (await learning.listVersions()).isEmpty,
      'migration must not manufacture a learning edition',
    );
    check(
      (await learning.listCandidates()).isEmpty,
      'migration must not manufacture a candidate',
    );
    await learning.close();
    learning = await FileLearningStore.open(
      root: learningRoot,
      materials: material,
    );
    check(
      (learning as dynamic).narrationScopeId == scope,
      'scope identity must survive reopening',
    );
    check(
      !learning.recoveryReport.issues.any(
        (v) => v.startsWith('recovery_hold:'),
      ),
      'clean migration must not be held',
    );
    for (final name in ['learning.json', 'learning.bak']) {
      final current = jsonDecode(
        await File('${partition.path}/$name').readAsString(),
      ) as Map;
      check(
        current['schema'] == 5 && current['payload']['scopeId'] == scope,
        'schema5 peers must preserve the single migrated scope',
      );
    }
    check(
      await File('${partition.path}/store.marker').readAsString() ==
          'learning_core:5',
      'schema5 marker required',
    );
    check(
      await File('${partition.path}/learning.schema3.snapshot')
              .readAsString() ==
          legacy,
      'original schema3 bytes must remain exact',
    );
    stdout.writeln(
      'PASS schema3-to4-to5 keeps stable scope and original bytes without inventing learning content',
    );
  } catch (error) {
    exitCode = 1;
    stderr.writeln('FAIL narration scope migration: ${error.runtimeType}');
  } finally {
    if (learning != null) await learning.close();
    await material.close();
  }
}
