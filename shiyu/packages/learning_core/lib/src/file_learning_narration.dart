part of 'file_learning_store.dart';

/// Narration metadata belongs to the same authority, queue and atomic snapshot.
extension _FileLearningNarration on FileLearningStore {
  static const _narrationMaps = {
    'narrationOperations',
    'narrationRequests',
    'narrationConsents',
    'narrationSnapshotIntents',
    'narrationTextOnlyConfirmations',
  };

  Map<String, dynamic> get _narrationOperations =>
      (_data['narrationOperations'] as Map<String, dynamic>?) ??
      <String, dynamic>{};
  Map<String, dynamic> _narrationRecord(String id) {
    _checkId(id);
    narrationScopeId; // A hold or missing identity is never invented on read.
    final record = _narrationOperations[id];
    if (record is! Map<String, dynamic>) _fail(LearningErrorCode.notFound);
    return record as Map<String, dynamic>;
  }

  NarrationOperationView _narrationView(Map<String, dynamic> op) {
    final result =
        (_data['narrationResultReceipts'] as Map?)?[op['id']] as Map?;
    final terminal = op['terminalEvidence'] as Map?;
    final candidate =
        (_data['candidates'] as Map<String, dynamic>)[op['candidateId']];
    final consent =
        (_data['narrationConsents'] as Map<String, dynamic>)[op['consentId']];
    final applicable =
        !_narrationRetired &&
        !_closed &&
        _hold == null &&
        !_narrationFences.contains(op['id']) &&
        {
          'queued',
          'running',
          'resultPrepared',
          'attached',
        }.contains(op['state']) &&
        op['snapshotReady'] == true &&
        op['activeConsent'] == true &&
        consent is Map &&
        consent['active'] == true &&
        consent['epoch'] == op['consentEpoch'] &&
        candidate is Map &&
        candidate['state'] == 'pendingReview' &&
        candidate['englishEpoch'] == op['englishEpoch'] &&
        NarrationCodec.sha256Of(
              NarrationEnglishText(
                _candidateSentenceViews(candidate['sentences'])
                    .map((s) => s.english),
              ),
            ) ==
            op['englishSha256'];
    return NarrationOperationView(
      operationId: op['id'] as String,
      revision: op['revision'] as int,
      state: NarrationOperationState.values.byName(op['state'] as String),
      currentlyApplicable: applicable,
      snapshotReady: op['snapshotReady'] as bool,
      activeConsent: op['activeConsent'] as bool,
      historicalReceipt: NarrationReceipt(
        requestId: op['requestId'] as String,
        payloadDigest: op['payloadDigest'] as String,
        accepted: true,
        resultDigest:
            ((_data['narrationResultReceipts'] as Map?)?[op['id']]
                    as Map?)?['resultDigest']
                as String?,
      ),
      snapshotSha256: op['snapshotSha256'] as String,
      inputRevision: op['inputRevision'] as int,
      englishEpoch: op['englishEpoch'] as int,
      reasonCode: op['reasonCode'] as String?,
      resultReceipt: result == null
          ? null
          : NarrationReceipt(
              requestId: op['requestId'] as String,
              payloadDigest: result['resultDigest'] as String,
              resultDigest: result['resultDigest'] as String,
              accepted: result['status'] == 'attached',
            ),
      workerTerminal:
          terminal != null &&
              terminal['runId'] == (op['runAdmission'] as Map?)?['runId'] &&
              [
                'processExited',
                'stdoutEof',
                'stderrEof',
                'outputClosed',
                'writersSettled',
              ].every((key) => terminal[key] == true)
          ? true
          : null,
    );
  }

  String _narrationRequestKey(String requestId) =>
      _hash(utf8.encode(requestId));
  NarrationPreparePayload _preparePayload(
    NarrationPrepareRequest request,
    Map<String, dynamic> record,
  ) => NarrationPreparePayload(
    scope: narrationScope,
    materialId: record['materialId'] as String,
    sourceVersionId: record['sourceVersionId'] as String,
    sourceTextSha256: record['sourceTextSha256'] as String,
    candidateId: request.candidateId,
    inputRevision: request.expectedRevision,
    englishEpoch: record['englishEpoch'] as int,
    snapshotSha256: record['snapshotSha256'] as String,
    englishSha256: record['englishSha256'] as String,
    voiceConfigSha256: request.voiceConfig.voiceConfigSha256,
    processingChoice: request.processingChoice,
  );
  NarrationOperationView? _replayNarration(NarrationPrepareRequest request) {
    final key = _narrationRequestKey(request.requestId);
    final id = (_data['narrationRequests'] as Map<String, dynamic>)[key];
    if (id == null) return null;
    final old = _narrationRecord(id as String);
    if (old['candidateId'] != request.candidateId ||
        old['inputRevision'] != request.expectedRevision ||
        old['payloadDigest'] !=
            NarrationCodec.sha256Of(_preparePayload(request, old))) {
      _fail(LearningErrorCode.deliveryConflict);
    }
    return _narrationView(old);
  }

  Completer<void> _admitNarration() {
    final done = Completer<void>();
    final future = done.future;
    _narrationAdmitted.add(future);
    future.then(
      (_) {
        _narrationAdmitted.remove(future);
      },
      onError: (Object error, StackTrace stack) {
        _rememberNarrationError(error, stack);
        _narrationAdmitted.remove(future);
      },
    );
    return done;
  }

  void _rememberNarrationError(Object error, StackTrace stack) {
    if (!_narrationBackgroundErrors.any(
      (value) => identical(value.error, error),
    )) {
      _narrationBackgroundErrors.add(AsyncError(error, stack));
    }
  }

  Future<void> _drainNarration() async {
    while (_narrationAdmitted.isNotEmpty) {
      await Future.wait(
        _narrationAdmitted.toList().map(
          (future) =>
              future.then<void>((_) {}, onError: (Object _, StackTrace __) {}),
        ),
      );
    }
    if (_narrationBackgroundErrors.isNotEmpty) {
      final first = _narrationBackgroundErrors.first;
      Error.throwWithStackTrace(first.error, first.stackTrace);
    }
  }

  void _retireNarration() {
    if (_narrationRetired) return;
    _narrationRetired = true;
    for (final stop in _narrationStops.values) {
      if (!stop.isCompleted) stop.complete();
    }
    _narrationFences.addAll(_narrationOperations.keys);
    if (_narrationOperations.isEmpty || _hold != null || _closed) return;
    final done = _admitNarration();
    _run(() async {
      final next = _copy();
      var changed = false;
      for (final raw
          in (next['narrationOperations'] as Map<String, dynamic>).values) {
        final op = raw as Map<String, dynamic>;
        if (!{
          'preparing',
          'queued',
          'running',
          'resultPrepared',
          'attached',
        }.contains(op['state']))
          continue;
        _invalidateNarrationRecord(next, op, 'stale', 'owner_retired');
        changed = true;
      }
      if (changed) await _commit(next);
    }).then(
      (_) => done.complete(),
      onError: (Object error, StackTrace stack) =>
          done.completeError(error, stack),
    );
  }

  void _invalidateNarrationRecord(
    Map<String, dynamic> next,
    Map<String, dynamic> op,
    String state,
    String reason,
  ) {
    op['state'] = state;
    op['reasonCode'] = reason;
    op['activeConsent'] = false;
    op['revision'] = (op['revision'] as int) + 1;
    op['fence'] = (op['fence'] as int) + 1;
    final consent =
        (next['narrationConsents'] as Map<String, dynamic>)[op['consentId']]
            as Map<String, dynamic>;
    consent['active'] = false;
    consent['epoch'] = (consent['epoch'] as int) + 1;
  }

  void _invalidateCandidateNarration(
    Map<String, dynamic> next,
    String candidateId, {
    required bool englishChanged,
    bool rejected = false,
  }) {
    for (final raw
        in (next['narrationOperations'] as Map<String, dynamic>).values) {
      final op = raw as Map<String, dynamic>;
      if (op['candidateId'] != candidateId ||
          !{
            'preparing',
            'queued',
            'running',
            'resultPrepared',
            'attached',
          }.contains(op['state']))
        continue;
      if (rejected || englishChanged || op['activeConsent'] != true) {
        _invalidateNarrationRecord(
          next,
          op,
          'stale',
          rejected
              ? 'candidate_rejected'
              : englishChanged
              ? 'english_changed'
              : 'revision_conflict_before_consent',
        );
      }
    }
  }

  Future<NarrationOperationView> _prepareNarration(
    NarrationPrepareRequest request,
  ) {
    if (_narrationRetired || _closed)
      return Future.error(
        const LearningStoreException(LearningErrorCode.closed),
      );
    final lifetime =
        _admitNarration(); // Before the first await, including gate work.
    return _beginNarration(request, lifetime);
  }

  Future<NarrationOperationView> _beginNarration(
    NarrationPrepareRequest request,
    Completer<void> lifetime,
  ) async {
    var persistenceAttempted = false;
    try {
      final initial = await _run(() async {
        _writable();
        if (_narrationRetired) _fail(LearningErrorCode.closed);
        final replay = _replayNarration(request);
        if (replay != null) return replay;
        final c = _candidateRecord(request.candidateId);
        _candidateRevision(c, request.expectedRevision);
        if (c['state'] != 'pendingReview')
          _fail(LearningErrorCode.invalidState);
        return NarrationSnapshot(
          scope: narrationScope,
          materialId: c['materialId'] as String,
          sourceVersionId: c['materialVersionId'] as String,
          sourceTextSha256: c['sourceTextSha256'] as String,
          candidateId: request.candidateId,
          inputRevision: request.expectedRevision,
          englishEpoch: c['englishEpoch'] as int,
          sentences: _candidateSentenceViews(c['sentences']),
        );
      });
      if (initial is NarrationOperationView) {
        lifetime.complete();
        return initial;
      }
      final snapshot = initial as NarrationSnapshot;
      // Source validation itself may queue behind Material IO. It is outside
      // Learning's queue for the same reason as the resource gate/registration.
      await _candidateSource(
        snapshot.materialId,
        snapshot.sourceVersionId,
        snapshot.sourceTextSha256,
      );
      // Never wait for a runtime resource gate while holding Learning's queue.
      await _narrationResourceGate.requireAvailable(
        snapshot: snapshot,
        voiceConfig: request.voiceConfig,
        processingChoice: request.processingChoice,
      );
      if (request.processingChoice.networkPolicy ==
              NarrationNetworkPolicy.unknownEnginePublicSampleOnly &&
          (request.processingChoice.usePurpose !=
                  NarrationUsePurpose.originalSyntheticPrivateTest ||
              snapshot.sentences.length != 1 ||
              snapshot.sentences.single.english !=
                  'We process only new partitions.')) {
        throw const NarrationException(NarrationErrorCode.resourceUnavailable);
      }
      final accepted = await _run(() async {
        _writable();
        if (_narrationRetired) _fail(LearningErrorCode.closed);
        final replay = _replayNarration(request);
        if (replay != null) return replay;
        final candidate = _candidateRecord(request.candidateId);
        _candidateRevision(candidate, snapshot.inputRevision);
        if (candidate['state'] != 'pendingReview' ||
            candidate['englishEpoch'] != snapshot.englishEpoch)
          _fail(LearningErrorCode.revisionConflict);
        if (_narrationOperations.length >= 64 ||
            _narrationOperations.values
                    .where(
                      (raw) => {
                        'preparing',
                        'queued',
                        'cancelRequested',
                        'unknown',
                        'running',
                        'resultPrepared',
                        'attached',
                      }.contains((raw as Map)['state']),
                    )
                    .length >=
                16) {
          _fail(LearningErrorCode.candidateLimitExceeded);
        }
        final id = _id(), consentId = _id();
        final payload = NarrationPreparePayload.fromSnapshot(
          snapshot: snapshot,
          voiceConfig: request.voiceConfig,
          processingChoice: request.processingChoice,
        );
        final operationKey = NarrationCodec.sha256Of(
          NarrationSnapshotOperationKey(
            scope: snapshot.scope,
            requestId: request.requestId,
            snapshotSha256: snapshot.snapshotSha256,
          ),
        );
        final op = <String, dynamic>{
          'id': id,
          'revision': 1,
          'state': 'preparing',
          'candidateId': request.candidateId,
          'materialId': snapshot.materialId,
          'sourceVersionId': snapshot.sourceVersionId,
          'sourceTextSha256': snapshot.sourceTextSha256,
          'inputRevision': snapshot.inputRevision,
          'englishEpoch': snapshot.englishEpoch,
          'englishSha256': snapshot.englishSha256,
          'snapshotSha256': snapshot.snapshotSha256,
          'snapshotOperationKey': operationKey,
          'snapshotByteLength': NarrationCodec.encode(snapshot).length,
          'requestId': request.requestId,
          'payloadDigest': NarrationCodec.sha256Of(payload),
          'consentId': consentId,
          'consentEpoch': 0,
          'fence': 1,
          'attemptId': _id(),
          'snapshotReady': false,
          'activeConsent': false,
          'voiceConfigSha256': request.voiceConfig.voiceConfigSha256,
          'voiceConfig': jsonDecode(
            utf8.decode(NarrationCodec.encode(request.voiceConfig)),
          ),
          'processingChoice': jsonDecode(
            utf8.decode(NarrationCodec.encode(request.processingChoice)),
          ),
        };
        final next = _copy();
        for (final raw
            in (next['narrationOperations'] as Map<String, dynamic>).values) {
          final previous = raw as Map<String, dynamic>;
          if (previous['candidateId'] == request.candidateId &&
              {
                'preparing',
                'queued',
                'running',
                'resultPrepared',
                'attached',
              }.contains(previous['state'])) {
            _invalidateNarrationRecord(
              next,
              previous,
              'stale',
              'new_narration_choice',
            );
          }
        }
        (next['narrationOperations'] as Map<String, dynamic>)[id] = op;
        (next['narrationRequests']
                as Map<String, dynamic>)[_narrationRequestKey(
              request.requestId,
            )] =
            id;
        (next['narrationConsents'] as Map<String, dynamic>)[consentId] = {
          'id': consentId,
          'operationId': id,
          'active': false,
          'epoch': 0,
          'candidateId': request.candidateId,
          'inputRevision': snapshot.inputRevision,
          'englishEpoch': snapshot.englishEpoch,
          'englishSha256': snapshot.englishSha256,
          'voiceConfigSha256': request.voiceConfig.voiceConfigSha256,
        };
        (next['narrationSnapshotIntents'] as Map<String, dynamic>)[id] = {
          'operationId': id,
          'operationKey': operationKey,
          'snapshotSha256': snapshot.snapshotSha256,
          'byteLength': NarrationCodec.encode(snapshot).length,
          'phase': 'prepared',
        };
        final c =
            (next['candidates'] as Map<String, dynamic>)[request.candidateId]
                as Map<String, dynamic>;
        final previousChoice = c['narrationChoice'] as Map<String, dynamic>?;
        c['narrationChoice'] = {
          'mode': 'localOsTts',
          'firstOperationId': previousChoice?['firstOperationId'] ?? id,
          'lastOperationId': id,
        };
        c['mediaSelection'] = {'mode': 'localOsTts', 'operationId': id};
        persistenceAttempted = true;
        await _commit(next);
        return _narrationView(_narrationRecord(id));
      });
      if (accepted.state == NarrationOperationState.preparing &&
          persistenceAttempted) {
        // Event scheduling makes the persisted intent ID available to cancel
        // before any new Material registration is started.
        Future<void>(
          () => _registerNarrationSnapshot(accepted.operationId, snapshot),
        ).then(
          (_) => lifetime.complete(),
          onError: (Object error, StackTrace stack) =>
              lifetime.completeError(error, stack),
        );
      } else {
        lifetime.complete();
      }
      return accepted;
    } catch (error, stack) {
      if (persistenceAttempted) {
        lifetime.completeError(error, stack);
      } else {
        lifetime.complete();
      }
      rethrow;
    }
  }

  Future<void> _registerNarrationSnapshot(
    String id,
    NarrationSnapshot snapshot,
  ) async {
    try {
      final start = await _run(() async {
        final op = _narrationRecord(id);
        return !_narrationRetired &&
            !_narrationFences.contains(id) &&
            op['state'] == 'preparing';
      });
      if (!start) return;
      _narrationMaterialInFlight.add(id);
      final store = _materials;
      if (store is! IdempotentArtifactStore)
        throw const NarrationException(NarrationErrorCode.resourceUnavailable);
      final registry = store as IdempotentArtifactStore;
      final key = NarrationCodec.sha256Of(
        NarrationSnapshotOperationKey(
          scope: snapshot.scope,
          requestId: _narrationRecord(id)['requestId'] as String,
          snapshotSha256: snapshot.snapshotSha256,
        ),
      );
      final existing = await registry.findArtifactRegistration(
        key,
      ); // Exceptions are not null.
      if (_narrationRetired || _narrationFences.contains(id)) {
        await _run(() async {
          final old = _narrationRecord(id);
          if (old['state'] != 'cancelRequested') return;
          final next = _copy();
          final op =
              (next['narrationOperations'] as Map<String, dynamic>)[id]
                  as Map<String, dynamic>;
          op['state'] = 'cancelled';
          op['revision'] = (op['revision'] as int) + 1;
          await _commit(next);
        });
        return;
      }
      final bytes = NarrationCodec.encode(snapshot);
      final ref =
          existing ??
          await registry.registerArtifactOnce(
            operationKey: key,
            expectedSha256: snapshot.snapshotSha256,
            bytes: bytes,
          );
      final actual = await _materials.readArtifact(ref);
      if (ref.ownerId != trustedOwnerId ||
          ref.sha256 != snapshot.snapshotSha256 ||
          ref.byteLength != bytes.length ||
          _hash(actual) != snapshot.snapshotSha256)
        _fail(LearningErrorCode.bindingMismatch);
      await _run(() async {
        _writable();
        final next = _copy();
        final op =
            (next['narrationOperations'] as Map<String, dynamic>)[id]
                as Map<String, dynamic>;
        op['snapshotRef'] = _artifactRecord(ref);
        op['snapshotReady'] = true;
        final intent =
            (next['narrationSnapshotIntents'] as Map<String, dynamic>)[id]
                as Map<String, dynamic>;
        intent['artifactRef'] = _artifactRecord(ref);
        intent['phase'] = 'registered';
        final c =
            (next['candidates'] as Map<String, dynamic>)[op['candidateId']]
                as Map<String, dynamic>;
        final applicable =
            !_narrationRetired &&
            !_narrationFences.contains(id) &&
            op['state'] == 'preparing' &&
            c['state'] == 'pendingReview' &&
            c['revision'] == snapshot.inputRevision &&
            c['englishEpoch'] == snapshot.englishEpoch;
        op['revision'] = (op['revision'] as int) + 1;
        if (applicable) {
          op['state'] = 'queued';
          op['activeConsent'] = true;
          final consent =
              (next['narrationConsents']
                      as Map<String, dynamic>)[op['consentId']]
                  as Map<String, dynamic>;
          consent['active'] = true;
        } else {
          op['state'] = op['state'] == 'cancelRequested'
              ? 'cancelled'
              : 'stale';
          op['activeConsent'] = false;
          op['reasonCode'] = 'snapshot_ready_but_choice_no_longer_current';
        }
        await _commit(next);
      });
    } catch (error, stack) {
      _rememberNarrationError(error, stack);
      // Persist uncertainty rather than guessing an absent registration/retrying.
      try {
        await _run(() async {
          _writable();
          final next = _copy();
          final op =
              (next['narrationOperations'] as Map<String, dynamic>)[id]
                  as Map<String, dynamic>;
          _invalidateNarrationRecord(
            next,
            op,
            'unknown',
            'snapshot_registration_unconfirmed',
          );
          await _commit(next);
        });
      } catch (recordError, recordStack) {
        _rememberNarrationError(recordError, recordStack);
        // Original failure also stays tracked below; a failed receipt is not success.
      }
      Error.throwWithStackTrace(error, stack);
    } finally {
      _narrationMaterialInFlight.remove(id);
    }
  }

  Future<NarrationOperationView> _cancelNarration(String id, int expected) {
    return _run(() async {
      _writable();
      final old = _narrationRecord(id);
      if (old['revision'] != expected)
        _fail(LearningErrorCode.revisionConflict);
      if ({'cancelled', 'stale', 'failed'}.contains(old['state']))
        return _narrationView(old);
      _narrationFences.add(id);
      final next = _copy();
      final op =
          (next['narrationOperations'] as Map<String, dynamic>)[id]
              as Map<String, dynamic>;
      _invalidateNarrationRecord(
        next,
        op,
        _narrationMaterialInFlight.contains(id)
            ? 'cancelRequested'
            : 'cancelled',
        'owner_cancelled',
      );
      await _commit(next);
      return _narrationView(_narrationRecord(id));
    });
  }

  Future<LearningVersion> _confirmTextOnlyCandidate(
    String candidateId,
    int expectedRevision,
    String requestId,
  ) async {
    _writable();
    final key = _narrationRequestKey(requestId);
    final digest = NarrationCodec.sha256Of(
      NarrationTextOnlyConfirmation(
        scope: narrationScope,
        candidateId: candidateId,
        expectedRevision: expectedRevision,
      ),
    );
    final acknowledgements =
        _data['narrationTextOnlyConfirmations'] as Map<String, dynamic>;
    final old = acknowledgements[key];
    if (old != null) {
      if (old is! Map ||
          old['requestId'] != requestId ||
          old['payloadDigest'] != digest ||
          old['purpose'] != 'textOnly')
        _fail(LearningErrorCode.deliveryConflict);
      final candidate = _candidateRecord(candidateId);
      final version = _record(old['learningVersionId'] as String);
      if (!this._textOnlyConfirmationProven(candidate, version, _data))
        _fail(LearningErrorCode.corruptStore);
      return _view(
        version,
      ); // Historical ACK before current local consent/validity.
    }
    final candidate = _candidateRecord(candidateId);
    _candidateRevision(candidate, expectedRevision);
    if (candidate['state'] != 'pendingReview' ||
        !candidate.containsKey('narrationChoice'))
      _fail(LearningErrorCode.invalidState);
    if (acknowledgements.length >= 64)
      _fail(LearningErrorCode.candidateLimitExceeded);
    // Only an admitted, validated owner choice may fence current narration.
    // A replay conflict must have no effect on another candidate's authority.
    for (final op in _narrationOperations.values) {
      if ((op as Map)['candidateId'] == candidateId) {
        _narrationFences.add(op['id'] as String);
      }
    }
    return _confirmCandidate(
      candidateId,
      expectedRevision,
      textOnlyRequestId: requestId,
      textOnlyPayloadDigest: digest,
    );
  }

  Map<String, dynamic> _initializeNarrationPayload(Map<String, dynamic> old) {
    final next = jsonDecode(jsonEncode(old)) as Map<String, dynamic>;
    next['scopeId'] = _id();
    for (final name in _narrationMaps) {
      next[name] = <String, dynamic>{};
    }
    for (final value in (next['candidates'] as Map<String, dynamic>).values) {
      (value as Map<String, dynamic>)['englishEpoch'] = 0;
    }
    return next;
  }

  void _validateNarrationPayload(
    Map<String, dynamic> p, {
    required int schema,
  }) {
    void bad() => throw const FormatException('invalid_narration_manifest');
    if (schema < 5 &&
        _FileLearningNarrationResults._resultMaps.any(p.containsKey))
      bad();
    if (schema < 4) {
      if (p.containsKey('scopeId') || _narrationMaps.any(p.containsKey)) bad();
      return;
    }
    if (p['scopeId'] is! String ||
        !FileLearningStore._ids.hasMatch(p['scopeId'] as String))
      bad();
    for (final name in _narrationMaps) {
      if (p[name] is! Map<String, dynamic> || (p[name] as Map).length > 64)
        bad();
    }
    final resultMaps = _FileLearningNarrationResults._resultMaps;
    if (schema < 5 && resultMaps.any(p.containsKey)) bad();
    if (schema >= 5) {
      for (final name in resultMaps) {
        if (p[name] is! Map<String, dynamic> || (p[name] as Map).length > 64)
          bad();
      }
    }
    if (p.keys.any(
      (key) => !{
        'ownerId',
        'sequence',
        'versions',
        'checkpoints',
        'candidates',
        'candidateDeliveries',
        'scopeId',
        ..._narrationMaps,
        if (schema >= 5) ...resultMaps,
      }.contains(key),
    ))
      bad();
    this._validateNarrationJournal(p, schema: schema);
    if (schema >= 5) this._validateNarrationResults(p);
  }

  bool _snapshotSequenceCompatible(
    Map<String, dynamic> primary,
    int primarySchema,
    Map<String, dynamic> backup,
    int backupSchema,
  ) {
    final p = primary['sequence'] as int, b = backup['sequence'] as int;
    if (p < b || p - b > 1) return false;
    return p != b ||
        jsonEncode(_upgradePayload(primary, primarySchema)) ==
            jsonEncode(_upgradePayload(backup, backupSchema));
  }

  Future<void> _archiveNarrationBackup(
    Map<String, dynamic> payload,
    int schema,
  ) async {
    final name = 'learning.schema$schema.backup.snapshot';
    final target = _file(name);
    if (await _regular(target)) {
      final existing = await _snapshot(target);
      if (_snapshotSchemas[target.path] != schema ||
          jsonEncode(existing) != jsonEncode(payload)) {
        _fail(LearningErrorCode.corruptStore);
      }
      return;
    }
    final bytes = await _file('learning.bak').readAsBytes();
    final next = _file('$name.next');
    if (await FileSystemEntity.type(next.path, followLinks: false) !=
        FileSystemEntityType.notFound)
      _fail(LearningErrorCode.recoveryHold);
    await next.writeAsBytes(bytes, flush: true);
    final read = await _snapshot(next);
    if (_snapshotSchemas[next.path] != schema ||
        jsonEncode(read) != jsonEncode(payload) ||
        _hash(await next.readAsBytes()) != _hash(bytes)) {
      _fail(LearningErrorCode.writeFailed);
    }
    await next.rename(target.path);
  }

  Future<void> _migrateNarrationSchema(
    Map<String, dynamic> primary,
    int primarySchema,
    Map<String, dynamic>? backup,
    int? backupSchema,
  ) async {
    await _archiveForUpgrade(_file('learning.json'), primary, primarySchema);
    if (backup != null && backupSchema != null) {
      await _archiveNarrationBackup(backup, backupSchema);
    }
    // Generate the new identity exactly once, before writing both new copies.
    final upgraded = _initializeNarrationPayload(
      _upgradePayload(primary, primarySchema),
    );
    await _replace(
      _file('learning.bak'),
      upgraded,
      temp: _file('learning.bak.next'),
      schema: 4,
    );
    await _replace(_file('learning.json'), upgraded, schema: 4);
    await _writeMarker4();
    _data = upgraded;
  }
}
