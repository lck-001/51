part of 'file_learning_store.dart';

final class _OwnedNarrationRecoveryPermit {
  _OwnedNarrationRecoveryPermit(this.owner, this.sequence, this.holdSha256);
  final _RestrictedNarrationRecovery owner;
  final int sequence;
  final String holdSha256;
  int? queueGeneration;
  bool commitEntered = false;
}

Future<NarrationRestrictedRecovery> _openRestrictedNarrationRecovery(
  Directory root,
  MaterialStore materials,
  NarrationRestrictedRecoveryAuthority _authorityOwner,
  NarrationNotStartedVerifier verifier,
  NarrationRecoveryTarget _target,
) async {
  final _store = FileLearningStore._(
    root.absolute,
    materials,
    const UnavailableNarrationResourceGate(),
    null,
    verifier,
  );
  final handle = _RestrictedNarrationRecovery(_store, _authorityOwner, _target);
  _authorityOwner.retainRecovery(handle); // Before the first owned read/create.
  try {
    await handle._open();
    return handle;
  } catch (e, s) {
    handle._errors.add(AsyncError(e, s));
    throw NarrationRestrictedRecoveryOpenFailure(e, s, handle);
  }
}

final class _RestrictedNarrationRecovery
    implements NarrationRestrictedRecovery {
  _RestrictedNarrationRecovery(this._store, this._authorityOwner, this._target);
  final FileLearningStore _store;
  final NarrationRestrictedRecoveryAuthority _authorityOwner;
  final NarrationRecoveryTarget _target;
  final List<AsyncError> _errors = [];
  _OwnedNarrationRecoveryPermit? _permit;
  NarrationOwnedRecoveryHold? _pin;
  Map<String, dynamic>? _originalPrimary;
  String? _primarySha, _backupSha, _markerSha;
  bool _ready = false,
      _attemptEntered = false,
      _durableCommit = false,
      _holdRemoved = false,
      _deletionEntered = false,
      _pinCloseEntered = false,
      _pinClosed = false,
      _closed = false,
      _uncertain = false;
  Future<NarrationRestrictedRecoveryClose>? _closing;
  NarrationRestrictedRecoveryClose? _knownCloseReceipt;
  Future<void> _checkAuthority() async {
    if (_authorityOwner.ownerBindingSha256 != _target.ownerBindingSha256 ||
        _store.trustedOwnerId != _target.scope.ownerId)
      _store._fail(LearningErrorCode.ownerMismatch);
    await _authorityOwner.verifyExclusiveG1(
      learningRoot: _store._root.path,
      ownerId: _store.trustedOwnerId,
    );
  }

  Future<void> _open() async {
    await _checkAuthority();
    if (await FileSystemEntity.type(_store._root.path, followLinks: false) !=
        FileSystemEntityType.directory)
      _store._fail(LearningErrorCode.recoveryHold);
    _store._partition = Directory(
      '${_store._root.path}/${_store._hash(utf8.encode('learning-owner:${_store.trustedOwnerId}'))}',
    );
    if (await FileSystemEntity.type(
          _store._partition.path,
          followLinks: false,
        ) !=
        FileSystemEntityType.directory)
      _store._fail(LearningErrorCode.recoveryHold);
    // No ordinary _load: it could perform migration/recovery/fallback writes.
    // This narrow loader requires an intact, existing schema5 pair only.
    final entries = await _store._partition.list(followLinks: false).toList();
    if (entries.length > 64) _store._fail(LearningErrorCode.recoveryHold);
    for (final entry in entries) {
      final name = entry.uri.pathSegments.last;
      if (name.endsWith('.next') ||
          name.startsWith('learning.recovery.hold') ||
          await FileSystemEntity.type(entry.path, followLinks: false) !=
              FileSystemEntityType.file)
        _store._fail(LearningErrorCode.recoveryHold);
    }
    final marker = _store._file('store.marker'),
        primary = _store._file('learning.json'),
        backup = _store._file('learning.bak');
    if (!await _store._regular(marker) ||
        await marker.readAsString() != 'learning_core:5')
      _store._fail(LearningErrorCode.recoveryHold);
    final p = await _store._snapshot(primary),
        b = await _store._snapshot(backup);
    if (p == null ||
        b == null ||
        _store._snapshotSchemas[primary.path] != 5 ||
        _store._snapshotSchemas[backup.path] != 5 ||
        p['scopeId'] != _target.scope.scopeId ||
        b['scopeId'] != p['scopeId'] ||
        p['sequence'] < b['sequence'] ||
        p['sequence'] - b['sequence'] > 1 ||
        (p['sequence'] == b['sequence'] && jsonEncode(p) != jsonEncode(b)))
      _store._fail(LearningErrorCode.recoveryHold);
    _store._data = p!;
    _store._narrationRetired = true;
    _store._report = LearningRecoveryReport(LearningRecoveryStatus.degraded, [
      'restricted_narration_recovery',
    ]);
    final unresolved = <String>[];
    for (final entry in _store._narrationOperations.entries) {
      final op = entry.value as Map;
      if ({
            'preparing',
            'queued',
            'running',
            'resultPrepared',
            'unknown',
            'cancelRequested',
          }.contains(op['state']) ||
          (op['runAdmission'] != null && op['terminalEvidence'] == null))
        unresolved.add(entry.key);
    }
    if (unresolved.length != 1 || unresolved.single != _target.operationId)
      _store._fail(LearningErrorCode.recoveryHold);
    for (final map in ['narrationSnapshotIntents', 'narrationResultIntents']) {
      if ((p![map] as Map).values.any(
        (raw) => (raw as Map)['phase'] == 'prepared',
      ))
        _store._fail(LearningErrorCode.recoveryHold);
    }
    final op = _store._narrationOperations[_target.operationId] as Map;
    if (op['state'] != 'unknown' ||
        op['reasonCode'] != 'worker_or_result_unconfirmed' ||
        op['activeConsent'] != false ||
        op['revision'] != _target.expectedRevision ||
        op['fence'] != _target.expectedCurrentFence ||
        (op['runAdmission'] as Map?)?['runId'] != _target.runId ||
        op['terminalEvidence'] != null)
      _store._fail(LearningErrorCode.bindingMismatch);
    final materialReport = _store._materials.recoveryReport;
    if ({
          RecoveryStatus.unrecoverable,
          RecoveryStatus.recoveredFromBackup,
        }.contains(materialReport.status) ||
        materialReport.issues.any(
          (issue) => issue.kind == RecoveryIssueKind.registrationHold,
        ))
      _store._fail(LearningErrorCode.recoveryHold);
    await _store._candidateSource(
      op['materialId'] as String,
      op['sourceVersionId'] as String,
      op['sourceTextSha256'] as String,
    );
    _originalPrimary = jsonDecode(jsonEncode(p)) as Map<String, dynamic>;
    _primarySha = _store._hash(await primary.readAsBytes());
    _backupSha = _store._hash(await backup.readAsBytes());
    _markerSha = _store._hash(await marker.readAsBytes());
    await _checkAuthority();
    final bytes = Uint8List.fromList(
      utf8.encode(jsonEncode({'schema': 1, 'reason': 'authority_unavailable'})),
    );
    // CREATE_NEW, never adopt or overwrite a preexisting or same-named hold.
    _pin = await _authorityOwner.createDerivedHold(
      path: _store._file('learning.recovery.hold').path,
      bytes: bytes,
    );
    final holdSha = _store._hash(bytes);
    await _pin!.verifyOriginal(expectedSha256: holdSha);

    _store._hold = 'authority_unavailable';
    _permit = _OwnedNarrationRecoveryPermit(
      this,
      p!['sequence'] as int,
      holdSha,
    );
    _ready = true;
    await _checkUnchanged();
  }

  Future<void> _checkUnchanged() async {
    await _checkAuthority();
    final p = _permit;
    if (p == null || _pin == null || !_ready || _closed || _uncertain)
      _store._fail(LearningErrorCode.recoveryHold);
    await _pin!.verifyOriginal(expectedSha256: p!.holdSha256);
    await for (final entry in _store._partition.list(followLinks: false)) {
      if (entry.uri.pathSegments.last.endsWith('.next'))
        _store._fail(LearningErrorCode.recoveryHold);
    }
    if (_store._hash(await _store._file('learning.json').readAsBytes()) !=
            _primarySha ||
        _store._hash(await _store._file('learning.bak').readAsBytes()) !=
            _backupSha ||
        _store._hash(await _store._file('store.marker').readAsBytes()) !=
            _markerSha)
      _store._fail(LearningErrorCode.revisionConflict);
  }

  NarrationRecoveryOperationView _view() {
    final op = _store._narrationOperations[_target.operationId] as Map;
    return NarrationRecoveryOperationView(
      operationId: _target.operationId,
      runId: (op['runAdmission'] as Map)['runId'] as String,
      revision: op['revision'] as int,
      fence: op['fence'] as int,
      state: NarrationOperationState.values.byName(op['state'] as String),
      logicalHoldRetained: !_holdRemoved,
      durableCommit: _durableCommit,
      uncertainIO: _uncertain,
    );
  }

  @override
  Future<NarrationRecoveryOperationView> read() => _store._run(() async {
    if (!_ready || _closed) _store._fail(LearningErrorCode.closed);
    await _checkAuthority();
    if (!_durableCommit && !_uncertain) await _checkUnchanged();
    return _view();
  });
  @override
  Future<NarrationRestrictedRecoveryResult> reconcile(
    NarrationNotStartedEvidence evidence,
  ) => _store._run(() async {
    if (!_ready || _closed || _attemptEntered)
      _store._fail(LearningErrorCode.revisionConflict);
    _attemptEntered = true;
    final p = _permit!;
    p.queueGeneration = _store._queueGeneration;
    try {
      await _checkUnchanged();
      if (evidence.input.operationId != _target.operationId ||
          evidence.input.runId != _target.runId ||
          evidence.requestSha256 != _target.requestSha256)
        _store._fail(LearningErrorCode.bindingMismatch);
      final next = await _store._verifiedNotStartedProposal(
        _target.operationId,
        _target.expectedRevision,
        _target.expectedCurrentFence,
        evidence,
        recovery: p,
      );
      await _checkUnchanged();
      await _store._commit(next, recovery: p);
      _durableCommit = true;
      // No hold removal until both same-_authorityOwner snapshots are read back.
      final primary = await _store._snapshot(_store._file('learning.json'));
      final backup = await _store._snapshot(_store._file('learning.bak'));
      if (primary == null ||
          backup == null ||
          primary['sequence'] != p.sequence + 1 ||
          jsonEncode(primary) != jsonEncode(_store._data) ||
          jsonEncode(backup) != jsonEncode(_originalPrimary))
        _store._fail(LearningErrorCode.writeFailed);
      await _checkAuthority();
      await _pin!.verifyOriginal(expectedSha256: p!.holdSha256);
      _deletionEntered = true;
      await _pin!.removeOriginal();
      // removeOriginal is an original-handle disposition+known-close protocol;
      // a pathname absence probe cannot prove it completed.
      _pinCloseEntered = true;
      await _pin!.closeKnown();
      _pinClosed = true;
      _store._hold = null;
      _holdRemoved = true;
      _store._report = LearningRecoveryReport(LearningRecoveryStatus.degraded, [
        'restricted_not_started_reconciled',
      ]);
      return NarrationRestrictedRecoveryResult(
        operation: _view(),
        holdRemoved: true,
      );
    } catch (e, s) {
      _errors.add(AsyncError(e, s));
      if (p.commitEntered || _deletionEntered || _pinCloseEntered)
        _uncertain = true;
      rethrow;
    }
  });
  @override
  Future<NarrationRestrictedRecoveryClose> close() {
    if (_closing != null) return _closing!;
    return _closing = _store._run(() async {
      // Unknown mutation/removal/close retains original handle and _authorityOwner.
      if (_uncertain) _store._fail(LearningErrorCode.recoveryHold);
      if (_pin != null && !_pinClosed) {
        _pinCloseEntered = true;
        try {
          await _pin!.closeKnown();
          _pinClosed = true;
        } catch (e, s) {
          _uncertain = true;
          _errors.add(AsyncError(e, s));
          rethrow;
        }
      }
      _closed = true;
      _store._closed = true;
      final receipt = NarrationRestrictedRecoveryClose(
        holdReleaseConfirmed: _holdRemoved,
        durableCommit: _durableCommit,
      );
      _knownCloseReceipt = receipt;
      final observer = _authorityOwner;
      if (observer is NarrationRecoveryCloseObserver)
        (observer as NarrationRecoveryCloseObserver).acknowledgeClosed(
          this,
          receipt,
        );
      return receipt;
    });
  }
}

extension _RestrictedNarrationRecoveryInternals on FileLearningStore {
  void _requireRestrictedPermit(
    _OwnedNarrationRecoveryPermit p, {
    bool commit = false,
  }) {
    final h = p.owner;
    if (!identical(h._store, this) ||
        !identical(h._permit, p) ||
        !h._ready ||
        h._closed ||
        h._uncertain ||
        _closed ||
        _writeBlocked ||
        _hold != 'authority_unavailable' ||
        p.sequence != _data['sequence'] ||
        p.queueGeneration != _queueGeneration ||
        p.commitEntered)
      _fail(LearningErrorCode.recoveryHold);
    if (commit) p.commitEntered = true;
  }

  Map<String, dynamic> _restrictedNarrationRecord(
    String id,
    _OwnedNarrationRecoveryPermit p,
  ) {
    _requireRestrictedPermit(p);
    _checkId(id);
    if (id != p.owner._target.operationId)
      _fail(LearningErrorCode.bindingMismatch);
    final raw = _narrationOperations[id];
    if (raw is! Map<String, dynamic>) _fail(LearningErrorCode.notFound);
    return raw as Map<String, dynamic>;
  }
}
