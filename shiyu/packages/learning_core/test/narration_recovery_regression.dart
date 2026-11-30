import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:material_core/material_core.dart';

import '../lib/learning_core.dart';
import 'narration_operation_regression.dart' as operation_fixture;

const owner = 'synthetic-narration-recovery-owner';
const maps = <String>{
  'narrationOperations',
  'narrationRequests',
  'narrationConsents',
  'narrationSnapshotIntents',
  'narrationTextOnlyConfirmations',
};
void check(bool ok, String message) {
  if (!ok) throw StateError(message);
}

bool same(List<int> a, List<int> b) => base64.encode(a) == base64.encode(b);
Map<String, dynamic> legacy() => {
  'ownerId': owner,
  'sequence': 0,
  'versions': <String, dynamic>{},
  'checkpoints': <String, dynamic>{},
  'candidates': <String, dynamic>{},
  'candidateDeliveries': <String, dynamic>{},
};
Map<String, dynamic> schema4({String? scope, String? asOwner}) => {
  ...legacy(),
  'ownerId': asOwner ?? owner,
  'scopeId': scope ?? '1' * 32,
  for (final key in maps) key: <String, dynamic>{},
};
List<int> envelope(
  int schema,
  Map<String, dynamic> payload, {
  bool pretty = false,
}) => utf8.encode(
  '${(pretty ? const JsonEncoder.withIndent('  ') : const JsonEncoder()).convert({'schema': schema, 'payload': payload, 'sha256': sha256.convert(utf8.encode(jsonEncode(payload))).toString()})}\n',
);

class Lab {
  Lab(this.root, this.materials, this.source)
    : learningRoot = Directory('${root.path}/learning'),
      partition = Directory(
        '${root.path}/learning/${sha256.convert(utf8.encode('learning-owner:$owner'))}',
      );
  final Directory root, learningRoot, partition;
  final FileMaterialStore materials;
  final MaterialVersion source;
  static Future<Lab> create() async {
    // Only new synthetic roots; intentionally preserve fixtures for diagnosis.
    // No deletion and no access to an actual application profile.
    final root = await Directory.systemTemp.createTemp(
      'shiyu-narration-recovery-',
    );
    final materials = await FileMaterialStore.open(
      root: Directory('${root.path}/materials'),
      trustedOwnerId: owner,
    );
    final draft = await materials.createDraft(
      title: 'Synthetic recovery source',
      text: '这是独立恢复回归的原创合成材料。',
    );
    final source = await materials.confirmVersion(
      materialId: draft.materialId,
      expectedRevision: draft.revision,
    );
    final lab = Lab(root, materials, source);
    await lab.partition.create(recursive: true);
    return lab;
  }

  File file(String name) => File('${partition.path}/$name');
  Future<void> seed(List<int> primary, List<int> backup, String marker) async {
    await file('learning.json').writeAsBytes(primary, flush: true);
    await file('learning.bak').writeAsBytes(backup, flush: true);
    await file('store.marker').writeAsString(marker, flush: true);
  }

  Future<FileLearningStore> open() =>
      FileLearningStore.open(root: learningRoot, materials: materials);
  Future<Map<String, List<int>>> originalBytes() async => {
    for (final name in [
      'learning.json',
      'learning.bak',
      'store.marker',
      'learning.schema1.snapshot',
      'learning.schema2.snapshot',
      'learning.schema3.snapshot',
      'learning.schema4.snapshot',
      'learning.schema4.backup.snapshot',
    ])
      if (await file(name).exists()) name: await file(name).readAsBytes(),
  };
  Future<void> unchanged(Map<String, List<int>> before) async {
    for (final e in before.entries)
      check(
        same(await file(e.key).readAsBytes(), e.value),
        'original ${e.key} was overwritten or normalized',
      );
  }

  Future<void> heldOrCorruptWithoutNewScope() async {
    final before = await originalBytes();
    FileLearningStore? learning;
    try {
      try {
        learning = await open();
      } on LearningStoreException catch (error) {
        check(
          {
            LearningErrorCode.corruptStore,
            LearningErrorCode.recoveryHold,
          }.contains(error.code),
          'unexpected recovery error ${error.code.name}',
        );
      }
      if (learning != null) {
        check(
          learning.recoveryReport.issues.any(
            (v) => v.startsWith('recovery_hold:'),
          ),
          'unsafe authority returned without a persistent recovery hold',
        );
        var scopeDenied = false;
        try {
          learning.narrationScopeId;
        } on LearningStoreException catch (error) {
          scopeDenied = error.code == LearningErrorCode.recoveryHold;
        }
        check(
          scopeDenied,
          'held fallback must not expose or manufacture a trusted narration scope',
        );
        // Read-only fallback can be inspected and safely closed; a valid public
        // write request must be denied rather than overwriting high-version data.
        await learning.listVersions();
        var candidateReadDenied = false;
        try {
          await learning.listCandidates();
        } on LearningStoreException catch (error) {
          candidateReadDenied = error.code == LearningErrorCode.recoveryHold;
        }
        check(
          candidateReadDenied,
          'candidate reads retain the existing typed hold policy',
        );
        var writeDenied = false;
        try {
          await learning.createVersion(
            materialVersionId: source.versionId,
            sentences: const [
              LearningSentenceInput(
                english: 'A synthetic recovery sample.',
                translation: '合成恢复样本。',
              ),
            ],
            textProvenance: const ContentProvenance(
              origin: ContentOrigin.synthetic,
              reference: 'fixture:narration-recovery',
            ),
          );
        } on LearningStoreException catch (error) {
          writeDenied = error.code == LearningErrorCode.recoveryHold;
        }
        check(writeDenied, 'held authority allowed a real learning write');
      }
    } finally {
      if (learning != null) await learning.close();
      await unchanged(before);
    }
  }
}

Future<void> main() async {
  var passed = 0, failed = 0;
  Future<void> run(String name, Future<void> Function() body) async {
    try {
      await body();
      passed++;
      stdout.writeln('PASS $name');
    } catch (error) {
      failed++;
      stderr.writeln(
        'FAIL $name: ${error is StateError ? error.message : error}',
      );
    }
  }

  await run(
    'clean schema3 migration preserves archives and stable scope',
    () async {
      final lab = await Lab.create();
      FileLearningStore? learning;
      try {
        final p3 = envelope(3, legacy(), pretty: true),
            b3 = envelope(3, legacy());
        await lab.seed(p3, b3, 'learning_core:3');
        final old1 = envelope(1, {
          'ownerId': owner,
          'sequence': 0,
          'versions': {},
          'checkpoints': {},
        }, pretty: true);
        final old2 = envelope(2, legacy(), pretty: true);
        await lab
            .file('learning.schema1.snapshot')
            .writeAsBytes(old1, flush: true);
        await lab
            .file('learning.schema2.snapshot')
            .writeAsBytes(old2, flush: true);
        learning = await lab.open();
        final scope = learning.narrationScopeId;
        check(RegExp(r'^[0-9a-f]{32}$').hasMatch(scope), 'scope not persisted');
        check(
          !learning.recoveryReport.issues.any(
            (v) => v.startsWith('recovery_hold:'),
          ),
          'clean migration held',
        );
        check(
          (await learning.listVersions()).isEmpty &&
              (await learning.listCandidates()).isEmpty,
          'migration invented content',
        );
        check(
          same(await lab.file('learning.schema3.snapshot').readAsBytes(), p3),
          'primary schema3 archive changed bytes',
        );
        check(
          same(
            await lab.file('learning.schema3.backup.snapshot').readAsBytes(),
            b3,
          ),
          'backup schema3 archive changed bytes',
        );
        check(
          same(
                await lab.file('learning.schema1.snapshot').readAsBytes(),
                old1,
              ) &&
              same(
                await lab.file('learning.schema2.snapshot').readAsBytes(),
                old2,
              ),
          'older archives changed',
        );
        for (final name in ['learning.json', 'learning.bak']) {
          final raw = jsonDecode(await lab.file(name).readAsString()) as Map;
          check(
            raw['schema'] == 5 && raw['payload']['scopeId'] == scope,
            'two schema5 authorities must share the migrated scope',
          );
        }
        check(
          await lab.file('store.marker').readAsString() == 'learning_core:5',
          'marker5 missing',
        );
        await learning.close();
        learning = null;
        final before = await lab.originalBytes();
        learning = await lab.open();
        check(learning.narrationScopeId == scope, 'reopen reminted scope');
        await learning.close();
        learning = null;
        await lab.unchanged(before);
      } finally {
        if (learning != null) await learning.close();
        await lab.materials.close();
      }
    },
  );
  await run(
    'mixed schema3 primary schema4 backup marker3 is held byte-for-byte',
    () async {
      final lab = await Lab.create();
      try {
        await lab.seed(
          envelope(3, legacy(), pretty: true),
          envelope(4, schema4()),
          'learning_core:3',
        );
        await lab
            .file('learning.schema3.snapshot')
            .writeAsBytes(envelope(3, legacy(), pretty: true), flush: true);
        await lab.heldOrCorruptWithoutNewScope();
      } finally {
        await lab.materials.close();
      }
    },
  );
  await run('declared invalid4 primary with valid3 backup cannot downgrade or mint scope', () async {
    final lab = await Lab.create();
    try {
      final invalid = schema4()..remove('scopeId');
      await lab.seed(
        envelope(4, invalid, pretty: true),
        envelope(3, legacy()),
        'learning_core:3',
      );
      await lab.heldOrCorruptWithoutNewScope();
      check(
        !await lab.file('learning.schema3.snapshot').exists(),
        'old backup was incorrectly treated as a fresh safe migration',
      );
    } finally {
      await lab.materials.close();
    }
  });
  await run(
    'marker4 scope owner or missing-root conflicts never repair original files',
    () async {
      for (final variant in ['scope', 'owner', 'missing-root']) {
        final lab = await Lab.create();
        try {
          final primary = schema4(), backup = schema4();
          if (variant == 'scope') backup['scopeId'] = '2' * 32;
          if (variant == 'owner')
            primary['ownerId'] = 'synthetic-untrusted-other-owner';
          if (variant == 'missing-root')
            primary.remove('narrationSnapshotIntents');
          await lab.seed(
            envelope(4, primary, pretty: true),
            envelope(4, backup),
            'learning_core:4',
          );
          await lab.heldOrCorruptWithoutNewScope();
        } finally {
          await lab.materials.close();
        }
      }
    },
  );
  await run(
    'peer: newer same-scope backup cannot silently lose authority',
    () async {
      final lab = await Lab.create();
      try {
        final primary = schema4(), backup = schema4();
        backup['sequence'] = 1;
        await lab.seed(
          envelope(4, primary),
          envelope(4, backup),
          'learning_core:4',
        );
        await lab.heldOrCorruptWithoutNewScope();
      } finally {
        await lab.materials.close();
      }
    },
  );
  await run(
    'peer: incomplete narration operation cannot be accepted as clean schema4',
    () async {
      final lab = await Lab.create();
      try {
        final primary = schema4(), backup = schema4();
        backup['narrationOperations'] = {
          '3' * 32: {'id': '3' * 32},
        };
        primary['narrationOperations'] = {
          '3' * 32: {'id': '3' * 32},
        };
        await lab.seed(
          envelope(4, primary),
          envelope(4, backup),
          'learning_core:4',
        );
        await lab.heldOrCorruptWithoutNewScope();
      } finally {
        await lab.materials.close();
      }
    },
  );
  await run(
    'peer: legacy3 newer backup cannot be migrated over by old primary',
    () async {
      final lab = await Lab.create();
      try {
        final primary = legacy(), backup = legacy();
        backup['sequence'] = 1;
        await lab.seed(
          envelope(3, primary),
          envelope(3, backup),
          'learning_core:3',
        );
        await lab.heldOrCorruptWithoutNewScope();
      } finally {
        await lab.materials.close();
      }
    },
  );
  for (final schema in [1, 2]) {
    Map<String, dynamic> validOld(Lab lab) => {
      'ownerId': owner,
      'sequence': 0,
      'versions': {
        '4' * 32: {
          'id': '4' * 32,
          'materialId': lab.source.materialId,
          'materialVersionId': lab.source.versionId,
          'materialTitle': lab.source.title,
          'unitId': '5' * 32,
          'textProvenance': {
            'origin': 'synthetic',
            'reference': 'fixture:old-schema-recovery',
          },
          'sentences': [
            {
              'id': '6' * 32,
              'english': 'An original recovery sample.',
              'translation': '原创恢复样本。',
            },
          ],
          'media': null,
          'createdAt': '2026-11-30T00:00:00.000Z',
        },
      },
      'checkpoints': <String, dynamic>{},
      if (schema == 2) 'candidates': <String, dynamic>{},
      if (schema == 2) 'candidateDeliveries': <String, dynamic>{},
    };
    await run(
      'schema$schema baseline fixture migrates without a hold',
      () async {
        final lab = await Lab.create();
        FileLearningStore? learning;
        try {
          final valid = validOld(lab);
          await lab.seed(
            envelope(schema, valid),
            envelope(schema, valid),
            'learning_core:$schema',
          );
          learning = await lab.open();
          check(
            !learning.recoveryReport.issues.any(
              (s) => s.startsWith('recovery_hold:'),
            ),
            'valid old fixture incorrectly held',
          );
          check(
            (await learning.listVersions()).single.binding.learningVersionId ==
                '4' * 32,
            'old version lost in clean migration',
          );
          check(
            RegExp(r'^[0-9a-f]{32}$').hasMatch(learning.narrationScopeId),
            'clean migration missing scope',
          );
        } finally {
          if (learning != null) await learning.close();
          await lab.materials.close();
        }
      },
    );
    for (final variant in ['newer-backup', 'same-sequence-divergent']) {
      await run(
        'schema$schema $variant preserves peers under a hold',
        () async {
          final lab = await Lab.create();
          try {
            final primary = validOld(lab), backup = validOld(lab);
            if (variant == 'newer-backup') {
              backup['sequence'] = 1;
            } else {
              (backup['versions']['4' * 32]['sentences'] as List)
                      .single['translation'] =
                  '同序列但不同的历史内容。';
            }
            await lab.seed(
              envelope(schema, primary, pretty: true),
              envelope(schema, backup),
              'learning_core:$schema',
            );
            await lab.heldOrCorruptWithoutNewScope();
          } finally {
            await lab.materials.close();
          }
        },
      );
    }
  }
  await run(
    'registered phase without snapshot ref is held on actual reopen',
    () async {
      final lab = await Lab.create();
      FileLearningStore? learning;
      try {
        learning = await FileLearningStore.open(
          root: lab.learningRoot,
          materials: lab.materials,
          narrationResourceGate: operation_fixture.SyntheticAvailableGate(
            lab.source,
          ),
        );
        final candidate = await learning.receiveCandidate(
          sender: const CandidateSender(
            integrationId: 'synthetic-only',
            transport: CandidateTransport.controlledTest,
          ),
          input: LearningCandidateInput(
            materialId: lab.source.materialId,
            materialVersionId: lab.source.versionId,
            sourceTextSha256: sha256
                .convert(utf8.encode(lab.source.text))
                .toString(),
            deliveryId: 'synthetic-phase-proof',
            sentences: const [operation_fixture.initialSentence],
            declaration: const SourceDeclaration(
              preparation: 'Synthetic metadata only.',
            ),
          ),
        );
        final accepted = await learning.prepare(
          NarrationPrepareRequest(
            candidateId: candidate.candidateId,
            expectedRevision: 1,
            requestId: 'synthetic-phase-proof',
            voiceConfig: operation_fixture.voice(),
            processingChoice: NarrationProcessingChoice(
              usePurpose: NarrationUsePurpose.originalSyntheticPrivateTest,
              rightsEvidence: 'Synthetic metadata only.',
              disclosureId: 'synthetic-phase-v1',
            ),
          ),
        );
        // Allow the admitted metadata registration to settle. No TTS runs.
        for (var i = 0; i < 100; i++) {
          if ((await learning.read(accepted.operationId)).snapshotReady) break;
          await Future<void>.delayed(const Duration(milliseconds: 2));
        }
        // Close drains registration, then fences the historical operation.
        await learning.close();
        learning = null;
        final raw = jsonDecode(
          await lab.file('learning.json').readAsString(),
        ) as Map<String, dynamic>;
        final payload = raw['payload'] as Map<String, dynamic>;
        final currentSchema = raw['schema'] as int;
        final op =
            (payload['narrationOperations'] as Map)[accepted.operationId]
                as Map;
        final intent =
            (payload['narrationSnapshotIntents'] as Map)[accepted.operationId]
                as Map;
        check(
          op['snapshotReady'] == true && intent['phase'] == 'registered',
          'valid registered baseline required',
        );
        // First prove the untouched full journal can reopen cleanly.
        learning = await lab.open();
        check(
          !learning.recoveryReport.issues.any(
            (s) => s.startsWith('recovery_hold:'),
          ),
          'valid journal held',
        );
        await learning.close();
        learning = null;
        op['snapshotReady'] = false;
        op.remove('snapshotRef');
        intent.remove('artifactRef');
        await lab.seed(
          envelope(currentSchema, payload),
          envelope(currentSchema, payload),
          'learning_core:$currentSchema',
        );
        await lab.heldOrCorruptWithoutNewScope();
      } finally {
        if (learning != null) await learning.close();
        await lab.materials.close();
      }
    },
  );
  await run(
    'orphan text-only acknowledgement is held without minting authority',
    () async {
      final lab = await Lab.create();
      try {
        final payload = schema4();
        payload['narrationTextOnlyConfirmations'] = {
          'a' * 64: {'purpose': 'textOnly'},
        };
        await lab.seed(
          envelope(4, payload),
          envelope(4, payload),
          'learning_core:4',
        );
        await lab.heldOrCorruptWithoutNewScope();
      } finally {
        await lab.materials.close();
      }
    },
  );
  stdout.writeln(
    'RESULT passed=$passed failed=$failed total=${passed + failed}',
  );
  if (failed > 0) exitCode = 1;
}
