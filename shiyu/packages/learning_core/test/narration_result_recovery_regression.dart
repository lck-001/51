// Independent N2 recovery checks. All data/workers are synthetic; no Speech,
// Desktop, player, network provider or actual user root is opened.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:material_core/material_core.dart';
import 'package:playback_core/playback_core.dart';

import '../lib/learning_core.dart';

const _baseline = '0755c871e788a50f24c0f6f8d7ef8eaf5afb1b7a';
const _owner = 'n2-independent-recovery-synthetic-owner';
const _english = 'We process only new partitions.';
const _source = '我们只处理新增分区。';
const _crashExit = 89;
void check(bool value, String reason) {
  if (!value) throw StateError(reason);
}

String digest(List<int> value) => sha256.convert(value).toString();
Map<String, dynamic> decode(List<int> value) =>
    jsonDecode(utf8.decode(value)) as Map<String, dynamic>;
Uint8List envelope(int schema, Map<String, dynamic> payload) =>
    Uint8List.fromList(
      utf8.encode(
        jsonEncode({
          'schema': schema,
          'payload': payload,
          'sha256': digest(utf8.encode(jsonEncode(payload))),
        }),
      ),
    );
bool same(Object? a, Object? b) {
  if (a is Map && b is Map) {
    return a.length == b.length &&
        a.keys.every((key) => b.containsKey(key) && same(a[key], b[key]));
  }
  if (a is List && b is List) {
    return a.length == b.length &&
        List.generate(a.length, (i) => same(a[i], b[i])).every((v) => v);
  }
  return a.runtimeType == b.runtimeType && a == b;
}

Directory learningRoot(Directory root) => Directory('${root.path}/learning');
Directory partition(Directory root) => Directory(
  '${learningRoot(root).path}/${digest(utf8.encode('learning-owner:$_owner'))}',
);
File dataFile(Directory root, String name) =>
    File('${partition(root).path}/$name');
Future<Map<String, dynamic>> manifest(Directory root) async =>
    decode(await dataFile(root, 'learning.json').readAsBytes());
Future<Map<String, dynamic>> meta(Directory root) async =>
    decode(await File('${root.path}/fixture-meta.local.json').readAsBytes());

Future<void> closeStores(
  FileLearningStore? store,
  FileMaterialStore material,
) async {
  Object? failure;
  StackTrace? stack;
  try {
    if (store != null) await store.close();
  } catch (e, s) {
    failure = e;
    stack = s;
  }
  try {
    await material.close();
  } catch (e, s) {
    failure ??= e;
    stack ??= s;
  }
  if (failure != null) Error.throwWithStackTrace(failure, stack!);
}

Future<Map<String, Uint8List>> protectedFiles(Directory root) async {
  final result = <String, Uint8List>{};
  await for (final entity in partition(root).list(followLinks: false)) {
    final type = await FileSystemEntity.type(entity.path, followLinks: false);
    check(type != FileSystemEntityType.link, 'fixture reparse/link rejected');
    if (type == FileSystemEntityType.file) {
      result[entity.uri.pathSegments.last] = await File(entity.path)
          .readAsBytes();
    }
  }
  return result;
}

Future<void> unchanged(Directory root, Map<String, Uint8List> before) async {
  for (final entry in before.entries) {
    final file = dataFile(root, entry.key);
    check(
      await file.exists() &&
          digest(await file.readAsBytes()) == digest(entry.value),
      'original file changed during hold: ${entry.key}',
    );
  }
}

Future<void> cloneData(Directory source, Directory destination) async {
  check(!await destination.exists(), 'fresh fixture destination required');
  await destination.create();
  Future<void> copy(Directory a, Directory b) async {
    await for (final entity in a.list(followLinks: false)) {
      final name = entity.uri.pathSegments.where((v) => v.isNotEmpty).last;
      final target = '${b.path}/$name';
      final type = await FileSystemEntity.type(entity.path, followLinks: false);
      check(type != FileSystemEntityType.link, 'no linked fixture inputs');
      if (type == FileSystemEntityType.directory) {
        await Directory(target).create();
        await copy(Directory(entity.path), Directory(target));
      } else {
        check(type == FileSystemEntityType.file, 'regular fixture input');
        await File(target)
            .writeAsBytes(await File(entity.path).readAsBytes(), flush: true);
      }
    }
  }

  await copy(source, destination);
}

Future<String> vm() async {
  final parent = File(Platform.resolvedExecutable).parent;
  final candidate = File(
    '${parent.path}/${Platform.isWindows ? 'dartvm.exe' : 'dartvm'}',
  );
  return await candidate.exists()
      ? candidate.path
      : Platform.resolvedExecutable;
}

Directory? _childEvidenceRoot;
var _childSequence = 0;
Future<ProcessResult> runDart(File script, List<String> args) async {
  final result = await Process.run(
    await vm(),
    [
      '--packages=${(await IsolatePackageConfig.path()).path}',
      script.path,
      ...args,
    ],
    stdoutEncoding: utf8,
    stderrEncoding: utf8,
  );
  final root = _childEvidenceRoot;
  if (root != null) {
    _childSequence++;
    await File(
      '${root.path}/child-${_childSequence.toString().padLeft(3, '0')}-result.local.json',
    ).writeAsString(
      jsonEncode({
        'pid': result.pid,
        'script': script.path,
        'arguments': args,
        'exitCode': result.exitCode,
        'stdout': result.stdout,
        'stderr': result.stderr,
        'awaitedProcessRunReturned': true,
        'speechOrNativeResources': false,
      }),
      flush: true,
    );
  }
  return result;
}

Future<Map<String, String>> currentCoreInputs() async {
  final root = Directory(
    '${File.fromUri(Platform.script).parent.parent.path}/lib',
  );
  final values = <String, String>{};
  await for (final entity in root.list(recursive: true, followLinks: false)) {
    if (entity is File && entity.path.endsWith('.dart')) {
      values[entity.path
          .substring(root.path.length + 1)
          .replaceAll('\\', '/')] = digest(
        await entity.readAsBytes(),
      );
    }
  }
  return values;
}

// The current package map resolves only shared Material/Playback dependencies;
// the frozen old library is imported by its own file URI, never package:learning_core.
abstract final class IsolatePackageConfig {
  static Future<File> path() async {
    final package = File.fromUri(Platform.script).parent.parent;
    final file = File('${package.path}/.dart_tool/package_config.json');
    check(await file.exists(), 'existing package map required; no pub get');
    return file.absolute;
  }
}

Future<File> extractLegacyWriter(Directory work) async {
  final package = File.fromUri(Platform.script).parent.parent;
  final result = await Process.run('git', [
    '-C',
    package.path,
    'ls-tree',
    '--full-tree',
    '-r',
    '--name-only',
    _baseline,
    '--',
    'shiyu/packages/learning_core/lib',
  ]);
  check(
    result.exitCode == 0 && (result.stderr as String).trim().isEmpty,
    'actual pinned N1 Git source required, never fetch or simulate it',
  );
  final frozen = Directory('${work.path}/frozen-n1');
  await frozen.create();
  final sourceHashes = <String, String>{};
  for (final path
      in (result.stdout as String)
          .split(RegExp(r'\r?\n'))
          .where((s) => s.isNotEmpty)) {
    const prefix = 'shiyu/packages/learning_core/lib/';
    check(
      path.startsWith(prefix) && path.endsWith('.dart') && !path.contains('..'),
      'closed old library source list',
    );
    final blob = await Process.run(
      'git',
      ['-C', package.path, 'show', '$_baseline:$path'],
      stdoutEncoding: null,
      stderrEncoding: utf8,
    );
    check(
      blob.exitCode == 0 && (blob.stderr as String).trim().isEmpty,
      'old source blob unavailable: $path',
    );
    final raw = blob.stdout as List<int>;
    final relative = path.substring(prefix.length);
    final target = File('${frozen.path}/lib/$relative');
    await target.parent.create(recursive: true);
    await target.writeAsBytes(raw, flush: true);
    sourceHashes[relative] = digest(raw);
  }
  check(
    sourceHashes.containsKey('learning_core.dart') &&
        sourceHashes.containsKey('src/file_learning_store.dart'),
    'real N1 library closure',
  );
  await File('${frozen.path}/source-manifest.local.json').writeAsString(
    jsonEncode({
      'commit': _baseline,
      'librarySources': sourceHashes,
      'networkFetch': false,
    }),
    flush: true,
  );
  final writer = File('${work.path}/actual-n1-writer.dart');
  final uri = File('${frozen.path}/lib/learning_core.dart').absolute.uri
      .toString();
  await writer.writeAsString(
    _legacyProgram.replaceAll('@OLD_CORE_URI@', uri),
    flush: true,
  );
  return writer;
}

final class TrapWorker implements NarrationWorker {
  int starts = 0;
  @override
  Future<NarrationWorkerOutput> run(
    NarrationWorkerInput input, {
    required Future<void> stopRequested,
  }) async {
    starts++;
    throw StateError(
      'Recovery must not automatically start or resend a worker',
    );
  }
}

final class SyntheticGate implements NarrationResourceGate {
  @override
  Future<void> requireAvailable({
    required NarrationSnapshot snapshot,
    required NarrationVoiceConfig voiceConfig,
    required NarrationProcessingChoice processingChoice,
  }) async {
    check(
      snapshot.scope.ownerId == _owner &&
          snapshot.sentences.length == 1 &&
          snapshot.sentences.single.english == _english &&
          snapshot.sourceTextSha256 == digest(utf8.encode(_source)),
      'controlled synthetic source and English only',
    );
  }
}

NarrationVoiceConfig testVoice() => NarrationVoiceConfig(
  engineFamily: 'Controlled recovery fixture; not speech',
  runtimeIdentity: 'no-native-process-or-audio',
  runtimeEvidenceSha256: 'a' * 64,
  voiceId: 'controlled-recovery-voice',
  voiceName: 'Controlled structure only',
  helperBuildSha256: 'b' * 64,
);
NarrationPrepareRequest request(String id) => NarrationPrepareRequest(
  candidateId: id,
  expectedRevision: 1,
  requestId: 'n2-controlled-crash-prepare',
  voiceConfig: testVoice(),
  processingChoice: NarrationProcessingChoice(
    usePurpose: NarrationUsePurpose.originalSyntheticPrivateTest,
    rightsEvidence: 'Controlled recovery fixture only',
    disclosureId: 'n2-recovery',
    networkPolicy: NarrationNetworkPolicy.unknownEnginePublicSampleOnly,
  ),
);

Future<void> assertHeld(
  Directory root,
  String plainId,
  Map<String, Uint8List> before, {
  String? operationId,
}) async {
  final material = await FileMaterialStore.open(
    root: Directory('${root.path}/materials'),
    trustedOwnerId: _owner,
  );
  final worker = TrapWorker();
  FileLearningStore? store;
  try {
    try {
      store = await FileLearningStore.open(
        root: learningRoot(root),
        materials: material,
        narrationResourceGate: SyntheticGate(),
        narrationWorker: worker,
      );
    } on LearningStoreException catch (e) {
      check(
        {
          LearningErrorCode.corruptStore,
          LearningErrorCode.recoveryHold,
        }.contains(e.code),
        'typed high-schema rejection required',
      );
    }
    if (store != null) {
      check(
        store.recoveryReport.issues.any((v) => v.startsWith('recovery_hold:')),
        'unproven state became clean write authority',
      );
      var denied = false;
      try {
        if (operationId == null) {
          await store.reviseCandidate(
            candidateId: plainId,
            expectedRevision: 1,
            sentences: const [
              LearningSentenceInput(
                english: 'Plain fixture.',
                translation: 'Write probe',
              ),
            ],
          );
        } else {
          final p = decode(before['learning.json']!)['payload'] as Map;
          final op = (p['narrationOperations'] as Map)[operationId] as Map;
          await store.runNarration(
            operationId: operationId,
            expectedOperationRevision: op['revision'] as int,
          );
        }
      } on LearningStoreException catch (e) {
        denied = {
          LearningErrorCode.corruptStore,
          LearningErrorCode.recoveryHold,
        }.contains(e.code);
      }
      check(denied, 'unproven recovery allowed an ordinary write/run');
    }
    check(worker.starts == 0, 'recovery launched a worker');
    await unchanged(root, before);
  } finally {
    await closeStores(store, material);
  }
  await unchanged(root, before);
}

Future<void> checkCleanMigration(Directory root) async {
  final info = await meta(root), old = await manifest(root);
  final oldPayload = old['payload'] as Map<String, dynamic>;
  check(old['schema'] == 4, 'fixture must be written by actual old N1');
  final oldPrimary = await dataFile(root, 'learning.json').readAsBytes();
  final oldBackup = await dataFile(root, 'learning.bak').readAsBytes();
  final material = await FileMaterialStore.open(
    root: Directory('${root.path}/materials'),
    trustedOwnerId: _owner,
  );
  FileLearningStore? store;
  try {
    store = await FileLearningStore.open(
      root: learningRoot(root),
      materials: material,
    );
    final next = await manifest(root),
        p = next['payload'] as Map<String, dynamic>;
    check(
      next['schema'] == 5 &&
          await dataFile(root, 'store.marker').readAsString() ==
              'learning_core:5',
      'normal publish must reach schema5',
    );
    check(
      store.narrationScopeId == oldPayload['scopeId'],
      'migration invented a scope',
    );
    for (final name in [
      'ownerId',
      'versions',
      'checkpoints',
      'candidateDeliveries',
      'narrationOperations',
      'narrationRequests',
      'narrationConsents',
      'narrationSnapshotIntents',
      'narrationTextOnlyConfirmations',
    ]) {
      check(
        same(p[name], oldPayload[name]),
        'old business/journal changed: $name',
      );
    }
    for (final entry in (oldPayload['candidates'] as Map).entries) {
      final c = (p['candidates'] as Map)[entry.key] as Map;
      for (final oldField in (entry.value as Map).entries) {
        check(
          c.containsKey(oldField.key) && same(c[oldField.key], oldField.value),
          'old candidate field changed',
        );
      }
      check(
        !c.containsKey('narrationBinding') &&
            !c.containsKey('narrationReadyConfirmationRef'),
        'migration forged audio or ready ACK',
      );
    }
    check(
      same(
        (p['candidates'] as Map)[info['textOnlyCandidate']]['mediaSelection'],
        {'mode': 'textOnly'},
      ),
      'explicit textOnly history lost',
    );
    check(
      same(
        (p['candidates'] as Map)[info['pendingCandidate']]['mediaSelection'],
        {'mode': 'localOsTts', 'operationId': info['pendingOperation']},
      ),
      'durable local choice lost',
    );
    for (final name in [
      'narrationResultIntents',
      'narrationResultReceipts',
      'narrationReadyConfirmations',
    ]) {
      check(
        p[name] is Map && (p[name] as Map).isEmpty,
        'migration manufactured a result',
      );
    }
    check(
      digest(await dataFile(root, 'learning.schema4.snapshot').readAsBytes()) ==
          digest(oldPrimary),
      'primary4 raw archive mismatch',
    );
    check(
      digest(
            await dataFile(
              root,
              'learning.schema4.backup.snapshot',
            ).readAsBytes(),
          ) ==
          digest(oldBackup),
      'backup4 archive incorrectly copied from primary',
    );
    final version = await store.confirmTextOnlyCandidate(
      candidateId: info['textOnlyCandidate'] as String,
      expectedRevision: 3,
      confirmationRequestId: 'legacy-textonly-ack',
    );
    check(
      version.binding.learningVersionId == info['partialVersion'] &&
          version.state == LearningState.partial &&
          version.media == null,
      'old textOnly ACK/version was recreated',
    );
    final progress = await store.restoreProgress(
      info['checkpointVersion'] as String,
    );
    check(
      progress != null &&
          progress.position.inMilliseconds == 321 &&
          progress.resumeIntent == PlaybackIntent.paused,
      'paused checkpoint was lost or restored playing',
    );
  } finally {
    await closeStores(store, material);
  }
}

Uint8List controlledTone() {
  const frames = 800, dataBytes = frames * 2;
  final b = Uint8List(44 + dataBytes), d = ByteData.sublistView(b);
  for (final e in {0: 'RIFF', 8: 'WAVE', 12: 'fmt ', 36: 'data'}.entries) {
    b.setRange(e.key, e.key + 4, ascii.encode(e.value));
  }
  d.setUint32(4, 36 + dataBytes, Endian.little);
  d.setUint32(16, 16, Endian.little);
  d.setUint16(20, 1, Endian.little);
  d.setUint16(22, 1, Endian.little);
  d.setUint32(24, 16000, Endian.little);
  d.setUint32(28, 32000, Endian.little);
  d.setUint16(32, 2, Endian.little);
  d.setUint16(34, 16, Endian.little);
  d.setUint32(40, dataBytes, Endian.little);
  for (var i = 0; i < frames; i++) {
    d.setInt16(44 + i * 2, i.isEven ? 1000 : -1000, Endian.little);
  }
  return b;
}

final class CrashWorker implements NarrationWorker {
  CrashWorker(this.root, this.mode);
  final Directory root;
  final String mode;
  @override
  Future<NarrationWorkerOutput> run(
    NarrationWorkerInput input, {
    required Future<void> stopRequested,
  }) async {
    await File('${root.path}/controlled-worker-started.local.json')
        .writeAsString(
          jsonEncode({
            'mode': mode,
            'operationId': input.operationId,
            'runId': input.runId,
            'controlledFixtureOnly': true,
            'nativeResourceStarted': false,
          }),
          flush: true,
        );
    if (mode == 'running') exit(_crashExit);
    return NarrationWorkerOutput(
      wavBytes: controlledTone(),
      actualEngineId: input.voiceConfig.engineFamily,
      actualVoiceId: input.voiceConfig.voiceId,
      actualVoiceName: input.voiceConfig.voiceName,
      actualCulture: 'en-US',
      terminalEvidence: NarrationWorkerTerminalEvidence(
        runId: input.runId,
        workerBuildSha256: input.voiceConfig.helperBuildSha256,
        processExitCode: 0,
        processExited: true,
        stdoutEof: true,
        stderrEof: true,
        outputClosed: true,
        writersSettled: true,
      ),
    );
  }
}

final class CrashMaterials implements MaterialStore, IdempotentArtifactStore {
  CrashMaterials(this.real, this.root, this.mode);
  final FileMaterialStore real;
  final Directory root;
  final String mode;
  @override
  String get trustedOwnerId => real.trustedOwnerId;
  @override
  RecoveryReport get recoveryReport => real.recoveryReport;
  @override
  Future<MaterialDraft> createDraft({
    required String title,
    String text = '',
    Iterable<ArtifactRef> artifacts = const [],
  }) => real.createDraft(title: title, text: text, artifacts: artifacts);
  @override
  Future<MaterialDraft> readDraft(String id) => real.readDraft(id);
  @override
  Future<List<MaterialDraft>> listDrafts() => real.listDrafts();
  @override
  Future<MaterialDraft> updateDraft({
    required String materialId,
    required int expectedRevision,
    String? title,
    String? text,
    Iterable<ArtifactRef>? artifacts,
  }) => real.updateDraft(
    materialId: materialId,
    expectedRevision: expectedRevision,
    title: title,
    text: text,
    artifacts: artifacts,
  );
  @override
  Future<MaterialVersion> confirmVersion({
    required String materialId,
    required int expectedRevision,
  }) => real.confirmVersion(
    materialId: materialId,
    expectedRevision: expectedRevision,
  );
  @override
  Future<MaterialVersion> readVersion(String id) => real.readVersion(id);
  @override
  Future<List<MaterialVersion>> listVersions(String id) =>
      real.listVersions(id);
  @override
  Future<ArtifactRef> importArtifact(Uint8List b) => real.importArtifact(b);
  @override
  Future<Uint8List> readArtifact(ArtifactRef ref) => real.readArtifact(ref);
  @override
  Future<ArtifactRef> registerArtifactOnce({
    required String operationKey,
    required String expectedSha256,
    required Uint8List bytes,
  }) => real.registerArtifactOnce(
    operationKey: operationKey,
    expectedSha256: expectedSha256,
    bytes: bytes,
  );
  @override
  Future<ArtifactRef?> findArtifactRegistration(String key) async {
    if (mode == 'prepared' && await dataFile(root, 'learning.json').exists()) {
      final p = (await manifest(root))['payload'] as Map;
      final intents = p['narrationResultIntents'] as Map?;
      if (intents != null &&
          intents.values.any((v) => (v as Map)['audioOperationKey'] == key)) {
        await File('${root.path}/controlled-result-prepared.local.json')
            .writeAsString(
              jsonEncode({
                'audioOperationKey': key,
                'crashBeforeRegistration': true,
              }),
              flush: true,
            );
        exit(_crashExit);
      }
    }
    return real.findArtifactRegistration(key);
  }

  @override
  Future<void> close() => real.close();
}

Future<void> crashCurrent(Directory root, String mode) async {
  await root.create();
  final real = await FileMaterialStore.open(
    root: Directory('${root.path}/materials'),
    trustedOwnerId: _owner,
  );
  final materials = CrashMaterials(real, root, mode);
  final draft = await materials.createDraft(
    title: 'Controlled N2 recovery only',
    text: _source,
  );
  final source = await materials.confirmVersion(
    materialId: draft.materialId,
    expectedRevision: draft.revision,
  );
  final store = await FileLearningStore.open(
    root: learningRoot(root),
    materials: materials,
    narrationResourceGate: SyntheticGate(),
    narrationWorker: CrashWorker(root, mode),
  );
  final received = await store.receiveCandidate(
    sender: const CandidateSender(
      integrationId: 'n2-recovery-only',
      transport: CandidateTransport.controlledTest,
    ),
    input: LearningCandidateInput(
      materialId: source.materialId,
      materialVersionId: source.versionId,
      sourceTextSha256: digest(utf8.encode(source.text)),
      deliveryId: 'controlled-n2-crash',
      sentences: const [
        LearningSentenceInput(english: _english, translation: _source),
      ],
      declaration: const SourceDeclaration(
        preparation:
            'Controlled protocol/tone only, no model or speech execution',
      ),
    ),
  );
  final preparing = await store.prepare(request(received.candidateId));
  await store.drainNarrationOperations();
  final queued = await store.read(preparing.operationId);
  await store.runNarration(
    operationId: queued.operationId,
    expectedOperationRevision: queued.revision,
  );
  await store.drainNarrationOperations();
  throw StateError('actual Core crash checkpoint was not reached');
}

Future<void> main(List<String> args) async {
  if (args.length == 2 &&
      const {'crash-running', 'crash-prepared'}.contains(args[0])) {
    await crashCurrent(Directory(args[1]), args[0].substring(6));
    return;
  }
  check(args.isEmpty, 'closed independent test parameters');
  final suite = await Directory.systemTemp.createTemp('shiyu-n2-recovery-');
  _childEvidenceRoot = suite;
  final coreBefore = await currentCoreInputs();
  final writer = await extractLegacyWriter(suite);
  final template = Directory('${suite.path}/actual-n1-data');
  final created = await runDart(writer, ['create4', template.path]);
  check(created.exitCode == 0, 'actual N1 writer failed: ${created.stderr}');
  check(
    (await manifest(template))['schema'] == 4,
    'old fixture was not genuinely schema4',
  );
  var passed = 0, failed = 0;
  final caseResults = <Map<String, Object?>>[];
  Future<void> run(String name, Future<void> Function() body) async {
    try {
      await body();
      passed++;
      caseResults.add({'name': name, 'passed': true});
      stdout.writeln('PASS $name');
    } catch (e, s) {
      failed++;
      caseResults.add({
        'name': name,
        'passed': false,
        'errorType': e.runtimeType.toString(),
      });
      stderr.writeln('FAIL $name: $e\n$s');
    }
  }

  Future<Directory> clone(String name) async {
    final root = Directory('${suite.path}/$name');
    await cloneData(template, root);
    return root;
  }

  Future<Directory> migrated(String name) async {
    final root = await clone(name);
    await checkCleanMigration(root);
    return root;
  }

  await run(
    'actual N1 reader mutation control really writes schema4',
    () async {
      final root = await clone('old-control');
      final r = await runDart(writer, ['check', root.path]);
      check(
        r.exitCode == 0 &&
            (jsonDecode((r.stdout as String).trim())
                    as Map)['mutationAccepted'] ==
                true,
        'old probe never exercised a valid write',
      );
    },
  );
  await run('actual complex4-to5 preserves scope epochs journals ACK progress and both raw archives', () async {
    await migrated('clean-migration');
  });
  Future<void> alter(Directory root, String kind) async {
    final oldP = await dataFile(template, 'learning.json').readAsBytes();
    final oldB = await dataFile(template, 'learning.bak').readAsBytes();
    switch (kind) {
      case 'primary5-backup4':
        await dataFile(root, 'learning.bak').writeAsBytes(oldB, flush: true);
        await dataFile(
          root,
          'store.marker',
        ).writeAsString('learning_core:4', flush: true);
      case 'primary4-backup5':
        await dataFile(root, 'learning.json').writeAsBytes(oldP, flush: true);
        await dataFile(
          root,
          'store.marker',
        ).writeAsString('learning_core:4', flush: true);
      case 'marker4-both5':
        await dataFile(
          root,
          'store.marker',
        ).writeAsString('learning_core:4', flush: true);
      case 'marker5-both4':
        await dataFile(root, 'learning.json').writeAsBytes(oldP, flush: true);
        await dataFile(root, 'learning.bak').writeAsBytes(oldB, flush: true);
      case 'pending5':
        await dataFile(root, 'learning.next').writeAsBytes(
          await dataFile(root, 'learning.json').readAsBytes(),
          flush: true,
        );
      case 'declared-invalid5-old4':
        final value = await manifest(root);
        final p = value['payload'] as Map<String, dynamic>;
        p.remove('scopeId');
        await dataFile(
          root,
          'learning.json',
        ).writeAsBytes(envelope(5, p), flush: true);
        await dataFile(root, 'learning.bak').writeAsBytes(oldB, flush: true);
        await dataFile(
          root,
          'store.marker',
        ).writeAsString('learning_core:4', flush: true);
      case 'clean5':
        break;
      default:
        throw StateError('unknown fixture');
    }
  }

  for (final kind in [
    'primary5-backup4',
    'primary4-backup5',
    'marker4-both5',
    'marker5-both4',
    'pending5',
    'declared-invalid5-old4',
  ]) {
    await run(
      '$kind holds without rewriting original peers marker pending or archives',
      () async {
        final root = await migrated('new-$kind');
        await alter(root, kind);
        final before = await protectedFiles(root);
        final info = await meta(root);
        await assertHeld(root, info['plainCandidate'] as String, before);
      },
    );
  }
  for (final kind in [
    'clean5',
    'primary5-backup4',
    'primary4-backup5',
    'declared-invalid5-old4',
  ]) {
    await run(
      'actual0755 reader rejects $kind without adopting old4 as writable',
      () async {
        final root = await migrated('old-$kind');
        await alter(root, kind);
        final before = await protectedFiles(root);
        final r = await runDart(writer, ['check', root.path]);
        check(r.exitCode == 0, 'legacy reader crash: ${r.stderr}');
        final result = jsonDecode((r.stdout as String).trim()) as Map;
        check(
          result['mutationAccepted'] == false &&
              result['rejectedOrHeld'] == true,
          'old reader silently wrote or claimed clean compatibility',
        );
        await unchanged(root, before);
      },
    );
  }
  for (final mode in ['running', 'prepared']) {
    await run(
      'actual Core $mode crash is retained and never automatically resends worker',
      () async {
        final root = Directory('${suite.path}/crash-$mode');
        final r = await runDart(File.fromUri(Platform.script), [
          'crash-$mode',
          root.path,
        ]);
        check(
          r.exitCode == _crashExit,
          'controlled writer did not stop at actual $mode checkpoint: ${r.stderr}',
        );
        final started = decode(
          await File('${root.path}/controlled-worker-started.local.json')
              .readAsBytes(),
        );
        final value = await manifest(root), p = value['payload'] as Map;
        final operationId = started['operationId'] as String,
            op = (p['narrationOperations'] as Map)[operationId] as Map;
        check(
          value['schema'] == 5 &&
              op['runAdmission']['runId'] == started['runId'] &&
              (p['versions'] as Map).isEmpty,
          'actual running/source/run/version evidence mismatch',
        );
        check(
          op['state'] == (mode == 'running' ? 'running' : 'resultPrepared'),
          'actual journal checkpoint was not persisted',
        );
        if (mode == 'prepared')
          check(
            (p['narrationResultIntents'] as Map)[operationId]['phase'] ==
                'prepared',
            'actual prepared intent required',
          );
        final before = await protectedFiles(root);
        await assertHeld(root, '0' * 32, before, operationId: operationId);
      },
    );
  }
  final coreAfter = await currentCoreInputs();
  final summary = {
    'scope': 'Independent actual N1 writer/reader plus controlled N2 recovery; no real speech',
    'baselineCommit': _baseline,
    'passed': passed,
    'failed': failed,
    'caseResults': caseResults,
    'childResults': _childSequence,
    'evidenceRoot': suite.path,
    'syntheticRootsRetained': true,
    'sourceSha256': digest(await File.fromUri(Platform.script).readAsBytes()),
    'coreInputsBefore': coreBefore,
    'coreInputsAfter': coreAfter,
    'coreInputsUnchanged': same(coreBefore, coreAfter),
    'speechDesktopOrPlaybackInvoked': false,
  };
  await File('${suite.path}/independent-result-summary.local.json')
      .writeAsString(jsonEncode(summary), flush: true);
  stdout.writeln(
    jsonEncode({
      'evidenceRoot': suite.path,
      'coreInputsUnchanged': summary['coreInputsUnchanged'],
      'summarySha256': digest(utf8.encode(jsonEncode(summary))),
    }),
  );
  stdout.writeln(
    'RESULT passed=$passed failed=$failed total=${passed + failed}; synthetic roots retained',
  );
  if (failed > 0) exitCode = 1;
}

// Compiled in its own process against Git-extracted 0755 library. This old
// writer creates real N1 records; no schema5 payload is relabelled as schema4.
const _legacyProgram = r'''
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:crypto/crypto.dart';
import 'package:material_core/material_core.dart';
import '@OLD_CORE_URI@';
const owner='n2-independent-recovery-synthetic-owner';
const english='We process only new partitions.';
String hash(List<int> b)=>sha256.convert(b).toString();
void need(bool v,String s){if(!v)throw StateError(s);}
NarrationVoiceConfig voice()=>NarrationVoiceConfig(engineFamily:'Controlled old fixture',runtimeIdentity:'no-native',runtimeEvidenceSha256:'a'*64,voiceId:'controlled-voice',voiceName:'Not actual speech',helperBuildSha256:'b'*64);
final class Gate implements NarrationResourceGate {
 Future<void> requireAvailable({required NarrationSnapshot snapshot,required NarrationVoiceConfig voiceConfig,required NarrationProcessingChoice processingChoice})async{need(snapshot.sentences.single.english==english,'only synthetic phrase');}
}
Uint8List tone(){const n=16000;final b=Uint8List(44+n*2),d=ByteData.sublistView(b);for(final e in{0:'RIFF',8:'WAVE',12:'fmt ',36:'data'}.entries)b.setRange(e.key,e.key+4,ascii.encode(e.value));d.setUint32(4,36+n*2,Endian.little);d.setUint32(16,16,Endian.little);d.setUint16(20,1,Endian.little);d.setUint16(22,1,Endian.little);d.setUint32(24,16000,Endian.little);d.setUint32(28,32000,Endian.little);d.setUint16(32,2,Endian.little);d.setUint16(34,16,Endian.little);d.setUint32(40,n*2,Endian.little);for(var i=0;i<n;i++)d.setInt16(44+i*2,i.isEven?1000:-1000,Endian.little);return b;}
Future<void> main(List<String> args)async{
 need(args.length==2&&(args[0]=='create4'||args[0]=='check'),'closed old writer mode');
 final root=Directory(args[1]);if(args[0]=='create4'){need(!await root.exists(),'fresh old data');await root.create();}
 final materials=await FileMaterialStore.open(root:Directory('${root.path}/materials'),trustedOwnerId:owner);
 FileLearningStore? learning;
 try{
  if(args[0]=='check'){
   final meta=jsonDecode(await File('${root.path}/fixture-meta.local.json').readAsString())as Map;
   var changed=false,held=false;
   try{
    learning=await FileLearningStore.open(root:Directory('${root.path}/learning'),materials:materials);
    held=learning.recoveryReport.issues.any((v)=>v.startsWith('recovery_hold:'));
    try{await learning.reviseCandidate(candidateId:meta['plainCandidate']as String,expectedRevision:1,sentences:const[LearningSentenceInput(english:'Plain fixture.',translation:'Valid mutation probe')]);changed=true;}
    on LearningStoreException catch(e){need({LearningErrorCode.recoveryHold,LearningErrorCode.corruptStore}.contains(e.code),'not an actual high-schema write rejection');held=true;}
   }on LearningStoreException catch(e){need({LearningErrorCode.recoveryHold,LearningErrorCode.corruptStore}.contains(e.code),'unexpected old reader error');held=true;}
   stdout.writeln(jsonEncode({'baseline':'0755c871e788a50f24c0f6f8d7ef8eaf5afb1b7a','mutationAccepted':changed,'rejectedOrHeld':held}));return;
  }
  learning=await FileLearningStore.open(root:Directory('${root.path}/learning'),materials:materials,narrationResourceGate:Gate());
  final draft=await materials.createDraft(title:'Original synthetic N1 history',text:'我们只处理新增分区。');
  final source=await materials.confirmVersion(materialId:draft.materialId,expectedRevision:draft.revision);
  Future<String> candidate(String delivery,String e)async=> (await learning!.receiveCandidate(sender:const CandidateSender(integrationId:'historical-synthetic-fixture',transport:CandidateTransport.controlledTest),input:LearningCandidateInput(materialId:source.materialId,materialVersionId:source.versionId,sourceTextSha256:hash(utf8.encode(source.text)),deliveryId:delivery,sentences:[LearningSentenceInput(english:e,translation:'合成恢复样例。')],declaration:const SourceDeclaration(preparation:'Original controlled history, no model or voice execution')))).candidateId;
  NarrationPrepareRequest request(String id,int rev,String req)=>NarrationPrepareRequest(candidateId:id,expectedRevision:rev,requestId:req,voiceConfig:voice(),processingChoice:NarrationProcessingChoice(usePurpose:NarrationUsePurpose.originalSyntheticPrivateTest,rightsEvidence:'Controlled fixture only',disclosureId:'old-fixture',networkPolicy:NarrationNetworkPolicy.unknownEnginePublicSampleOnly));
  final first=await candidate('old-first',english);
  final a=await learning.prepare(request(first,1,'old-initial'));await learning.drainNarrationOperations();
  await learning.reviseCandidate(candidateId:first,expectedRevision:1,sentences:const[LearningSentenceInput(english:'We process new partitions only.',translation:'合成恢复样例。')]);
  await learning.reviseCandidate(candidateId:first,expectedRevision:2,sentences:const[LearningSentenceInput(english:english,translation:'合成恢复样例。')]);
  final b=await learning.prepare(request(first,3,'old-after-edit-back'));await learning.drainNarrationOperations();final bv=await learning.read(b.operationId);await learning.cancel(operationId:bv.operationId,expectedOperationRevision:bv.revision);
  final partial=await learning.confirmTextOnlyCandidate(candidateId:first,expectedRevision:3,confirmationRequestId:'legacy-textonly-ack');
  final pending=await candidate('old-pending',english);final c=await learning.prepare(request(pending,1,'old-pending-choice'));await learning.drainNarrationOperations();final cv=await learning.read(c.operationId);await learning.cancel(operationId:cv.operationId,expectedOperationRevision:cv.revision);
  final plain=await candidate('old-plain','Plain fixture.');
  final audio=await materials.importArtifact(tone());
  final fixed=await learning.createVersion(materialVersionId:source.versionId,sentences:const[LearningSentenceInput(english:'Synthetic checkpoint tone.',translation:'非语音进度样例。')],textProvenance:const ContentProvenance(origin:ContentOrigin.synthetic,reference:'n2-historical-checkpoint-fixture'),media:LearningMediaInput(artifact:audio,provenance:const ContentProvenance(origin:ContentOrigin.synthetic,reference:'n2-synthetic-tone-not-speech'),timings:const[SentenceTiming(sentenceIndex:0,startMs:0,endMs:1000)]));
  final session=await learning.openPlayback(fixed.binding.learningVersionId);
  await learning.saveProgress(session:session,expectedRevision:session.progressRevision,sentenceId:fixed.sentences.single.sentenceId,position:const Duration(milliseconds:321));
  final metadata={'baseline':'0755c871e788a50f24c0f6f8d7ef8eaf5afb1b7a','ownerId':owner,'scopeId':learning.narrationScopeId,'textOnlyCandidate':first,'partialVersion':partial.binding.learningVersionId,'pendingCandidate':pending,'pendingOperation':c.operationId,'plainCandidate':plain,'checkpointVersion':fixed.binding.learningVersionId,'expectedEpoch':2,'initialOperation':a.operationId,'noNativeResources':true};
  await File('${root.path}/fixture-meta.local.json').writeAsString(jsonEncode(metadata),flush:true);
  stdout.writeln(jsonEncode({'writerCommit':metadata['baseline'],'schemaWritten':4,'noNativeResources':true}));
 }finally{
  Object? error;StackTrace? stack;
  try{if(learning!=null)await learning.close();}catch(e,s){error=e;stack=s;}
  try{await materials.close();}catch(e,s){error??=e;stack??=s;}
  if(error!=null)Error.throwWithStackTrace(error,stack!);
 }
}
''';
