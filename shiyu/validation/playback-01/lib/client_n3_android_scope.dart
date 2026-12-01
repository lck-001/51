/// Finite debug Android bootstrap. No Flutter, platform channel, worker or
/// translation execution. The normal entry executes it only under the explicit
/// debug Android validation defines; ordinary builds do not bootstrap data.
library;

import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart' as hashes;
import 'package:material_core/material_core.dart';
import 'package:learning_core/learning_core.dart';

enum ClientN3AndroidScopeError {
  invalidScope,
  unapprovedPlatform,
  profileMismatch,
  providerNotUnavailable,
  existingProfile,
  incomplete,
  corrupt,
  ownerMismatch,
  storeHold,
}

final class ClientN3AndroidScopeException implements Exception {
  const ClientN3AndroidScopeException(this.code);
  final ClientN3AndroidScopeError code;
  @override
  String toString() => 'ClientN3AndroidScopeException(${code.name})';
}

final class ClientN3AndroidScope {
  const ClientN3AndroidScope._(this.value);
  final String value;
  static ClientN3AndroidScope? guard({
    required bool enabled,
    required bool debug,
    required bool android,
    required String scope,
  }) {
    if (!enabled) return null; // Preserve the unconfigured normal/Windows path.
    if (!debug || !android) {
      throw const ClientN3AndroidScopeException(
        ClientN3AndroidScopeError.unapprovedPlatform,
      );
    }
    if (!RegExp(r'^n3-[0-9a-f]{32}$').hasMatch(scope)) {
      throw const ClientN3AndroidScopeException(
        ClientN3AndroidScopeError.invalidScope,
      );
    }
    return ClientN3AndroidScope._(scope);
  }

  Directory profileDirectory(Directory applicationSupportDirectory) =>
      Directory('${applicationSupportDirectory.path}/$value');
}

final class ClientN3AndroidBootstrapReceipt {
  const ClientN3AndroidBootstrapReceipt({
    required this.scope,
    required this.ownerId,
    required this.learningScopeId,
    required this.materialId,
    required this.sourceVersionId,
    required this.candidateId,
    required this.reused,
  });
  final String scope,
      ownerId,
      learningScopeId,
      materialId,
      sourceVersionId,
      candidateId;
  final bool reused;
}

const n3AndroidOriginalChinese = '我们只处理新增分区。';
const n3AndroidProvidedEnglish = 'We process only new partitions.';
const n3AndroidBootstrapAdmission = 'n3-android-bootstrap.admission.json';
const n3AndroidBootstrapRecord = 'n3-android-bootstrap.json';
const _purpose = 'originalSyntheticAndroidMechanismOnly';
const _integration = 'n3-android-validation-bootstrap';
const _declaration = SourceDeclaration(
  preparation: 'Original synthetic Android validation. English explicitly supplied; no automatic translation, speech or scoring.',
  notes: 'Finite debug Android scope only; normal UI and default Unavailable provider remain unchanged.',
);
final _inFlight =
    Expando<
      Map<(String, FileMaterialStore), Future<ClientN3AndroidBootstrapReceipt>>
    >();
String _sha(List<int> bytes) => hashes.sha256.convert(bytes).toString();
String _path(Directory dir) => dir.absolute.uri.normalizePath().toFilePath();
Never _fail(ClientN3AndroidScopeError code) =>
    throw ClientN3AndroidScopeException(code);

/// Root captures freshProfile *before* opening storage and must inject no gate
/// or worker for this Android scope. A local metadata receipt never grants a
/// provider, confirms learning, repairs a store, or replaces either authority.
Future<ClientN3AndroidBootstrapReceipt> prepareN3AndroidBootstrap({
  required ClientN3AndroidScope scope,
  required Directory applicationSupportDirectory,
  required Directory profileDirectory,
  required FileMaterialStore materials,
  required FileLearningStore learning,
  required bool freshProfile,
  required bool defaultUnavailable,
}) {
  if (!defaultUnavailable) {
    _fail(ClientN3AndroidScopeError.providerNotUnavailable);
  }
  if (_path(scope.profileDirectory(applicationSupportDirectory)) !=
      _path(profileDirectory)) {
    _fail(ClientN3AndroidScopeError.profileMismatch);
  }
  if (materials.trustedOwnerId != learning.trustedOwnerId) {
    _fail(ClientN3AndroidScopeError.ownerMismatch);
  }
  final active = _inFlight[learning] ??=
      <(String, FileMaterialStore), Future<ClientN3AndroidBootstrapReceipt>>{};
  final key = (_path(profileDirectory), materials), old = active[key];
  if (old != null) return old;
  final future = _prepare(
    scope,
    profileDirectory,
    materials,
    learning,
    freshProfile,
  );
  active[key] = future;
  void finished() {
    if (identical(active[key], future)) active.remove(key);
  }

  future.then(
    (_) => finished(),
    onError: (Object _, StackTrace _) => finished(),
  );
  return future;
}

Map<String, dynamic> _base(
  ClientN3AndroidScope scope,
  FileMaterialStore materials,
  FileLearningStore learning,
) => {
  'scope': scope.value,
  'ownerId': materials.trustedOwnerId,
  'learningScopeId': learning.narrationScopeId,
  'purpose': _purpose,
  'sourceTextSha256': _sha(utf8.encode(n3AndroidOriginalChinese)),
  'originalEnglishSha256': NarrationCodec.sha256Of(
    NarrationEnglishText([n3AndroidProvidedEnglish]),
  ),
  'deliveryId': 'n3-original-${scope.value}',
};
String _encode(Map<String, dynamic> payload) => jsonEncode({
  'schema': 1,
  'payload': payload,
  'sha256': _sha(utf8.encode(jsonEncode(payload))),
});
Future<Map<String, dynamic>> _read(File file, Set<String> fields) async {
  if (await FileSystemEntity.type(file.path, followLinks: false) !=
          FileSystemEntityType.file ||
      await file.length() > 4096) {
    _fail(ClientN3AndroidScopeError.corrupt);
  }
  try {
    final envelope =
        jsonDecode(await file.readAsString()) as Map<String, dynamic>;
    if (envelope.length != 3 ||
        envelope['schema'] != 1 ||
        envelope['payload'] is! Map<String, dynamic>) {
      _fail(ClientN3AndroidScopeError.corrupt);
    }
    final p = envelope['payload'] as Map<String, dynamic>;
    if (p.length != fields.length ||
        p.keys.any((k) => !fields.contains(k)) ||
        p.values.any((v) => v is! String) ||
        envelope['sha256'] != _sha(utf8.encode(jsonEncode(p)))) {
      _fail(ClientN3AndroidScopeError.corrupt);
    }
    return p;
  } on ClientN3AndroidScopeException {
    rethrow;
  } catch (_) {
    _fail(ClientN3AndroidScopeError.corrupt);
  }
}

const _baseFields = {
  'scope',
  'ownerId',
  'learningScopeId',
  'purpose',
  'sourceTextSha256',
  'originalEnglishSha256',
  'deliveryId',
};
void _sameBase(Map<String, dynamic> p, Map<String, dynamic> base) {
  if (base.entries.any((e) => p[e.key] != e.value)) {
    _fail(ClientN3AndroidScopeError.corrupt);
  }
}

void _storeGate(FileMaterialStore materials, FileLearningStore learning) {
  learning.narrationScopeId; // Propagates the original typed recoveryHold.
  if (!{
        RecoveryStatus.initialized,
        RecoveryStatus.clean,
      }.contains(materials.recoveryReport.status) ||
      !{
        LearningRecoveryStatus.initialized,
        LearningRecoveryStatus.clean,
      }.contains(learning.recoveryReport.status)) {
    _fail(ClientN3AndroidScopeError.storeHold);
  }
}

Future<ClientN3AndroidBootstrapReceipt> _verify(
  Map<String, dynamic> record,
  Map<String, dynamic> base,
  FileMaterialStore materials,
  FileLearningStore learning, {
  required bool reused,
}) async {
  _sameBase(record, base);
  for (final field in ['materialId', 'sourceVersionId', 'candidateId']) {
    if (record[field] is! String ||
        !RegExp(r'^[0-9a-f]{32}$').hasMatch(record[field] as String)) {
      _fail(ClientN3AndroidScopeError.corrupt);
    }
  }
  final source = await materials.readVersion(
    record['sourceVersionId'] as String,
  );
  final projection = await learning.readCandidateNarration(
        record['candidateId'] as String,
      ),
      c = projection.candidate;
  if (source.materialId != record['materialId'] ||
      source.versionNumber != 1 ||
      source.title != 'Android N3 original synthetic validation' ||
      source.text != n3AndroidOriginalChinese ||
      _sha(utf8.encode(source.text)) != record['sourceTextSha256'] ||
      c.ownerId != materials.trustedOwnerId ||
      c.materialId != source.materialId ||
      c.materialVersionId != source.versionId ||
      c.sourceTextSha256 != record['sourceTextSha256'] ||
      projection.scope.scopeId != record['learningScopeId'] ||
      c.submission.integrationId != _integration ||
      c.submission.deliveryId != record['deliveryId'] ||
      c.submission.transport != CandidateTransport.controlledTest ||
      c.declaration.preparation != _declaration.preparation ||
      c.declaration.notes != _declaration.notes ||
      c.declaration.provider != null ||
      c.declaration.model != null ||
      c.declaration.modelVersion != null ||
      c.originalSentences.length != 1 ||
      c.originalSentences.single.english != n3AndroidProvidedEnglish ||
      c.originalSentences.single.translation != n3AndroidOriginalChinese) {
    _fail(ClientN3AndroidScopeError.corrupt);
  }
  // Saved edits, rejection, or an explicit text-only confirmation are valid user
  // actions. Verify any historical version link; never reset the candidate.
  if (c.state == LearningCandidateState.confirmed) {
    final id = projection.confirmedVersionId;
    if (id == null) _fail(ClientN3AndroidScopeError.corrupt);
    final version = await learning.readVersion(id);
    if (version.binding.ownerId != c.ownerId ||
        version.binding.materialId != source.materialId ||
        version.binding.materialVersionId != source.versionId ||
        version.textProvenance.external?.candidateId != c.candidateId) {
      _fail(ClientN3AndroidScopeError.corrupt);
    }
  }
  _storeGate(materials, learning);
  return ClientN3AndroidBootstrapReceipt(
    scope: record['scope'] as String,
    ownerId: record['ownerId'] as String,
    learningScopeId: record['learningScopeId'] as String,
    materialId: source.materialId,
    sourceVersionId: source.versionId,
    candidateId: c.candidateId,
    reused: reused,
  );
}

Future<ClientN3AndroidBootstrapReceipt> _prepare(
  ClientN3AndroidScope scope,
  Directory root,
  FileMaterialStore materials,
  FileLearningStore learning,
  bool fresh,
) async {
  _storeGate(materials, learning);
  if (await FileSystemEntity.type(root.path, followLinks: false) !=
      FileSystemEntityType.directory) {
    _fail(ClientN3AndroidScopeError.profileMismatch);
  }
  final admission = File('${root.path}/$n3AndroidBootstrapAdmission'),
      recordFile = File('${root.path}/$n3AndroidBootstrapRecord'),
      next = File('${root.path}/$n3AndroidBootstrapRecord.next');
  final recordType = await FileSystemEntity.type(
        recordFile.path,
        followLinks: false,
      ),
      admissionType = await FileSystemEntity.type(
        admission.path,
        followLinks: false,
      );
  if (await FileSystemEntity.type(next.path, followLinks: false) !=
      FileSystemEntityType.notFound) {
    _fail(ClientN3AndroidScopeError.incomplete);
  }
  final base = _base(scope, materials, learning);
  if (recordType != FileSystemEntityType.notFound) {
    if (admissionType == FileSystemEntityType.notFound) {
      _fail(ClientN3AndroidScopeError.incomplete);
    }
    _sameBase(await _read(admission, _baseFields), base);
    return _verify(
      await _read(recordFile, {
        ..._baseFields,
        'materialId',
        'sourceVersionId',
        'candidateId',
      }),
      base,
      materials,
      learning,
      reused: true,
    );
  }
  if (!fresh || admissionType != FileSystemEntityType.notFound) {
    _fail(ClientN3AndroidScopeError.incomplete);
  }
  if (materials.recoveryReport.status != RecoveryStatus.initialized ||
      learning.recoveryReport.status != LearningRecoveryStatus.initialized ||
      (await materials.listDrafts()).isNotEmpty ||
      (await learning.listCandidates()).isNotEmpty ||
      (await learning.listVersions()).isNotEmpty) {
    _fail(ClientN3AndroidScopeError.existingProfile);
  }
  await admission.create(exclusive: true);
  await admission.writeAsString(_encode(base), flush: true);
  _sameBase(await _read(admission, _baseFields), base);
  final draft = await materials.createDraft(
    title: 'Android N3 original synthetic validation',
    text: n3AndroidOriginalChinese,
  );
  final source = await materials.confirmVersion(
    materialId: draft.materialId,
    expectedRevision: draft.revision,
  );
  final delivered = await learning.receiveCandidate(
    sender: const CandidateSender(
      integrationId: _integration,
      transport: CandidateTransport.controlledTest,
    ),
    input: LearningCandidateInput(
      materialId: source.materialId,
      materialVersionId: source.versionId,
      sourceTextSha256: base['sourceTextSha256'] as String,
      deliveryId: base['deliveryId'] as String,
      sentences: const [
        LearningSentenceInput(
          english: n3AndroidProvidedEnglish,
          translation: n3AndroidOriginalChinese,
        ),
      ],
      declaration: _declaration,
    ),
  );
  final record = {
    ...base,
    'materialId': source.materialId,
    'sourceVersionId': source.versionId,
    'candidateId': delivered.candidateId,
  };
  final receipt = await _verify(
    record,
    base,
    materials,
    learning,
    reused: false,
  );
  if ((await learning.listVersions()).isNotEmpty) {
    _fail(ClientN3AndroidScopeError.corrupt);
  }
  await next.create(exclusive: true);
  await next.writeAsString(_encode(record), flush: true);
  await _verify(
    await _read(next, {
      ..._baseFields,
      'materialId',
      'sourceVersionId',
      'candidateId',
    }),
    base,
    materials,
    learning,
    reused: false,
  );
  if (await FileSystemEntity.type(recordFile.path, followLinks: false) !=
      FileSystemEntityType.notFound) {
    _fail(ClientN3AndroidScopeError.incomplete);
  }
  await next.rename(recordFile.path);
  return receipt;
}
