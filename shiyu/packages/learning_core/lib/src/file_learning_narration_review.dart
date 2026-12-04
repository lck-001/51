part of 'file_learning_store.dart';

final class _StoreNarrationPreviewPermit implements NarrationPreviewPermit {
  _StoreNarrationPreviewPermit({
    required this.issuer,
    required this.scope,
    required this.candidateId,
    required this.candidateRevision,
    required this.resultDigest,
    required this.stamp,
    required this.artifact,
    required this.materialId,
    required this.sourceVersionId,
    required this.sourceTextSha256,
    required this.frameCount,
    required Iterable<NarrationFrameRange> timings,
  }) : timings = List<NarrationFrameRange>.unmodifiable(timings);
  final FileLearningStore issuer;
  @override
  final NarrationScope scope;
  @override
  final String candidateId, resultDigest;
  @override
  final int candidateRevision;
  final String stamp, materialId, sourceVersionId, sourceTextSha256;
  final ArtifactRef artifact;
  final int frameCount;
  final List<NarrationFrameRange> timings;
}

extension _FileLearningNarrationReview on FileLearningStore {
  Future<T> _admittedNarrationRead<T>(Future<T> Function() body) {
    final life = this._admitNarration();
    return () async {
      try {
        return await body();
      } finally {
        life.complete();
      }
    }();
  }

  CandidateNarrationProjection _candidateNarrationProjection(String id) {
    _writable();
    final c = this._candidateRecord(id),
        choice = c['narrationChoice'] as Map?,
        selection = c['mediaSelection'] as Map?;
    final mode =
        selection?['mode'] as String? ??
        (c.containsKey('originalMedia') ? 'externalB2' : null);
    final selected = mode == null
        ? null
        : NarrationReviewSelection.values.byName(mode);
    final operationId = mode == 'localOsTts'
        ? selection!['operationId']
        : choice?['lastOperationId'];
    final op = operationId == null
        ? null
        : this._narrationRecord(operationId as String);
    final rawBinding = c['narrationBinding'] as Map?;
    final binding = op != null && rawBinding?['operationId'] == op['id']
        ? rawBinding
        : null;
    NarrationConfirmationKind? kind;
    NarrationReceipt? receipt;
    final versionId = c['confirmedLearningVersionId'] as String?;
    if (c['state'] == 'confirmed') {
      final version = _record(versionId!);
      Map? ack;
      if (c.containsKey('narrationReadyConfirmationRef')) {
        if (!this._readyConfirmationProven(c, version, _data))
          _fail(LearningErrorCode.corruptStore);
        kind = NarrationConfirmationKind.ready;
        ack =
            (_data['narrationReadyConfirmations']
                    as Map)[c['narrationReadyConfirmationRef']]
                as Map;
      } else if (c.containsKey('narrationTextOnlyConfirmationRef')) {
        if (!this._textOnlyConfirmationProven(c, version, _data))
          _fail(LearningErrorCode.corruptStore);
        kind = NarrationConfirmationKind.textOnly;
        ack =
            (_data['narrationTextOnlyConfirmations']
                    as Map)[c['narrationTextOnlyConfirmationRef']]
                as Map;
      } else {
        kind = NarrationConfirmationKind.legacy;
      }
      if (ack != null)
        receipt = NarrationReceipt(
          requestId: ack['requestId'] as String,
          payloadDigest: ack['payloadDigest'] as String,
          accepted: true,
          resultDigest: ack['resultDigest'] as String?,
        );
    }
    return CandidateNarrationProjection(
      scope: narrationScope,
      candidate: this._candidateView(c),
      hasDurableLocalChoice: choice != null,
      completedResultReady:
          op != null && this._completedNarrationResultEligible(op),
      hasRunAdmission: op?['runAdmission'] != null,
      selection: selected,
      operation: op == null ? null : this._narrationView(op),
      resultDigest: binding?['resultDigest'] as String?,
      attachedRevision: binding?['attachedRevision'] as int?,
      confirmedVersionId: versionId,
      confirmationKind: kind,
      confirmationReceipt: receipt,
    );
  }

  _StoreNarrationPreviewPermit _ownedNarrationPermit(
    NarrationPreviewPermit permit,
  ) {
    if (permit is! _StoreNarrationPreviewPermit ||
        !identical(permit.issuer, this)) {
      _fail(LearningErrorCode.bindingMismatch);
    }
    return permit as _StoreNarrationPreviewPermit;
  }

  String _narrationPreviewStamp(
    Map<String, dynamic> c,
    Map<String, dynamic> op,
  ) => jsonEncode({
    'scopeId': narrationScopeId,
    'ownerId': trustedOwnerId,
    'candidateId': c['id'],
    'candidateRevision': c['revision'],
    'candidateState': c['state'],
    'materialId': c['materialId'],
    'sourceVersionId': c['materialVersionId'],
    'sourceTextSha256': c['sourceTextSha256'],
    'selection': c['mediaSelection'],
    'binding': c['narrationBinding'],
    'operationId': op['id'],
    'operationRevision': op['revision'],
    'attemptId': op['attemptId'],
    'fence': op['fence'],
    'consentId': op['consentId'],
    'consentEpoch': op['consentEpoch'],
    'englishEpoch': op['englishEpoch'],
    'englishSha256': op['englishSha256'],
    'snapshotSha256': op['snapshotSha256'],
    'voiceConfigSha256': op['voiceConfigSha256'],
  });

  _StoreNarrationPreviewPermit _captureNarrationPreview(
    String id,
    int expected,
    String digest,
  ) {
    _writable();
    if (_narrationRetired) _fail(LearningErrorCode.closed);
    final c = this._candidateRecord(id);
    this._candidateRevision(c, expected);
    final binding = c['narrationBinding'];
    if (binding is! Map<String, dynamic> || binding['resultDigest'] != digest)
      _fail(LearningErrorCode.invalidState);
    final b = binding as Map<String, dynamic>,
        op = this._narrationRecord(b['operationId'] as String);
    if (!this._completedNarrationResultEligible(op))
      _fail(LearningErrorCode.invalidState);
    return _StoreNarrationPreviewPermit(
      issuer: this,
      scope: narrationScope,
      candidateId: id,
      candidateRevision: expected,
      resultDigest: digest,
      stamp: _narrationPreviewStamp(c, op),
      artifact: _artifact(b['audioRef'] as Map<String, dynamic>),
      materialId: c['materialId'] as String,
      sourceVersionId: c['materialVersionId'] as String,
      sourceTextSha256: c['sourceTextSha256'] as String,
      frameCount: b['frameCount'] as int,
      timings: (b['timings'] as List).map(
        (raw) => NarrationFrameRange(
          index: raw['index'] as int,
          startFrame: raw['startFrame'] as int,
          endFrame: raw['endFrame'] as int,
        ),
      ),
    );
  }

  bool _narrationPermitCurrent(_StoreNarrationPreviewPermit permit) {
    _writable();
    if (_narrationRetired || _closed) return false;
    final c = this._candidateRecord(permit.candidateId),
        binding = c['narrationBinding'] as Map?;
    if (c['revision'] != permit.candidateRevision ||
        binding?['resultDigest'] != permit.resultDigest)
      return false;
    final id = binding?['operationId'];
    if (id is! String) return false;
    final op = this._narrationRecord(id);
    return this._completedNarrationResultEligible(op) &&
        _narrationPreviewStamp(c, op) == permit.stamp;
  }

  Future<Uint8List> _readNarrationPreviewBytes(
    _StoreNarrationPreviewPermit permit,
  ) async {
    await this._candidateSource(
      permit.materialId,
      permit.sourceVersionId,
      permit.sourceTextSha256,
    );
    final bytes = await _materials.readArtifact(permit.artifact);
    if (permit.artifact.ownerId != trustedOwnerId ||
        bytes.length != permit.artifact.byteLength ||
        _hash(bytes) != permit.artifact.sha256 ||
        this._verifyNarrationWave(bytes) != permit.frameCount) {
      _fail(LearningErrorCode.bindingMismatch);
    }
    return bytes;
  }

  Future<NarrationPreviewPermit> _prepareNarrationPreview(
    String id,
    int expected,
    String digest,
  ) {
    if (_closed || _narrationRetired)
      return Future.error(
        const LearningStoreException(LearningErrorCode.closed),
      );
    _checkId(id);
    if (expected < 1 || !FileLearningStore._hashes.hasMatch(digest))
      _fail(LearningErrorCode.invalidInput);
    return _admittedNarrationRead(() async {
      final permit = await _run(
        () async => _captureNarrationPreview(id, expected, digest),
      );
      await _readNarrationPreviewBytes(permit);
      await _run(() async {
        if (!_narrationPermitCurrent(permit))
          _fail(LearningErrorCode.revisionConflict);
      });
      return permit;
    });
  }

  Future<NarrationPreviewAudio> _readNarrationPreview(
    NarrationPreviewPermit value,
  ) {
    final permit = _ownedNarrationPermit(value);
    if (_closed || _narrationRetired)
      return Future.error(
        const LearningStoreException(LearningErrorCode.closed),
      );
    return _admittedNarrationRead(() async {
      await _run(() async {
        if (!_narrationPermitCurrent(permit))
          _fail(LearningErrorCode.revisionConflict);
      });
      final bytes = await _readNarrationPreviewBytes(permit);
      await _run(() async {
        if (!_narrationPermitCurrent(permit))
          _fail(LearningErrorCode.revisionConflict);
      });
      return NarrationPreviewAudio(
        permit: permit,
        wavBytes: bytes,
        audioSha256: permit.artifact.sha256,
        frameCount: permit.frameCount,
        timings: permit.timings,
      );
    });
  }
}
