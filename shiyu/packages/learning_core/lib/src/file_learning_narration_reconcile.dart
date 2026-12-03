part of 'file_learning_store.dart';

final class _NarrationClosePermit implements NarrationClosePermit {
  _NarrationClosePermit(
    this.issuer,
    this.sequence,
    this.generation, [
    this.failureIntent,
  ]);
  final FileLearningStore issuer;
  final int sequence, generation;
  final NarrationFailureCloseIntent? failureIntent;
  bool used = false;
}

final class _NarrationStoreCloseReceipt implements NarrationStoreCloseReceipt {
  _NarrationStoreCloseReceipt(
    this.issuer,
    this.permit,
    this.sequence,
    this.generation,
    this.report,
  );
  final FileLearningStore issuer;
  final _NarrationClosePermit permit;
  final int sequence, generation;
  @override
  final NarrationDrainReport report;
  @override
  bool get semanticReconciled => permit.failureIntent == null;
}

extension _FileLearningNotStartedReconcile on FileLearningStore {
  Future<NarrationClosePermit> _prepareNarrationClose() => _run(() async {
    _writable();
    if (_closeFuture != null ||
        !this._notStartedDrainReport().coreDrainSettled ||
        this._notStartedDrainReport().unresolvedOperations.isNotEmpty)
      _fail(LearningErrorCode.invalidState);
    return _NarrationClosePermit(
      this,
      _data['sequence'] as int,
      _queueGeneration,
    );
  });
  Future<NarrationClosePermit> _prepareNarrationFailureClose(
    NarrationFailureCloseIntent intent,
  ) => _run(() async {
    _writable();
    final report = this._notStartedDrainReport();
    if (_closeFuture != null ||
        !report.coreDrainSettled ||
        report.unresolvedOperations.length != 1 ||
        report.unresolvedOperations.single != intent.operationId)
      _fail(LearningErrorCode.invalidState);
    await _verifiedNotStartedProposal(
      intent.operationId,
      intent.expectedOperationRevision,
      intent.expectedCurrentFence,
      intent.evidence,
    );
    return _NarrationClosePermit(
      this,
      _data['sequence'] as int,
      _queueGeneration,
      intent,
    );
  });
  Future<NarrationStoreCloseReceipt> _closeWithNarrationReport(
    NarrationClosePermit raw,
  ) {
    if (raw is! _NarrationClosePermit || !identical(raw.issuer, this))
      return Future.error(
        const LearningStoreException(LearningErrorCode.bindingMismatch),
      );
    final existing = _settledCloseReceipt;
    if (existing != null) {
      if (identical(existing.permit, raw) &&
          isNarrationCloseReceiptCurrent(existing))
        return Future.value(existing);
      return Future.error(
        const LearningStoreException(LearningErrorCode.closed),
      );
    }
    return _run(() async {
      _writable();
      if (_closeFuture != null ||
          raw.used ||
          raw.sequence != _data['sequence'] ||
          raw.generation + 1 != _queueGeneration)
        _fail(LearningErrorCode.revisionConflict);
      final report = this._notStartedDrainReport();
      if (!report.coreDrainSettled) _fail(LearningErrorCode.invalidState);
      final failure = raw.failureIntent;
      if (failure == null) {
        if (report.unresolvedOperations.isNotEmpty)
          _fail(LearningErrorCode.invalidState);
      } else {
        if (report.unresolvedOperations.length != 1 ||
            report.unresolvedOperations.single != failure.operationId)
          _fail(LearningErrorCode.invalidState);
        await _verifiedNotStartedProposal(
          failure.operationId,
          failure.expectedOperationRevision,
          failure.expectedCurrentFence,
          failure.evidence,
        );
      }
      raw.used = true;
      final receipt = _NarrationStoreCloseReceipt(
        this,
        raw,
        _data['sequence'] as int,
        _queueGeneration,
        report,
      );
      _active = null;
      _closed = true;
      _settledCloseReceipt = receipt;
      return receipt;
    });
  }

  bool _notStartedRecordProven(Map value, Map op, Map terminal) {
    bool keys(Map row, Set<String> expected) =>
        row.length == expected.length && row.keys.every(expected.contains);
    if (!keys(terminal, {
          'kind',
          'version',
          'dispatchBinding',
          'dispatchBindingSha256',
          'requestSha256',
          'brokerSourceSha256',
          'ownerContextSha256',
          'proofSha256',
          'sealed',
          'nativeEntered',
          'requestSettled',
          'writersAdmitted',
          'transportSettled',
          'reconciledFrom',
        }) ||
        terminal['kind'] != 'notStarted' ||
        terminal['version'] is! int ||
        terminal['version'] != 1 ||
        terminal['sealed'] != true ||
        terminal['nativeEntered'] != false ||
        terminal['requestSettled'] != true ||
        terminal['writersAdmitted'] != false ||
        terminal['transportSettled'] != true ||
        op['state'] != 'cancelled' ||
        op['activeConsent'] != false)
      return false;
    for (final key in [
      'dispatchBindingSha256',
      'requestSha256',
      'brokerSourceSha256',
      'ownerContextSha256',
      'proofSha256',
    ]) {
      if (terminal[key] is! String ||
          !FileLearningStore._hashes.hasMatch(terminal[key] as String))
        return false;
    }
    final b = terminal['dispatchBinding'], prior = terminal['reconciledFrom'];
    if (b is! Map<String, dynamic> ||
        !keys(b, {
          'scopeId',
          'ownerId',
          'operationId',
          'operationRevision',
          'runId',
          'attemptId',
          'fence',
          'consentId',
          'consentEpoch',
          'materialId',
          'sourceVersionId',
          'sourceTextSha256',
          'candidateId',
          'inputRevision',
          'englishEpoch',
          'snapshotSha256',
          'englishSha256',
          'voiceConfigSha256',
          'workerBuildSha256',
        }) ||
        prior is! Map ||
        !keys(prior, {
          'state',
          'reasonCode',
          'revision',
          'fence',
          'activeConsent',
        }) ||
        prior['state'] != 'unknown' ||
        prior['reasonCode'] != 'worker_or_result_unconfirmed' ||
        prior['activeConsent'] != false ||
        prior['revision'] is! int ||
        prior['revision'] + 1 != op['revision'] ||
        prior['fence'] is! int ||
        prior['fence'] != op['fence'])
      return false;
    if (b['scopeId'] != value['scopeId'] ||
        b['ownerId'] != value['ownerId'] ||
        b['operationId'] != op['id'] ||
        b['runId'] != (op['runAdmission'] as Map?)?['runId'] ||
        b['operationRevision'] is! int ||
        b['operationRevision'] < 1 ||
        b['operationRevision'] >= op['revision'] ||
        b['fence'] is! int ||
        b['fence'] < 1 ||
        b['fence'] >= op['fence'])
      return false;
    for (final key in [
      'attemptId',
      'consentId',
      'consentEpoch',
      'materialId',
      'sourceVersionId',
      'sourceTextSha256',
      'candidateId',
      'inputRevision',
      'englishEpoch',
      'snapshotSha256',
      'englishSha256',
    ]) {
      if (b[key] != op[key]) return false;
    }
    final voice = NarrationCodec.decode(
      NarrationPayloadKind.voiceConfig,
      op['voiceConfig'],
    ) as NarrationVoiceConfig;
    return b['voiceConfigSha256'] == voice.voiceConfigSha256 &&
        b['workerBuildSha256'] == voice.helperBuildSha256 &&
        NarrationNotStartedEvidence.bindingDigest(b) ==
            terminal['dispatchBindingSha256'];
  }

  Future<Map<String, dynamic>> _verifiedNotStartedProposal(
    String id,
    int expected,
    int fence,
    NarrationNotStartedEvidence evidence, {
    _OwnedNarrationRecoveryPermit? recovery,
  }) async {
    if (recovery == null) {
      _writable();
    } else {
      this._requireRestrictedPermit(recovery);
    }

    final verifier = _notStartedVerifier;
    if (verifier == null) _fail(LearningErrorCode.invalidState);
    final old = recovery == null
        ? this._narrationRecord(id)
        : this._restrictedNarrationRecord(id, recovery);
    if (old['revision'] != expected || old['fence'] != fence)
      _fail(LearningErrorCode.revisionConflict);
    if (old['state'] != 'unknown' ||
        old['reasonCode'] != 'worker_or_result_unconfirmed' ||
        old['activeConsent'] != false ||
        _activeNarrationWorker == id ||
        _narrationMaterialInFlight.contains(id) ||
        _narrationUnknownOutputs.containsKey(id) ||
        old['terminalEvidence'] != null ||
        (old['runAdmission'] as Map?)?['runId'] != evidence.input.runId ||
        (_data['narrationResultIntents'] as Map).containsKey(id) ||
        (_data['narrationResultReceipts'] as Map).containsKey(id))
      _fail(LearningErrorCode.invalidState);
    // Verify while this Store queue owns the CAS. The installed original-owner
    // verifier retains its immutable proof/pins until this Future completes.
    await verifier!.verify(evidence);
    final next = _copy(),
        op = (next['narrationOperations'] as Map)[id] as Map<String, dynamic>;
    op['terminalEvidence'] = {
      ...evidence.toRecord(),
      'reconciledFrom': {
        'state': old['state'],
        'reasonCode': old['reasonCode'],
        'revision': old['revision'],
        'fence': old['fence'],
        'activeConsent': old['activeConsent'],
      },
    };
    op['state'] = 'cancelled';
    op['revision'] = expected + 1;
    // Fence and consent are NEVER restored, even though input had fence=1.
    op['reasonCode'] = 'not_started_verified_after_owner_seal';
    if (!_notStartedRecordProven(next, op, op['terminalEvidence'] as Map))
      _fail(LearningErrorCode.bindingMismatch);
    return next;
  }

  Future<NarrationOperationView> _reconcileNarrationNotStarted(
    String id,
    int expected,
    int fence,
    NarrationNotStartedEvidence evidence,
  ) => _run(() async {
    final next = await _verifiedNotStartedProposal(
      id,
      expected,
      fence,
      evidence,
    );
    await _commit(next);
    return this._narrationView(this._narrationRecord(id));
  });

  NarrationDrainReport _notStartedDrainReport() {
    final unresolved = <String>[];
    for (final raw in _narrationOperations.values) {
      final op = raw as Map<String, dynamic>, t = op['terminalEvidence'];
      final nonstart = t is Map && _notStartedRecordProven(_data, op, t);
      final exited =
          t is Map &&
          t['kind'] == null &&
          t['runId'] == (op['runAdmission'] as Map?)?['runId'] &&
          [
            'processExited',
            'stdoutEof',
            'stderrEof',
            'outputClosed',
            'writersSettled',
          ].every((k) => t[k] == true);
      if (!nonstart &&
          !exited &&
          ({
                'preparing',
                'queued',
                'running',
                'resultPrepared',
                'unknown',
                'cancelRequested',
              }.contains(op['state']) ||
              op['runAdmission'] != null))
        unresolved.add(op['id'] as String);
    }
    return NarrationDrainReport(
      quiescent:
          _narrationAdmitted.isEmpty &&
          _narrationMaterialInFlight.isEmpty &&
          _narrationUnknownOutputs.isEmpty &&
          _activeNarrationWorker == null &&
          _hold == null &&
          !_writeBlocked,
      admissionSealed: _narrationRetired,
      pendingLifetimes: _narrationAdmitted.length,
      unresolvedOperations: unresolved,
      historicalErrors: _narrationBackgroundErrors,
    );
  }
}
