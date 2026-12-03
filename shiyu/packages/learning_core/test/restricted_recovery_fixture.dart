// Synthetic owner adapter only. Real temp IO/locks/hash/observed stat, not a
// production Windows physical-identity/ACL implementation or live authority.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:learning_core/learning_core.dart';
import 'package:material_core/material_core.dart';

import 'narration_operation_regression.dart' as f;

String hash(List<int> bytes) => sha256.convert(bytes).toString();
Map<String, Object?> wire(NarrationWorkerInput i) => {
  'schema': 'shiyu.fixed-public-worker.request.v1',
  'runId': i.runId,
  'scopeId': i.scope.scopeId,
  'ownerId': i.scope.ownerId,
  'operationId': i.operationId,
  'operationRevision': i.operationRevision,
  'attemptId': i.attemptId,
  'fence': i.fence,
  'consentId': i.consentId,
  'consentEpoch': i.consentEpoch,
  'materialId': i.materialId,
  'sourceVersionId': i.sourceVersionId,
  'candidateId': i.candidateId,
  'inputRevision': i.inputRevision,
  'englishEpoch': i.englishEpoch,
  'sourceTextSha256': i.sourceTextSha256,
  'snapshotSha256': i.snapshotSha256,
  'englishSha256': i.englishSha256,
  'english': i.englishSentences,
  'voiceConfigSha256': i.voiceConfig.voiceConfigSha256,
  'helperBuildSha256': i.voiceConfig.helperBuildSha256,
  'voiceId': i.voiceConfig.voiceId,
  'voiceName': i.voiceConfig.voiceName,
  'rate': i.voiceConfig.rate,
  'volume': i.voiceConfig.volume,
};

final class RecordingWorker implements NarrationWorker {
  Uint8List? raw; // Deliberately no retained NarrationWorkerInput field.
  bool sealed = false, nativeEntered = false, terminal = false;
  final error = StateError('narration_broker_rejected_before_start');
  int calls = 0;
  @override
  Future<NarrationWorkerOutput> run(
    NarrationWorkerInput input, {
    required Future<void> stopRequested,
  }) async {
    calls++;
    raw = Uint8List.fromList(utf8.encode(jsonEncode(wire(input))));
    sealed = true;
    terminal = true;
    throw error;
  }
}

NarrationWorkerInput rebuild(Uint8List raw, Map op) {
  final r = jsonDecode(utf8.decode(raw)) as Map;
  final voice = NarrationCodec.decode(
    NarrationPayloadKind.voiceConfig,
    op['voiceConfig'],
  ) as NarrationVoiceConfig;
  final choice = NarrationCodec.decode(
    NarrationPayloadKind.processingChoice,
    op['processingChoice'],
  ) as NarrationProcessingChoice;
  return NarrationWorkerInput(
    scope: NarrationScope(
      scopeId: r['scopeId'] as String,
      ownerId: r['ownerId'] as String,
    ),
    operationId: r['operationId'] as String,
    operationRevision: r['operationRevision'] as int,
    attemptId: r['attemptId'] as String,
    fence: r['fence'] as int,
    consentId: r['consentId'] as String,
    consentEpoch: r['consentEpoch'] as int,
    runId: r['runId'] as String,
    materialId: r['materialId'] as String,
    sourceVersionId: r['sourceVersionId'] as String,
    sourceTextSha256: r['sourceTextSha256'] as String,
    candidateId: r['candidateId'] as String,
    inputRevision: r['inputRevision'] as int,
    englishEpoch: r['englishEpoch'] as int,
    snapshotSha256: r['snapshotSha256'] as String,
    englishSha256: r['englishSha256'] as String,
    englishSentences: (r['english'] as List).cast<String>(),
    voiceConfig: voice,
    processingChoice: choice,
  );
}

NarrationNotStartedEvidence witness(
  NarrationWorkerInput rebuilt,
  Uint8List raw, {
  String? ownerContext,
}) => NarrationNotStartedEvidence(
  input: rebuilt,
  requestSha256: hash(raw),
  brokerSourceSha256: '2' * 64,
  ownerContextSha256: ownerContext ?? '3' * 64,
  proofSha256: '4' * 64,
  sealed: true,
  nativeEntered: false,
  requestSettled: true,
  writersAdmitted: false,
  transportSettled: true,
);

final class IoAuthority implements NarrationRestrictedRecoveryAuthority {
  IoAuthority._(this.learningRoot, this.ownerId, this.lock);
  final Directory learningRoot;
  final String ownerId;
  final RandomAccessFile lock;
  static final Map<String, IoAuthority> held = {};
  bool released = false, deleteFails = false, verifyFails = false;
  int creates = 0, removes = 0, pinCloses = 0;
  final List<Object> retained = [];
  final List<IoPin> pins = [];
  @override
  String get ownerBindingSha256 => 'a' * 64;
  static Future<IoAuthority> acquire(
    Directory learningRoot,
    String owner,
  ) async {
    final key = learningRoot.absolute.path;
    if (held.containsKey(key)) throw StateError('synthetic G1 already held');
    final fd = await File('${learningRoot.parent.path}/.synthetic-recovery-g1')
        .open(mode: FileMode.append);
    try {
      await fd.lock(FileLock.exclusive);
    } catch (_) {
      await fd.close();
      rethrow;
    }
    final a = IoAuthority._(learningRoot, owner, fd);
    held[key] = a;
    return a;
  }

  @override
  void retainRecovery(Object value) => retained.add(value);
  @override
  Future<void> verifyExclusiveG1({
    required String learningRoot,
    required String ownerId,
  }) async {
    if (released ||
        verifyFails ||
        !identical(held[this.learningRoot.absolute.path], this) ||
        ownerId != this.ownerId ||
        !await FileSystemEntity.identical(learningRoot, this.learningRoot.path))
      throw StateError('synthetic current exclusive G1 mismatch');
  }

  @override
  Future<NarrationOwnedRecoveryHold> createDerivedHold({
    required String path,
    required Uint8List bytes,
  }) async {
    await verifyExclusiveG1(learningRoot: learningRoot.path, ownerId: ownerId);
    if (!File(path).absolute.uri
            .normalizePath()
            .toString()
            .startsWith(learningRoot.absolute.uri.normalizePath().toString()) ||
        !path.endsWith('learning.recovery.hold'))
      throw StateError('hold path');
    final file = File(path);
    await file.create(exclusive: true);
    creates++;
    await file.writeAsBytes(bytes, flush: true);
    final fd = await file.open();
    final p = IoPin(this, file, fd, await file.stat());
    pins.add(p);
    return p;
  }

  Future<void> release() async {
    if (pins.any((p) => !p.closed))
      throw StateError('owned recovery pin still retained');
    await lock.unlock();
    await lock.close();
    held.remove(learningRoot.absolute.path);
    released = true;
  }

  Future<void> teardownKnownInjectedFixture() async {
    // Test fault teardown only: no real Native, no uncertain real IO occurred.
    for (final p in pins) {
      if (!p.closed) await p.closeKnown();
    }
    if (!released) await release();
  }
}

final class IoPin implements NarrationOwnedRecoveryHold {
  IoPin(this.owner, this.file, this.fd, this.originalStat);
  final IoAuthority owner;
  final File file;
  final RandomAccessFile fd;
  final FileStat originalStat;
  bool closed = false, removeEntered = false, closeEntered = false;
  String? lastVerifiedSha;
  @override
  Future<void> verifyOriginal({required String expectedSha256}) async {
    if (closed) throw StateError('closed original pin');
    await owner.verifyExclusiveG1(
      learningRoot: owner.learningRoot.path,
      ownerId: owner.ownerId,
    );
    await fd.setPosition(0);
    final original = await fd.read(await fd.length()),
        current = await file.readAsBytes();
    final now = await file.stat();
    if (hash(original) != expectedSha256 ||
        hash(current) != expectedSha256 ||
        now.changed != originalStat.changed ||
        now.modified != originalStat.modified ||
        now.size != originalStat.size)
      throw StateError('same held synthetic file changed');
    lastVerifiedSha = expectedSha256;
  }

  @override
  Future<void> removeOriginal() async {
    if (removeEntered) throw StateError('no repeated unlink');
    removeEntered = true;
    owner.removes++;
    if (owner.deleteFails) throw StateError('known synthetic pre-unlink fault');
    // Synthetic Dart IO adapter: Windows RAF does not share DELETE. Under this
    // test's real exclusive G1, verify, known-close the handle, then unlink.
    // A live adapter must implement original physical identity deletion.
    await verifyOriginal(expectedSha256: lastVerifiedSha!);
    await closeKnown();
    await file.delete();
  }

  @override
  Future<void> closeKnown() async {
    if (closed) return;
    if (closeEntered) throw StateError('unknown prior close never retried');
    closeEntered = true;
    await fd.close();
    closed = true;
    owner.pinCloses++;
  }
}

final class RebuiltVerifier implements NarrationNotStartedVerifier {
  RebuiltVerifier(this.authority, this.worker, this.raw);
  final IoAuthority authority;
  final RecordingWorker worker;
  final Uint8List raw;
  Future<void> Function()? beforeVerify;
  @override
  Future<void> verify(NarrationNotStartedEvidence e) async {
    if (beforeVerify != null) await beforeVerify!();
    await authority.verifyExclusiveG1(
      learningRoot: authority.learningRoot.path,
      ownerId: authority.ownerId,
    );
    if (!worker.sealed ||
        worker.nativeEntered ||
        !worker.terminal ||
        e.requestSha256 != hash(raw) ||
        hash(utf8.encode(jsonEncode(wire(e.input)))) != hash(raw) ||
        e.brokerSourceSha256 != '2' * 64 ||
        e.ownerContextSha256 != '3' * 64 ||
        e.proofSha256 != '4' * 64)
      throw StateError('reconstructed original request witness mismatch');
  }
}

final class RecoveryFixture {
  RecoveryFixture(
    this.lab,
    this.worker,
    this.op,
    this.raw,
    this.owner,
    this.verifier,
  );
  final f.Lab lab;
  final RecordingWorker worker;
  final Map op;
  final Uint8List raw;
  final IoAuthority owner;
  final RebuiltVerifier verifier;
  NarrationWorkerInput get rebuilt => rebuild(raw, op);
  NarrationNotStartedEvidence get evidence => witness(rebuilt, raw);
  NarrationRecoveryTarget get target => NarrationRecoveryTarget(
    scope: rebuilt.scope,
    operationId: op['id'] as String,
    runId: rebuilt.runId,
    expectedRevision: 4,
    expectedCurrentFence: 2,
    requestSha256: hash(raw),
    ownerBindingSha256: owner.ownerBindingSha256,
  );
  File get primary => File(
    '${lab.learningRoot.path}/${hash(utf8.encode('learning-owner:${lab.materials.trustedOwnerId}'))}/learning.json',
  );
  File get hold => File('${primary.parent.path}/learning.recovery.hold');
  static Future<RecoveryFixture> create({
    bool withUnrelatedReadyA = false,
  }) async {
    final w = RecordingWorker();
    var lab = await f.Lab.open(mediaCandidate: withUnrelatedReadyA);
    if (withUnrelatedReadyA) {
      await lab.learning.confirmCandidate(
        candidateId: lab.candidateId,
        expectedRevision: 1,
      );
    }
    await lab.learning.close();
    if (withUnrelatedReadyA) {
      final draft = await lab.materials.createDraft(
        title: 'Unrelated B target',
        text: 'Synthetic B source',
      );
      final source = await lab.materials.confirmVersion(
        materialId: draft.materialId,
        expectedRevision: draft.revision,
      );
      final learning = await FileLearningStore.open(
        root: lab.learningRoot,
        materials: lab.materials,
        narrationResourceGate: f.SyntheticAvailableGate(source),
        narrationWorker: w,
      );
      final c = await learning.receiveCandidate(
        sender: const CandidateSender(
          integrationId: 'synthetic-B',
          transport: CandidateTransport.controlledTest,
        ),
        input: LearningCandidateInput(
          materialId: source.materialId,
          materialVersionId: source.versionId,
          sourceTextSha256: hash(utf8.encode(source.text)),
          deliveryId: 'synthetic-B-no-model',
          sentences: const [f.initialSentence],
          declaration: const SourceDeclaration(preparation: 'Synthetic B only'),
        ),
      );
      lab = f.Lab(
        lab.materials,
        learning,
        lab.learningRoot,
        source,
        c.candidateId,
      );
    } else {
      lab.learning = await FileLearningStore.open(
        root: lab.learningRoot,
        materials: lab.materials,
        narrationResourceGate: f.SyntheticAvailableGate(lab.source),
        narrationWorker: w,
      );
    }
    final p = await lab.learning.prepare(lab.request());
    await lab.learning.drainNarrationOperations();
    final q = await lab.learning.read(p.operationId);
    await lab.learning.runNarration(
      operationId: q.operationId,
      expectedOperationRevision: q.revision,
    );
    try {
      await lab.learning.drainNarrationOperations();
    } catch (e) {
      f.check(identical(e, w.error), 'original plain failure');
    }
    final payload = await lab.persisted(),
        op = Map<String, dynamic>.from(
          payload['narrationOperations'][q.operationId] as Map,
        );
    try {
      await lab.learning.close();
    } catch (e) {
      f.check(
        identical(e, w.error),
        'old known closed with historical failure',
      );
    }
    final a = await IoAuthority.acquire(
      lab.learningRoot,
      lab.materials.trustedOwnerId,
    );
    final raw = Uint8List.fromList(w.raw!),
        v = RebuiltVerifier(a, w, Uint8List.fromList(w.raw!));
    return RecoveryFixture(lab, w, op, raw, a, v);
  }

  Future<NarrationRestrictedRecovery> open({
    NarrationRecoveryTarget? target,
    MaterialStore? materials,
  }) => FileLearningStore.openRestrictedNarrationRecovery(
    root: lab.learningRoot,
    materials: materials ?? lab.materials,
    authority: owner,
    verifier: verifier,
    target: target ?? this.target,
  );
  Future<void> cleanup() async {
    await owner.teardownKnownInjectedFixture();
    await lab.materials.close();
  }
}
