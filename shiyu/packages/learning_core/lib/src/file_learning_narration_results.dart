part of 'file_learning_store.dart';

extension _FileLearningNarrationResults on FileLearningStore {
  static const _resultMaps = {
    'narrationResultIntents',
    'narrationResultReceipts',
    'narrationReadyConfirmations',
  };

  void _addNarrationResultsPayload(Map<String, dynamic> value) {
    for (final name in _resultMaps) {
      value[name] = <String, dynamic>{};
    }
    for (final raw in (value['candidates'] as Map<String, dynamic>).values) {
      final c = raw as Map<String, dynamic>;
      if (c.containsKey('narrationTextOnlyConfirmationRef')) {
        c['mediaSelection'] = {'mode': 'textOnly'};
      } else if (c['narrationChoice'] is Map) {
        c['mediaSelection'] = {
          'mode': 'localOsTts',
          'operationId': (c['narrationChoice'] as Map)['lastOperationId'],
        };
      } else if (c.containsKey('originalMedia')) {
        c['mediaSelection'] = {'mode': 'externalB2'};
      }
    }
  }

  Future<void> _writeMarker5() async {
    final next = _file('store.marker.next');
    await _regular(next);
    await _regular(_file('store.marker'));
    await next.writeAsString('learning_core:5', flush: true);
    if (await next.readAsString() != 'learning_core:5')
      _fail(LearningErrorCode.writeFailed);
    await next.rename(_file('store.marker').path);
  }

  Future<void> _migrateNarrationResultsSchema() async {
    final primary = await _snapshot(_file('learning.json'));
    final backup = await _snapshot(_file('learning.bak'));
    if (primary == null ||
        backup == null ||
        _snapshotSchemas[_file('learning.json').path] != 4 ||
        _snapshotSchemas[_file('learning.bak').path] != 4 ||
        !_snapshotSequenceCompatible(primary, 4, backup, 4)) {
      await _persistHold('migration_uncertain');
      return;
    }
    try {
      await _archiveForUpgrade(_file('learning.json'), primary, 4);
      await this._archiveNarrationBackup(backup, 4);
      final next = _copy();
      _addNarrationResultsPayload(next);
      await _replace(
        _file('learning.bak'),
        next,
        temp: _file('learning.bak.next'),
      );
      await _replace(_file('learning.json'), next);
      await _writeMarker5();
      _data = next;
    } catch (_) {
      await _persistHold('migration_uncertain');
    }
  }

  bool _hasUnfinishedNarrationRun() =>
      _narrationOperations.values.any(
        (raw) =>
            {'running', 'resultPrepared'}.contains((raw as Map)['state']) ||
            (raw.containsKey('runAdmission') &&
                !raw.containsKey('terminalEvidence')),
      ) ||
      ((_data['narrationResultIntents'] as Map?)?.values.any(
            (raw) => (raw as Map)['phase'] == 'prepared',
          ) ??
          false);

  void _signalRevokedRuns() {
    for (final entry in _narrationStops.entries) {
      final op = _narrationOperations[entry.key] as Map?;
      if ((op == null || op['activeConsent'] != true || _narrationRetired) &&
          !entry.value.isCompleted)
        entry.value.complete();
    }
  }

  bool _resultEligible(
    Map<String, dynamic> op, {
    NarrationWorkerInput? ticket,
  }) {
    final c = (_data['candidates'] as Map)[op['candidateId']] as Map?;
    final selection = c?['mediaSelection'] as Map?;
    return this._narrationView(op).currentlyApplicable &&
        selection?['mode'] == 'localOsTts' &&
        selection?['operationId'] == op['id'] &&
        (ticket == null ||
            (op['attemptId'] == ticket.attemptId &&
                op['fence'] == ticket.fence &&
                op['consentId'] == ticket.consentId &&
                op['consentEpoch'] == ticket.consentEpoch &&
                (op['runAdmission'] as Map?)?['runId'] == ticket.runId));
  }

  // Completed audio survives owner retirement. Execution applicability does not.
  // Existing schema-5 result validation proves the receipt, dispatch, voice,
  // binding, terminal and registered artifact metadata; use those same checks.
  bool _completedNarrationResultEligible(Map<String, dynamic> op) {
    if (_closed ||
        _narrationRetired ||
        _hold != null ||
        _narrationFences.contains(op['id']))
      return false;
    final c = (_data['candidates'] as Map)[op['candidateId']] as Map?;
    final b = c?['narrationBinding'] as Map?;
    final selection = c?['mediaSelection'] as Map?;
    final intent = (_data['narrationResultIntents'] as Map)[op['id']] as Map?;
    final receipt = (_data['narrationResultReceipts'] as Map)[op['id']] as Map?;
    if (op['snapshotReady'] != true ||
        c == null ||
        b == null ||
        intent == null ||
        receipt == null ||
        c['state'] != 'pendingReview' ||
        c['revision'] != b['attachedRevision'] ||
        selection?['mode'] != 'localOsTts' ||
        selection?['operationId'] != op['id'] ||
        b['operationId'] != op['id'] ||
        receipt['status'] != 'attached' ||
        intent['phase'] != 'registered' ||
        c['materialId'] != op['materialId'] ||
        c['materialVersionId'] != op['sourceVersionId'] ||
        c['sourceTextSha256'] != op['sourceTextSha256'] ||
        c['englishEpoch'] != op['englishEpoch'] ||
        NarrationCodec.sha256Of(
              NarrationEnglishText(
                _candidateSentenceViews(c['sentences']).map((s) => s.english),
              ),
            ) !=
            op['englishSha256'])
      return false;
    final retired =
        op['state'] == 'stale' && op['reasonCode'] == 'owner_retired';
    if (retired) {
      final consent =
          (_data['narrationConsents'] as Map)[op['consentId']] as Map?;
      final payload = intent['payload'] as Map;
      if (op['activeConsent'] != false ||
          consent?['active'] != false ||
          consent?['epoch'] != (op['consentEpoch'] as int) + 1 ||
          op['fence'] != (payload['fence'] as int) + 1)
        return false;
    } else if (op['state'] != 'attached' || !_resultEligible(op)) {
      return false;
    }
    try {
      _validateNarrationJournal(_data);
      _validateNarrationResults(_data);
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<NarrationOperationView> _runNarration(String id, int expected) {
    if (_closed || _narrationRetired)
      return Future.error(
        const LearningStoreException(LearningErrorCode.closed),
      );
    _checkId(id);
    if (expected < 1) _fail(LearningErrorCode.invalidInput);
    final lifetime = this._admitNarration();
    return () async {
      var persisted = false;
      try {
        final capture = await _run(() async {
          _writable();
          final op = this._narrationRecord(id);
          if (op['revision'] != expected)
            _fail(LearningErrorCode.revisionConflict);
          return jsonDecode(jsonEncode(op)) as Map<String, dynamic>;
        });
        if (capture.containsKey('runAdmission')) {
          lifetime.complete();
          return await read(id);
        }
        final worker = _narrationWorker;
        if (worker == null)
          throw const NarrationException(
            NarrationErrorCode.resourceUnavailable,
          );
        if (capture['state'] != 'queued' || capture.containsKey('runAdmission'))
          _fail(LearningErrorCode.invalidState);
        final bytes = await _materials.readArtifact(
          _artifact(capture['snapshotRef'] as Map<String, dynamic>),
        );
        final snapshot = NarrationCodec.decodeBytes(
          NarrationPayloadKind.snapshot,
          bytes,
        ) as NarrationSnapshot;
        if (snapshot.snapshotSha256 != capture['snapshotSha256'] ||
            snapshot.scope.scopeId != narrationScopeId ||
            snapshot.scope.ownerId != trustedOwnerId ||
            snapshot.candidateId != capture['candidateId'] ||
            snapshot.materialId != capture['materialId'] ||
            snapshot.sourceVersionId != capture['sourceVersionId'] ||
            snapshot.sourceTextSha256 != capture['sourceTextSha256'] ||
            snapshot.inputRevision != capture['inputRevision'] ||
            snapshot.englishEpoch != capture['englishEpoch'] ||
            snapshot.englishSha256 != capture['englishSha256'])
          _fail(LearningErrorCode.bindingMismatch);
        await _candidateSource(
          snapshot.materialId,
          snapshot.sourceVersionId,
          snapshot.sourceTextSha256,
        );
        final voice = NarrationCodec.decode(
          NarrationPayloadKind.voiceConfig,
          capture['voiceConfig'],
        ) as NarrationVoiceConfig;
        final choice = NarrationCodec.decode(
          NarrationPayloadKind.processingChoice,
          capture['processingChoice'],
        ) as NarrationProcessingChoice;
        await _narrationResourceGate.requireAvailable(
          snapshot: snapshot,
          voiceConfig: voice,
          processingChoice: choice,
        );
        late NarrationWorkerInput input;
        final accepted = await _run(() async {
          _writable();
          final op = this._narrationRecord(id);
          if (_narrationRetired) _fail(LearningErrorCode.closed);
          if (op['revision'] != expected)
            _fail(LearningErrorCode.revisionConflict);
          if (!_resultEligible(op) ||
              op['state'] != 'queued' ||
              _activeNarrationWorker != null)
            _fail(LearningErrorCode.invalidState);
          final next = _copy(), runId = _id();
          final target =
              (next['narrationOperations'] as Map)[id] as Map<String, dynamic>;
          target['state'] = 'running';
          target['revision'] = (target['revision'] as int) + 1;
          target['runAdmission'] = {'runId': runId};
          input = NarrationWorkerInput(
            scope: snapshot.scope,
            operationId: id,
            operationRevision: target['revision'] as int,
            attemptId: op['attemptId'] as String,
            fence: op['fence'] as int,
            consentId: op['consentId'] as String,
            consentEpoch: op['consentEpoch'] as int,
            runId: runId,
            materialId: snapshot.materialId,
            sourceVersionId: snapshot.sourceVersionId,
            sourceTextSha256: snapshot.sourceTextSha256,
            candidateId: snapshot.candidateId,
            inputRevision: snapshot.inputRevision,
            englishEpoch: snapshot.englishEpoch,
            snapshotSha256: snapshot.snapshotSha256,
            englishSha256: snapshot.englishSha256,
            englishSentences: snapshot.sentences.map((s) => s.english),
            voiceConfig: voice,
            processingChoice: choice,
          );
          await _commit(next);
          persisted = true;
          _activeNarrationWorker = id;
          _narrationStops[id] = Completer<void>();
          return this._narrationView(this._narrationRecord(id));
        });
        Future<void>(() => _executeNarration(worker, input)).then(
          (_) => lifetime.complete(),
          onError: (Object error, StackTrace stack) =>
              lifetime.completeError(error, stack),
        );
        return accepted;
      } catch (error, stack) {
        if (persisted)
          lifetime.completeError(error, stack);
        else
          lifetime.complete();
        rethrow;
      }
    }();
  }

  NarrationResultPayload _resultPayload(Map<String, dynamic> p) =>
      NarrationResultPayload(
        scope: NarrationScope(
          scopeId: p['scopeId'] as String,
          ownerId: p['ownerId'] as String,
        ),
        operationId: p['operationId'] as String,
        attemptId: p['attemptId'] as String,
        fence: p['fence'] as int,
        snapshotSha256: p['snapshotSha256'] as String,
        consentId: p['consentId'] as String,
        consentEpoch: p['consentEpoch'] as int,
        voiceConfigSha256: p['voiceConfigSha256'] as String,
        audioSha256: p['audioSha256'] as String,
        byteLength: p['byteLength'] as int,
        frameCount: p['frameCount'] as int,
        timings: (p['timings'] as List).map(
          (t) => NarrationFrameRange(
            index: t['index'] as int,
            startFrame: t['startFrame'] as int,
            endFrame: t['endFrame'] as int,
          ),
        ),
        actualEngineId: p['actualEngineId'] as String,
        actualVoiceId: p['actualVoiceId'] as String,
        actualVoiceName: p['actualVoiceName'] as String,
      );

  int _verifyNarrationWave(Uint8List bytes) {
    final info = inspectPcmWave(bytes, strictExternal: true);
    if (info == null || bytes.length > NarrationContractLimits.maxAudioBytes)
      _fail(LearningErrorCode.invalidInput);
    final frames = (bytes.length - 44) ~/ 2;
    if (frames <= 0 || frames > NarrationContractLimits.maxFrames)
      _fail(LearningErrorCode.invalidInput);
    final data = ByteData.sublistView(bytes);
    var nonzero = false;
    for (var i = 44; i < bytes.length; i += 2) {
      if (data.getInt16(i, Endian.little) != 0) {
        nonzero = true;
        break;
      }
    }
    if (!nonzero) _fail(LearningErrorCode.invalidInput);
    return frames;
  }

  Future<void> _executeNarration(
    NarrationWorker worker,
    NarrationWorkerInput input,
  ) async {
    final id = input.operationId;
    Map<String, dynamic>? observedTerminal;
    try {
      final start = await _run(
        () async => _resultEligible(this._narrationRecord(id), ticket: input),
      );
      if (!start) return;
      _narrationMaterialInFlight.add(id);
      final output = await worker.run(
        input,
        stopRequested: _narrationStops[id]!.future,
      );
      final terminal = output.terminalEvidence;
      if (terminal.runId != input.runId ||
          terminal.workerBuildSha256 != input.voiceConfig.helperBuildSha256 ||
          !terminal.processExited ||
          !terminal.stdoutEof ||
          !terminal.stderrEof ||
          !terminal.outputClosed ||
          !terminal.writersSettled) {
        await _retainUnknownNarrationWorker(worker, input, output);
      }
      observedTerminal = terminal.toRecord();
      if (!terminal.isSuccessfulTerminal ||
          output.actualEngineId != input.voiceConfig.engineFamily ||
          output.actualVoiceId != input.voiceConfig.voiceId ||
          output.actualVoiceName != input.voiceConfig.voiceName ||
          output.actualCulture != 'en-US')
        _fail(LearningErrorCode.bindingMismatch);
      final bytes = output.wavBytes,
          frames = _verifyNarrationWave(output.wavBytes);
      final payload = <String, dynamic>{
        'scopeId': input.scope.scopeId,
        'ownerId': input.scope.ownerId,
        'operationId': id,
        'attemptId': input.attemptId,
        'fence': input.fence,
        'snapshotSha256': input.snapshotSha256,
        'consentId': input.consentId,
        'consentEpoch': input.consentEpoch,
        'voiceConfigSha256': input.voiceConfig.voiceConfigSha256,
        'audioSha256': _hash(bytes),
        'byteLength': bytes.length,
        'frameCount': frames,
        'timings': [
          {'index': 0, 'startFrame': 0, 'endFrame': frames},
        ],
        'actualEngineId': output.actualEngineId,
        'actualVoiceId': output.actualVoiceId,
        'actualVoiceName': output.actualVoiceName,
      };
      final result = _resultPayload(payload),
          digest = NarrationCodec.sha256Of(_resultPayload(payload));
      final key = NarrationCodec.sha256Of(
        NarrationAudioOperationKey(
          scope: input.scope,
          operationId: id,
          attemptId: input.attemptId,
          fence: input.fence,
        ),
      );
      await _run(() async {
        _writable();
        final next = _copy();
        final op =
            (next['narrationOperations'] as Map)[id] as Map<String, dynamic>;
        op['terminalEvidence'] = terminal.toRecord();
        final intents = next['narrationResultIntents'] as Map;
        if (intents.containsKey(id)) _fail(LearningErrorCode.deliveryConflict);
        intents[id] = {
          'operationId': id,
          'runId': input.runId,
          'resultDigest': digest,
          'payload': payload,
          'audioOperationKey': key,
          'phase': 'prepared',
        };
        if (_resultEligible(this._narrationRecord(id), ticket: input)) {
          op['state'] = 'resultPrepared';
          op['revision'] = (op['revision'] as int) + 1;
        }
        await _commit(next);
      });
      final registry = _materials;
      if (registry is! IdempotentArtifactStore)
        throw const NarrationException(NarrationErrorCode.resourceUnavailable);
      final registrations = registry as IdempotentArtifactStore;
      final existing = await registrations.findArtifactRegistration(key);
      final ref =
          existing ??
          await registrations.registerArtifactOnce(
            operationKey: key,
            expectedSha256: result.audioSha256,
            bytes: bytes,
          );
      final readback = await _materials.readArtifact(ref);
      if (ref.ownerId != trustedOwnerId ||
          ref.sha256 != result.audioSha256 ||
          ref.byteLength != result.byteLength ||
          _hash(readback) != result.audioSha256 ||
          _verifyNarrationWave(readback) != frames)
        _fail(LearningErrorCode.bindingMismatch);
      await _run(() async {
        _writable();
        final current = this._narrationRecord(id), next = _copy();
        final op =
            (next['narrationOperations'] as Map)[id] as Map<String, dynamic>;
        final intent =
            (next['narrationResultIntents'] as Map)[id] as Map<String, dynamic>;
        final c =
            (next['candidates'] as Map)[op['candidateId']]
                as Map<String, dynamic>;
        intent['phase'] = 'registered';
        intent['artifactRef'] = _artifactRecord(ref);
        final applicable = _resultEligible(current, ticket: input);
        final receipt = <String, dynamic>{
          'operationId': id,
          'runId': input.runId,
          'resultDigest': digest,
          'status': applicable ? 'attached' : 'stale',
        };
        if (applicable) {
          c['revision'] = (c['revision'] as int) + 1;
          c['updatedAt'] = DateTime.now().toUtc().toIso8601String();
          c['narrationBinding'] = {
            'operationId': id,
            'resultDigest': digest,
            'inputRevision': input.inputRevision,
            'attachedRevision': c['revision'],
            'englishEpoch': input.englishEpoch,
            'englishSha256': input.englishSha256,
            'audioRef': _artifactRecord(ref),
            'frameCount': frames,
            'timings': payload['timings'],
          };
          receipt['attachedRevision'] = c['revision'];
          op['state'] = 'attached';
        } else {
          receipt['reasonCode'] = 'result_no_longer_current';
          op['state'] = op['state'] == 'cancelRequested'
              ? 'cancelled'
              : 'stale';
          op['activeConsent'] = false;
        }
        op['revision'] = (op['revision'] as int) + 1;
        (next['narrationResultReceipts'] as Map)[id] = receipt;
        await _commit(next);
      });
    } catch (error, stack) {
      this._rememberNarrationError(error, stack);
      try {
        await _run(() async {
          _writable();
          final next = _copy(),
              op =
                  (next['narrationOperations'] as Map)[id]
                      as Map<String, dynamic>;
          if (observedTerminal != null)
            op['terminalEvidence'] = observedTerminal;
          this._invalidateNarrationRecord(
            next,
            op,
            'unknown',
            'worker_or_result_unconfirmed',
          );
          await _commit(next);
        });
      } catch (secondary, secondaryStack) {
        this._rememberNarrationError(secondary, secondaryStack);
      }
      Error.throwWithStackTrace(error, stack);
    } finally {
      _narrationMaterialInFlight.remove(id);
      _narrationStops.remove(id);
      if (_activeNarrationWorker == id) _activeNarrationWorker = null;
    }
  }

  Future<Never> _retainUnknownNarrationWorker(
    NarrationWorker worker,
    NarrationWorkerInput input,
    NarrationWorkerOutput output,
  ) async {
    final error = const LearningStoreException(
          LearningErrorCode.bindingMismatch,
        ),
        stack = StackTrace.current;
    final pending = Completer<Never>();
    final keepAlive = Timer.periodic(const Duration(seconds: 30), (_) {});
    // Method return is not proof of its claimed native/writer termination.
    // Keep all authority and evidence alive. No timeout completes this wait.
    _narrationUnknownOutputs[input.operationId] = [
      worker,
      input,
      output,
      error,
      stack,
      pending,
      keepAlive,
    ];
    this._rememberNarrationError(error, stack);
    try {
      await _run(() async {
        _writable();
        final next = _copy(),
            op =
                (next['narrationOperations'] as Map)[input.operationId]
                    as Map<String, dynamic>;
        this._invalidateNarrationRecord(
          next,
          op,
          'unknown',
          'worker_terminal_unproven',
        );
        await _commit(next);
      });
    } catch (secondary, secondaryStack) {
      this._rememberNarrationError(secondary, secondaryStack);
    }
    return pending.future;
  }

  NarrationMediaEvidence _localNarrationEvidence(Map<String, dynamic> p) {
    const fields = {
      'scopeId',
      'ownerId',
      'operationId',
      'attemptId',
      'fence',
      'runId',
      'resultDigest',
      'inputRevision',
      'attachedRevision',
      'englishEpoch',
      'englishSha256',
      'snapshotSha256',
      'voiceConfigSha256',
      'sourceTextSha256',
      'actualEngineId',
      'actualVoiceId',
      'actualVoiceName',
      'actualCulture',
    };
    if (p.length != fields.length || p.keys.any((key) => !fields.contains(key)))
      throw const FormatException('invalid_local_narration');
    return NarrationMediaEvidence(
      scope: NarrationScope(
        scopeId: p['scopeId'] as String,
        ownerId: p['ownerId'] as String,
      ),
      operationId: p['operationId'] as String,
      attemptId: p['attemptId'] as String,
      fence: p['fence'] as int,
      runId: p['runId'] as String,
      resultDigest: p['resultDigest'] as String,
      inputRevision: p['inputRevision'] as int,
      attachedRevision: p['attachedRevision'] as int,
      englishEpoch: p['englishEpoch'] as int,
      englishSha256: p['englishSha256'] as String,
      snapshotSha256: p['snapshotSha256'] as String,
      voiceConfigSha256: p['voiceConfigSha256'] as String,
      sourceTextSha256: p['sourceTextSha256'] as String,
      actualEngineId: p['actualEngineId'] as String,
      actualVoiceId: p['actualVoiceId'] as String,
      actualVoiceName: p['actualVoiceName'] as String,
      actualCulture: p['actualCulture'] as String,
    );
  }

  NarrationMediaEvidence _bindingEvidence(
    Map<String, dynamic> authority,
    Map<String, dynamic> binding,
  ) {
    final id = binding['operationId'],
        op = (authority['narrationOperations'] as Map)[id] as Map;
    final intent = (authority['narrationResultIntents'] as Map)[id] as Map,
        p = intent['payload'] as Map;
    return NarrationMediaEvidence(
      scope: NarrationScope(
        scopeId: authority['scopeId'] as String,
        ownerId: authority['ownerId'] as String,
      ),
      operationId: id as String,
      attemptId: p['attemptId'] as String,
      fence: p['fence'] as int,
      runId: intent['runId'] as String,
      resultDigest: intent['resultDigest'] as String,
      inputRevision: binding['inputRevision'] as int,
      attachedRevision: binding['attachedRevision'] as int,
      englishEpoch: binding['englishEpoch'] as int,
      englishSha256: binding['englishSha256'] as String,
      snapshotSha256: op['snapshotSha256'] as String,
      voiceConfigSha256: op['voiceConfigSha256'] as String,
      sourceTextSha256: op['sourceTextSha256'] as String,
      actualEngineId: p['actualEngineId'] as String,
      actualVoiceId: p['actualVoiceId'] as String,
      actualVoiceName: p['actualVoiceName'] as String,
      actualCulture: 'en-US',
    );
  }

  Future<LearningVersion> _confirmNarrationReady(
    String id,
    int expected,
    String digest,
    String request,
  ) {
    if (_closed || _narrationRetired)
      return Future.error(
        const LearningStoreException(LearningErrorCode.closed),
      );
    _checkId(id);
    _candidateString(request, 256, singleLine: true);
    if (expected < 1 || !FileLearningStore._hashes.hasMatch(digest))
      _fail(LearningErrorCode.invalidInput);
    final life = this._admitNarration();
    return () async {
      try {
        final confirmDigest = NarrationCodec.sha256Of(
          NarrationConfirmPayload(
            scope: narrationScope,
            candidateId: id,
            currentRevision: expected,
            resultDigest: digest,
          ),
        );
        final key = this._narrationRequestKey(request);
        final capture = await _run(() async {
          _writable();
          final old = (_data['narrationReadyConfirmations'] as Map)[key];
          if (old != null) {
            if ((old as Map)['requestId'] != request ||
                old['payloadDigest'] != confirmDigest)
              _fail(LearningErrorCode.deliveryConflict);
            final c = _candidateRecord(id),
                v = _record(old['learningVersionId'] as String);
            if (!_readyConfirmationProven(c, v, _data))
              _fail(LearningErrorCode.corruptStore);
            return <String, dynamic>{'historical': v};
          }
          final c = _candidateRecord(id);
          _candidateRevision(c, expected);
          if (c['state'] != 'pendingReview')
            _fail(LearningErrorCode.invalidState);
          final binding = c['narrationBinding'];
          if (binding is! Map<String, dynamic> ||
              binding['resultDigest'] != digest)
            _fail(LearningErrorCode.invalidState);
          final op = this._narrationRecord(binding['operationId'] as String);
          if (!_completedNarrationResultEligible(op))
            _fail(LearningErrorCode.invalidState);
          if ((_data['narrationReadyConfirmations'] as Map).length >= 64)
            _fail(LearningErrorCode.candidateLimitExceeded);
          return jsonDecode(
            jsonEncode({
              'candidate': c,
              'binding': binding,
              'opRevision': op['revision'],
              'opFence': op['fence'],
            }),
          ) as Map<String, dynamic>;
        });
        if (capture.containsKey('historical'))
          return await _view(capture['historical'] as Map<String, dynamic>);
        final c = capture['candidate'] as Map<String, dynamic>,
            binding = capture['binding'] as Map<String, dynamic>;
        final source = await _candidateSource(
          c['materialId'] as String,
          c['materialVersionId'] as String,
          c['sourceTextSha256'] as String,
        );
        final ref = _artifact(binding['audioRef'] as Map<String, dynamic>),
            bytes = await _materials.readArtifact(
              _artifact(binding['audioRef'] as Map<String, dynamic>),
            );
        if (_hash(bytes) != ref.sha256 ||
            bytes.length != ref.byteLength ||
            _verifyNarrationWave(bytes) != binding['frameCount'])
          _fail(LearningErrorCode.bindingMismatch);
        final version = await _run(() async {
          _writable();
          final acknowledged =
              (_data['narrationReadyConfirmations'] as Map)[key];
          if (acknowledged != null) {
            final ack = acknowledged as Map;
            if (ack['requestId'] != request ||
                ack['payloadDigest'] != confirmDigest)
              _fail(LearningErrorCode.deliveryConflict);
            final historical = _record(ack['learningVersionId'] as String);
            if (!_readyConfirmationProven(
              _candidateRecord(id),
              historical,
              _data,
            ))
              _fail(LearningErrorCode.corruptStore);
            return historical;
          }
          if (_narrationRetired) _fail(LearningErrorCode.closed);
          final current = _candidateRecord(id);
          _candidateRevision(current, expected);
          final op = this._narrationRecord(binding['operationId'] as String);
          if (current['state'] != 'pendingReview' ||
              jsonEncode(current['narrationBinding']) != jsonEncode(binding) ||
              op['revision'] != capture['opRevision'] ||
              op['fence'] != capture['opFence'] ||
              !_completedNarrationResultEligible(op))
            _fail(LearningErrorCode.revisionConflict);
          if ((_data['narrationReadyConfirmations'] as Map).length >= 64)
            _fail(LearningErrorCode.candidateLimitExceeded);
          final time = DateTime.now().toUtc();
          final external = ExternalContentSource(
            candidateId: id,
            candidateRevision: expected,
            sourceTextSha256: current['sourceTextSha256'] as String,
            declaration: _declarationView(current['declaration']),
            submission: _submissionView(current['submission']),
            userEdited: current['userEdited'] as bool,
            confirmedAtUtc: time,
          );
          final record = _buildVersionRecord(
            source: source,
            sentences: _candidateSentenceViews(current['sentences']),
            textProvenance: ContentProvenance(
              origin: ContentOrigin.external,
              reference: 'candidate:$id:$expected',
              external: external,
            ),
            allowExternal: true,
            media: LearningMediaInput(
              artifact: ref,
              provenance: ContentProvenance(
                origin: ContentOrigin.localOsTts,
                reference: 'narration:${op['id']}',
                localNarration: _bindingEvidence(_data, binding),
              ),
              timings: [
                SentenceTiming(
                  sentenceIndex: 0,
                  startMs: 0,
                  endMs: (binding['frameCount'] as int) * 1000 ~/ 16000,
                ),
              ],
            ),
            allowLocalMedia: true,
            createdAtUtc: time,
          );
          final next = _copy(),
              updated = (next['candidates'] as Map)[id] as Map<String, dynamic>;
          updated['state'] = 'confirmed';
          updated['confirmedLearningVersionId'] = record['id'];
          updated['confirmedRevision'] = expected;
          updated['confirmedAt'] = time.toIso8601String();
          updated['updatedAt'] = time.toIso8601String();
          updated['narrationReadyConfirmationRef'] = key;
          (next['versions'] as Map)[record['id']] = record;
          (next['narrationReadyConfirmations'] as Map)[key] = {
            'requestId': request,
            'payloadDigest': confirmDigest,
            'purpose': 'ready',
            'scopeId': narrationScopeId,
            'ownerId': trustedOwnerId,
            'candidateId': id,
            'expectedRevision': expected,
            'resultDigest': digest,
            'operationId': op['id'],
            'materialId': current['materialId'],
            'sourceVersionId': current['materialVersionId'],
            'sourceTextSha256': current['sourceTextSha256'],
            'learningVersionId': record['id'],
          };
          final target =
              (next['narrationOperations'] as Map)[op['id']]
                  as Map<String, dynamic>;
          this._invalidateNarrationRecord(
            next,
            target,
            'stale',
            'owner_confirmed_ready',
          );
          _candidateQuota(updated, replacing: id);
          await _commit(next);
          return record;
        });
        return await _view(version);
      } finally {
        life.complete();
      }
    }();
  }

  bool _readyConfirmationProven(
    Map<String, dynamic> c,
    Map<String, dynamic> v,
    Map<String, dynamic> a,
  ) {
    try {
      final key = c['narrationReadyConfirmationRef'],
          ack = (a['narrationReadyConfirmations'] as Map)[key];
      const fields = {
        'requestId',
        'payloadDigest',
        'purpose',
        'scopeId',
        'ownerId',
        'candidateId',
        'expectedRevision',
        'resultDigest',
        'operationId',
        'materialId',
        'sourceVersionId',
        'sourceTextSha256',
        'learningVersionId',
      };
      if (ack is! Map<String, dynamic> ||
          ack.length != fields.length ||
          ack.keys.any((k) => !fields.contains(k)) ||
          key != this._narrationRequestKey(ack['requestId'] as String) ||
          ack['purpose'] != 'ready' ||
          ack['scopeId'] != a['scopeId'] ||
          ack['ownerId'] != trustedOwnerId ||
          c['ownerId'] != trustedOwnerId ||
          c['state'] != 'confirmed' ||
          ack['candidateId'] != c['id'] ||
          ack['expectedRevision'] != c['revision'] ||
          c['confirmedRevision'] != c['revision'] ||
          ack['materialId'] != c['materialId'] ||
          ack['sourceVersionId'] != c['materialVersionId'] ||
          ack['sourceTextSha256'] != c['sourceTextSha256'] ||
          ack['learningVersionId'] != c['confirmedLearningVersionId'] ||
          ack['learningVersionId'] != v['id'])
        return false;
      _candidateString(ack['requestId'], 256, singleLine: true);
      final binding = c['narrationBinding'] as Map<String, dynamic>;
      final selection = c['mediaSelection'] as Map?;
      if (selection?['mode'] != 'localOsTts' ||
          selection?['operationId'] != ack['operationId'] ||
          binding['operationId'] != ack['operationId'] ||
          binding['resultDigest'] != ack['resultDigest'] ||
          binding['englishEpoch'] != c['englishEpoch'] ||
          binding['englishSha256'] !=
              NarrationCodec.sha256Of(
                NarrationEnglishText(
                  _candidateSentenceViews(c['sentences']).map((s) => s.english),
                ),
              ))
        return false;
      final media = v['media'] as Map, provenance = media['provenance'] as Map;
      if (v['materialId'] != c['materialId'] ||
          v['materialVersionId'] != c['materialVersionId'] ||
          provenance['origin'] != 'localOsTts' ||
          provenance['reference'] != 'narration:${ack['operationId']}' ||
          jsonEncode(provenance['localNarration']) !=
              jsonEncode(_bindingEvidence(a, binding).toRecord()) ||
          jsonEncode(media['artifact']) != jsonEncode(binding['audioRef']) ||
          jsonEncode(media['timings']) !=
              jsonEncode([
                {
                  'sentenceIndex': 0,
                  'startMs': 0,
                  'endMs': (binding['frameCount'] as int) * 1000 ~/ 16000,
                },
              ]))
        return false;
      return ack['payloadDigest'] ==
          NarrationCodec.sha256Of(
            NarrationConfirmPayload(
              scope: NarrationScope(
                scopeId: a['scopeId'] as String,
                ownerId: trustedOwnerId,
              ),
              candidateId: c['id'] as String,
              currentRevision: c['revision'] as int,
              resultDigest: ack['resultDigest'] as String,
            ),
          );
    } catch (_) {
      return false;
    }
  }

  void _validateNarrationResults(Map<String, dynamic> value) {
    void bad() => throw const FormatException('invalid_narration_results');
    bool keys(Map v, Set<String> required, [Set<String> optional = const {}]) =>
        required.every(v.containsKey) &&
        v.keys.every((k) => required.contains(k) || optional.contains(k));
    bool id(Object? v) => v is String && FileLearningStore._ids.hasMatch(v);
    bool sha(Object? v) => v is String && FileLearningStore._hashes.hasMatch(v);
    bool positive(Object? v) => v is int && v > 0;
    bool ref(Object? raw, String hash, int length) =>
        raw is Map<String, dynamic> &&
        keys(raw, {'ownerId', 'artifactId', 'byteLength', 'sha256'}) &&
        raw['ownerId'] == trustedOwnerId &&
        id(raw['artifactId']) &&
        raw['byteLength'] == length &&
        raw['sha256'] == hash;
    try {
      for (final name in _resultMaps) {
        final map = value[name];
        if (map is! Map<String, dynamic> || map.length > 64)
          throw const FormatException('invalid_narration_results');
        for (final raw in map.values) {
          if (raw is! Map<String, dynamic> ||
              utf8.encode(jsonEncode(raw)).length > 8192)
            throw const FormatException('invalid_narration_results');
        }
      }
      final ops = value['narrationOperations'] as Map<String, dynamic>,
          candidates = value['candidates'] as Map<String, dynamic>;
      final intents = value['narrationResultIntents'] as Map<String, dynamic>,
          receipts = value['narrationResultReceipts'] as Map<String, dynamic>;
      final acks = value['narrationReadyConfirmations'] as Map<String, dynamic>,
          versions = value['versions'] as Map<String, dynamic>;
      for (final raw in ops.values) {
        final op = raw as Map<String, dynamic>, run = op['runAdmission'];
        if (run != null &&
            (run is! Map<String, dynamic> ||
                !keys(run, {'runId'}) ||
                !id(run['runId'])))
          bad();
        if ({'running', 'resultPrepared', 'attached'}.contains(op['state']) &&
            run == null)
          bad();
        final terminal = op['terminalEvidence'];
        if (terminal is Map && terminal['kind'] == 'notStarted') {
          if (!this._notStartedRecordProven(value, op, terminal) ||
              intents.containsKey(op['id']) ||
              receipts.containsKey(op['id']))
            bad();
        } else if (terminal != null) {
          final voice = NarrationCodec.decode(
            NarrationPayloadKind.voiceConfig,
            op['voiceConfig'],
          ) as NarrationVoiceConfig;
          if (run is! Map ||
              terminal is! Map<String, dynamic> ||
              !keys(terminal, {
                'runId',
                'workerBuildSha256',
                'processExitCode',
                'processExited',
                'stdoutEof',
                'stderrEof',
                'outputClosed',
                'writersSettled',
              }) ||
              terminal['runId'] != run['runId'] ||
              terminal['workerBuildSha256'] != voice.helperBuildSha256 ||
              !sha(terminal['workerBuildSha256']) ||
              terminal['processExitCode'] is! int ||
              [
                'processExited',
                'stdoutEof',
                'stderrEof',
                'outputClosed',
                'writersSettled',
              ].any((k) => terminal[k] is! bool))
            bad();
        }
        if ({'resultPrepared', 'attached'}.contains(op['state']) &&
            !intents.containsKey(op['id']))
          bad();
        if (op['state'] == 'attached') {
          final c = candidates[op['candidateId']] as Map,
              b = c['narrationBinding'];
          if (b is! Map || b['operationId'] != op['id']) bad();
        }
      }
      const payloadFields = {
        'scopeId',
        'ownerId',
        'operationId',
        'attemptId',
        'fence',
        'snapshotSha256',
        'consentId',
        'consentEpoch',
        'voiceConfigSha256',
        'audioSha256',
        'byteLength',
        'frameCount',
        'timings',
        'actualEngineId',
        'actualVoiceId',
        'actualVoiceName',
      };
      for (final entry in intents.entries) {
        final intent = entry.value;
        if (!id(entry.key) ||
            intent is! Map<String, dynamic> ||
            !keys(
              intent,
              {
                'operationId',
                'runId',
                'resultDigest',
                'payload',
                'audioOperationKey',
                'phase',
              },
              {'artifactRef'},
            ) ||
            intent['operationId'] != entry.key ||
            !sha(intent['resultDigest']) ||
            !sha(intent['audioOperationKey']) ||
            !{'prepared', 'registered'}.contains(intent['phase']))
          bad();
        final op = ops[entry.key];
        if (op is! Map<String, dynamic> ||
            (op['runAdmission'] as Map?)?['runId'] != intent['runId'])
          bad();
        final p = intent['payload'];
        if (p is! Map<String, dynamic> ||
            !keys(p, payloadFields) ||
            p['timings'] is! List ||
            (p['timings'] as List).length != 1 ||
            (p['timings'] as List).any(
              (t) => t is! Map || !keys(t, {'index', 'startFrame', 'endFrame'}),
            ))
          bad();
        final result = _resultPayload(p as Map<String, dynamic>);
        final voice = NarrationCodec.decode(
          NarrationPayloadKind.voiceConfig,
          op['voiceConfig'],
        ) as NarrationVoiceConfig;
        if (result.scope.scopeId != value['scopeId'] ||
            result.scope.ownerId != trustedOwnerId ||
            result.operationId != entry.key ||
            result.attemptId != op['attemptId'] ||
            result.fence > (op['fence'] as int) ||
            result.fence < 1 ||
            result.snapshotSha256 != op['snapshotSha256'] ||
            result.consentId != op['consentId'] ||
            result.consentEpoch != op['consentEpoch'] ||
            result.voiceConfigSha256 != op['voiceConfigSha256'] ||
            result.actualEngineId != voice.engineFamily ||
            result.actualVoiceId != voice.voiceId ||
            result.actualVoiceName != voice.voiceName ||
            NarrationCodec.sha256Of(result) != intent['resultDigest'] ||
            NarrationCodec.sha256Of(
                  NarrationAudioOperationKey(
                    scope: result.scope,
                    operationId: result.operationId,
                    attemptId: result.attemptId,
                    fence: result.fence,
                  ),
                ) !=
                intent['audioOperationKey'])
          bad();
        final terminal = op['terminalEvidence'];
        if (terminal is! Map ||
            terminal['runId'] != intent['runId'] ||
            terminal['workerBuildSha256'] != voice.helperBuildSha256 ||
            terminal['processExitCode'] != 0 ||
            [
              'processExited',
              'stdoutEof',
              'stderrEof',
              'outputClosed',
              'writersSettled',
            ].any((k) => terminal[k] != true))
          bad();
        if (intent['phase'] == 'registered') {
          if (!ref(
                intent['artifactRef'],
                result.audioSha256,
                result.byteLength,
              ) ||
              !receipts.containsKey(entry.key))
            bad();
        } else if (intent.containsKey('artifactRef') ||
            receipts.containsKey(entry.key))
          bad();
      }
      for (final entry in receipts.entries) {
        final receipt = entry.value, intent = intents[entry.key];
        if (!id(entry.key) ||
            receipt is! Map<String, dynamic> ||
            !keys(
              receipt,
              {'operationId', 'runId', 'resultDigest', 'status'},
              {'attachedRevision', 'reasonCode'},
            ) ||
            receipt['operationId'] != entry.key ||
            intent is! Map ||
            intent['phase'] != 'registered' ||
            receipt['runId'] != intent['runId'] ||
            receipt['resultDigest'] != intent['resultDigest'] ||
            !{'attached', 'stale', 'rejected'}.contains(receipt['status']))
          bad();
        if (receipt['status'] == 'attached') {
          final op = ops[entry.key] as Map,
              c = candidates[op['candidateId']] as Map;
          if (!positive(receipt['attachedRevision']) ||
              (receipt['attachedRevision'] as int) <=
                  (op['inputRevision'] as int) ||
              (receipt['attachedRevision'] as int) > (c['revision'] as int) ||
              receipt.containsKey('reasonCode'))
            bad();
        } else {
          if (receipt.containsKey('attachedRevision') ||
              !receipt.containsKey('reasonCode'))
            bad();
          _candidateString(receipt['reasonCode'], 256, singleLine: true);
        }
      }
      final referenced = <String>{};
      for (final raw in candidates.values) {
        final c = raw as Map<String, dynamic>, selection = c['mediaSelection'];
        if (selection != null) {
          if (selection is! Map<String, dynamic> ||
              !{
                'externalB2',
                'localOsTts',
                'textOnly',
              }.contains(selection['mode']))
            bad();
          if (selection['mode'] == 'localOsTts') {
            final op = ops[selection['operationId']];
            if (!keys(selection, {'mode', 'operationId'}) ||
                op is! Map ||
                op['candidateId'] != c['id'] ||
                (c['narrationChoice'] as Map?)?['lastOperationId'] !=
                    selection['operationId'])
              bad();
          } else if (!keys(selection, {'mode'}) ||
              (selection['mode'] == 'externalB2' &&
                  (!c.containsKey('originalMedia') ||
                      c.containsKey('narrationChoice'))) ||
              (selection['mode'] == 'textOnly' &&
                  !c.containsKey('narrationTextOnlyConfirmationRef')))
            bad();
        }
        if (c.containsKey('narrationChoice') && selection == null) bad();
        final binding = c['narrationBinding'];
        if (binding != null) {
          if (binding is! Map<String, dynamic> ||
              !keys(binding, {
                'operationId',
                'resultDigest',
                'inputRevision',
                'attachedRevision',
                'englishEpoch',
                'englishSha256',
                'audioRef',
                'frameCount',
                'timings',
              }) ||
              utf8.encode(jsonEncode(binding)).length > 8192)
            bad();
          final op = ops[binding['operationId']],
              intent = intents[binding['operationId']],
              receipt = receipts[binding['operationId']];
          if (op is! Map ||
              op['candidateId'] != c['id'] ||
              intent is! Map ||
              receipt is! Map ||
              receipt['status'] != 'attached' ||
              binding['resultDigest'] != intent['resultDigest'] ||
              binding['inputRevision'] != op['inputRevision'] ||
              binding['attachedRevision'] != receipt['attachedRevision'] ||
              binding['englishEpoch'] != op['englishEpoch'] ||
              binding['englishSha256'] != op['englishSha256'] ||
              binding['frameCount'] != intent['payload']['frameCount'] ||
              jsonEncode(binding['timings']) !=
                  jsonEncode(intent['payload']['timings']) ||
              jsonEncode(binding['audioRef']) !=
                  jsonEncode(intent['artifactRef']))
            bad();
          _bindingEvidence(value, binding as Map<String, dynamic>);
        }
        final key = c['narrationReadyConfirmationRef'];
        if (key != null) {
          final v = versions[c['confirmedLearningVersionId']];
          if (key is! String ||
              !sha(key) ||
              !referenced.add(key) ||
              v is! Map<String, dynamic> ||
              !_readyConfirmationProven(c, v, value))
            bad();
        }
      }
      if (acks.length != referenced.length ||
          acks.keys.any((k) => !referenced.contains(k)))
        bad();
      for (final raw in versions.values) {
        final v = raw as Map<String, dynamic>, media = v['media'];
        if (media is Map &&
            (media['provenance'] as Map)['origin'] == 'localOsTts') {
          final text = v['textProvenance'] as Map;
          if (text['origin'] != 'external') bad();
          final c = candidates[text['external']['candidateId']];
          if (c is! Map<String, dynamic> ||
              !_readyConfirmationProven(c, v, value))
            bad();
        }
      }
    } on FormatException {
      rethrow;
    } catch (_) {
      bad();
    }
  }
}
