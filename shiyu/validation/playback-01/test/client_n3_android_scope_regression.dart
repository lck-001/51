// Standalone real-Store mechanism tests on the host. Injecting android=true
// exercises the pure guard only; this is not an Android/device acceptance.
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:learning_core/learning_core.dart';
import 'package:material_core/material_core.dart';

import 'package:shiyu_playback_probe/client_n3_android_scope.dart';

void check(bool condition, String message) {
  if (!condition) throw StateError(message);
}

Future<void> rejects(
  Future<void> Function() action, [
  ClientN3AndroidScopeError? code,
]) async {
  try {
    await action();
  } on ClientN3AndroidScopeException catch (error) {
    if (code != null) {
      check(error.code == code, 'expected $code got ${error.code}');
    }
    return;
  }
  throw StateError('expected scope rejection');
}

final class Fixture {
  Fixture(this.support, this.scope, this.root, this.materials, this.learning);
  final Directory support, root;
  final ClientN3AndroidScope scope;
  FileMaterialStore materials;
  FileLearningStore learning;
  static Future<Fixture> open() async {
    final support = await Directory.systemTemp.createTemp(
      'shiyu-n3-android-bootstrap-',
    );
    final scope = ClientN3AndroidScope.guard(
      enabled: true,
      debug: true,
      android: true,
      scope: 'n3-${'a' * 32}',
    )!;
    final root = scope.profileDirectory(support);
    await root.create();
    final materials = await FileMaterialStore.open(
      root: Directory('${root.path}/materials'),
      trustedOwnerId: 'synthetic-android-validation-owner',
    );
    final learning = await FileLearningStore.open(
      root: Directory('${root.path}/learning'),
      materials: materials,
    );
    return Fixture(support, scope, root, materials, learning);
  }

  Future<ClientN3AndroidBootstrapReceipt> prepare({
    bool fresh = true,
    bool unavailable = true,
    ClientN3AndroidScope? overrideScope,
  }) => prepareN3AndroidBootstrap(
    scope: overrideScope ?? scope,
    applicationSupportDirectory: support,
    profileDirectory: root,
    materials: materials,
    learning: learning,
    freshProfile: fresh,
    defaultUnavailable: unavailable,
  );
  Future<String> snapshot() async {
    final hashes = <String, String>{};
    await for (final file in root.list(recursive: true, followLinks: false)) {
      if (file is File) {
        hashes[file.path.substring(root.path.length)] = sha256
            .convert(await file.readAsBytes())
            .toString();
      }
    }
    final keys = hashes.keys.toList()..sort();
    return jsonEncode({for (final key in keys) key: hashes[key]});
  }

  Future<void> reopen() async {
    await close();
    materials = await FileMaterialStore.open(
      root: Directory('${root.path}/materials'),
      trustedOwnerId: 'synthetic-android-validation-owner',
    );
    learning = await FileLearningStore.open(
      root: Directory('${root.path}/learning'),
      materials: materials,
    );
  }

  Future<void> close() async {
    await learning.close();
    await materials.close();
  }
}

Future<void> main() async {
  var passed = 0, failed = 0;
  Future<void> run(String name, Future<void> Function() body) async {
    try {
      await body();
      passed++;
      stdout.writeln('PASS $name');
    } catch (error, stack) {
      failed++;
      stderr.writeln('FAIL $name: $error\n$stack');
    }
  }

  await run(
    'guard is pure and disabled preserves normal or Windows execution',
    () async {
      check(
        ClientN3AndroidScope.guard(
              enabled: false,
              debug: false,
              android: false,
              scope: '../not-used',
            ) ==
            null,
        'disabled normal path unchanged',
      );
      await rejects(() async {
        ClientN3AndroidScope.guard(
          enabled: true,
          debug: false,
          android: true,
          scope: 'n3-${'a' * 32}',
        );
      }, ClientN3AndroidScopeError.unapprovedPlatform);
      await rejects(() async {
        ClientN3AndroidScope.guard(
          enabled: true,
          debug: true,
          android: false,
          scope: 'n3-${'a' * 32}',
        );
      }, ClientN3AndroidScopeError.unapprovedPlatform);
      for (final scope in [
        '',
        'n3-${'A' * 32}',
        'n3-${'a' * 31}',
        '../n3-${'a' * 32}',
        'n3-${'a' * 32}/child',
      ]) {
        await rejects(() async {
          ClientN3AndroidScope.guard(
            enabled: true,
            debug: true,
            android: true,
            scope: scope,
          );
        }, ClientN3AndroidScopeError.invalidScope);
      }
    },
  );
  await run('new synthetic Chinese and supplied English create candidate only; sequential replay writes nothing', () async {
    final f = await Fixture.open();
    try {
      final receipt = await f.prepare();
      check(!receipt.reused, 'fresh receipt');
      final before = await f.snapshot(), replay = await f.prepare(fresh: false);
      check(
        replay.reused &&
            replay.candidateId == receipt.candidateId &&
            await f.snapshot() == before,
        'replay preserves bytes and identity',
      );
      check(
        (await f.materials.listDrafts()).length == 1 &&
            (await f.materials.listVersions(receipt.materialId)).length == 1,
        'one original version',
      );
      final c = await f.learning.readCandidate(receipt.candidateId);
      check(
        c.state == LearningCandidateState.pendingReview &&
            c.sentences.single.english == n3AndroidProvidedEnglish &&
            c.submission.transport == CandidateTransport.controlledTest,
        'honest candidate',
      );
      check(
        (await f.learning.listVersions()).isEmpty &&
            (await f.learning.readCandidateNarration(c.candidateId))
                    .operation ==
                null,
        'no auto-translation/worker/ready',
      );
    } finally {
      await f.close();
    }
  });
  await run(
    'concurrent identical owner admission shares one Future and seeds once',
    () async {
      final f = await Fixture.open();
      try {
        final first = f.prepare(), second = f.prepare(fresh: false);
        check(identical(first, second), 'same admission Future');
        final both = await Future.wait([first, second]);
        check(
          both[0].candidateId == both[1].candidateId &&
              (await f.learning.listCandidates()).length == 1,
          'one candidate',
        );
      } finally {
        await f.close();
      }
    },
  );
  await run(
    'reopen same scope verifies raw original IDs without reseeding',
    () async {
      final f = await Fixture.open();
      try {
        final receipt = await f.prepare();
        await f.reopen();
        final before = await f.snapshot(),
            replay = await f.prepare(fresh: false);
        check(
          replay.reused &&
              replay.sourceVersionId == receipt.sourceVersionId &&
              replay.learningScopeId == receipt.learningScopeId &&
              await f.snapshot() == before,
          'durable idempotence',
        );
      } finally {
        await f.close();
      }
    },
  );
  await run('saved user edits and explicit partial remain intact on bootstrap verification', () async {
    final f = await Fixture.open();
    try {
      final receipt = await f.prepare();
      final c = await f.learning.reviseCandidate(
        candidateId: receipt.candidateId,
        expectedRevision: 1,
        sentences: const [
          LearningSentenceInput(
            english: 'My explicitly edited English.',
            translation: '我的明确校对。',
          ),
        ],
      );
      final version = await f.learning.confirmCandidate(
        candidateId: c.candidateId,
        expectedRevision: c.revision,
      );
      check(version.state == LearningState.partial, 'explicit partial only');
      await f.reopen();
      final before = await f.snapshot();
      await f.prepare(fresh: false);
      check(await f.snapshot() == before, 'no restore over user changes');
      check(
        (await f.learning.listVersions()).single.binding.learningVersionId ==
            version.binding.learningVersionId,
        'no duplicate edition',
      );
    } finally {
      await f.close();
    }
  });
  await run(
    'wrong scope or provider rejects before any source or journal mutation',
    () async {
      final f = await Fixture.open();
      try {
        final before = await f.snapshot(),
            other = ClientN3AndroidScope.guard(
              enabled: true,
              debug: true,
              android: true,
              scope: 'n3-${'b' * 32}',
            )!;
        await rejects(() async {
          await f.prepare(overrideScope: other);
        }, ClientN3AndroidScopeError.profileMismatch);
        await rejects(() async {
          await f.prepare(unavailable: false);
        }, ClientN3AndroidScopeError.providerNotUnavailable);
        check(
          await f.snapshot() == before &&
              (await f.materials.listDrafts()).isEmpty,
          'no side effects',
        );
      } finally {
        await f.close();
      }
    },
  );
  await run('already-opened empty historical profile cannot pretend first fresh startup', () async {
    final f = await Fixture.open();
    try {
      await f.reopen();
      final before = await f.snapshot();
      await rejects(() async {
        await f.prepare();
      }, ClientN3AndroidScopeError.existingProfile);
      check(await f.snapshot() == before, 'no reseed inferred from emptiness');
    } finally {
      await f.close();
    }
  });
  await run(
    'pending or incomplete admission is retained and never resumed by guessing',
    () async {
      final f = await Fixture.open();
      try {
        await File('${f.root.path}/$n3AndroidBootstrapAdmission')
            .writeAsString('injected incomplete admission', flush: true);
        final before = await f.snapshot();
        await rejects(() async {
          await f.prepare();
        }, ClientN3AndroidScopeError.incomplete);
        check(await f.snapshot() == before, 'pending bytes preserved');
      } finally {
        await f.close();
      }
    },
  );
  await run(
    'bad final checksum is rejected without repair or additional seed',
    () async {
      final f = await Fixture.open();
      try {
        await f.prepare();
        await File('${f.root.path}/$n3AndroidBootstrapRecord')
            .writeAsString('injected corrupt receipt', flush: true);
        final before = await f.snapshot();
        await rejects(() async {
          await f.prepare(fresh: false);
        }, ClientN3AndroidScopeError.corrupt);
        check(
          await f.snapshot() == before &&
              (await f.learning.listCandidates()).length == 1,
          'bad evidence retained',
        );
      } finally {
        await f.close();
      }
    },
  );
  await run('valid-checksum foreign scope receipt cannot relabel existing original records', () async {
    final f = await Fixture.open();
    try {
      await f.prepare();
      final file = File('${f.root.path}/$n3AndroidBootstrapRecord');
      final envelope =
              jsonDecode(await file.readAsString()) as Map<String, dynamic>,
          payload = envelope['payload'] as Map<String, dynamic>;
      payload['scope'] = 'n3-${'b' * 32}';
      envelope['sha256'] = sha256
          .convert(utf8.encode(jsonEncode(payload)))
          .toString();
      await file.writeAsString(jsonEncode(envelope), flush: true);
      final before = await f.snapshot();
      await rejects(() async {
        await f.prepare(fresh: false);
      }, ClientN3AndroidScopeError.corrupt);
      check(await f.snapshot() == before, 'scope mismatch never repaired');
    } finally {
      await f.close();
    }
  });
  await run(
    'next-file uncertainty rejects without seeding or clearing evidence',
    () async {
      final f = await Fixture.open();
      try {
        await File('${f.root.path}/$n3AndroidBootstrapRecord.next')
            .writeAsString('synthetic interrupted write', flush: true);
        final before = await f.snapshot();
        await rejects(() async {
          await f.prepare();
        }, ClientN3AndroidScopeError.incomplete);
        check(
          await f.snapshot() == before &&
              (await f.materials.listDrafts()).isEmpty,
          'next preserved with zero original writes',
        );
      } finally {
        await f.close();
      }
    },
  );
  await run('recovered Learning hold propagates before bootstrap and preserves damaged original', () async {
    final f = await Fixture.open();
    try {
      await f.prepare();
      await f.close();
      final partition = await Directory('${f.root.path}/learning')
          .list()
          .single;
      final primary = File('${partition.path}/learning.json');
      await primary.writeAsString('synthetic damaged primary', flush: true);
      f.materials = await FileMaterialStore.open(
        root: Directory('${f.root.path}/materials'),
        trustedOwnerId: 'synthetic-android-validation-owner',
      );
      f.learning = await FileLearningStore.open(
        root: Directory('${f.root.path}/learning'),
        materials: f.materials,
      );
      final before = await f.snapshot();
      var held = false;
      try {
        await f.prepare(fresh: false);
      } on LearningStoreException catch (error) {
        held = error.code == LearningErrorCode.recoveryHold;
      }
      check(
        held &&
            await f.snapshot() == before &&
            await primary.readAsString() == 'synthetic damaged primary',
        'original hold is neither repaired nor reseeded',
      );
    } finally {
      await f.close();
    }
  });
  await run('real candidate commit failure retains source and admission but never retries partial seed', () async {
    final f = await Fixture.open();
    try {
      final partition = await Directory('${f.root.path}/learning')
          .list()
          .single;
      await Directory('${partition.path}/learning.next').create();
      var failed = false;
      try {
        await f.prepare();
      } on LearningStoreException catch (error) {
        failed = error.code == LearningErrorCode.writeFailed;
      }
      check(
        failed &&
            await File('${f.root.path}/$n3AndroidBootstrapAdmission')
                .exists() &&
            !await File('${f.root.path}/$n3AndroidBootstrapRecord').exists(),
        'true mid-bootstrap failure keeps intent, no false complete',
      );
      final before = await f.snapshot();
      var held = false;
      try {
        await f.prepare();
      } on LearningStoreException catch (error) {
        held = error.code == LearningErrorCode.recoveryHold;
      }
      final primary = jsonDecode(
        await File('${partition.path}/learning.json').readAsString(),
      ) as Map<String, dynamic>;
      check(
        held &&
            await f.snapshot() == before &&
            (await f.materials.listDrafts()).length == 1 &&
            (primary['payload']['candidates'] as Map).isEmpty,
        'no second original or guessed candidate',
      );
    } finally {
      await f.close();
    }
  });
  stdout.writeln('RESULT passed=$passed failed=$failed');
  if (failed != 0) exitCode = 1;
}
