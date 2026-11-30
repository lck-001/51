part of 'file_learning_store.dart';

extension _FileLearningNarrationValidation on FileLearningStore {
  void _validateNarrationJournal(Map<String, dynamic> p, {int schema = 5}) {
    void bad() => throw const FormatException('invalid_narration_manifest');
    try {
      final scope = NarrationScope(
        scopeId: p['scopeId'] as String,
        ownerId: trustedOwnerId,
      );
      final ops = p['narrationOperations'] as Map<String, dynamic>;
      final requests = p['narrationRequests'] as Map<String, dynamic>;
      final consents = p['narrationConsents'] as Map<String, dynamic>;
      final intents = p['narrationSnapshotIntents'] as Map<String, dynamic>;
      final candidates = p['candidates'] as Map<String, dynamic>;
      if (requests.length != ops.length ||
          consents.length != ops.length ||
          intents.length != ops.length)
        bad();
      bool id(Object? v) => v is String && FileLearningStore._ids.hasMatch(v);
      bool sha(Object? v) =>
          v is String && FileLearningStore._hashes.hasMatch(v);
      bool positive(Object? v) => v is int && v > 0;
      bool unsigned(Object? v) => v is int && v >= 0;
      bool keys(Map value, Set<String> required, Set<String> optional) =>
          required.every(value.containsKey) &&
          value.keys.every(
            (key) => required.contains(key) || optional.contains(key),
          );
      bool ref(Object? raw, String digest) {
        if (raw is! Map<String, dynamic> ||
            !keys(raw, {'ownerId', 'artifactId', 'byteLength', 'sha256'}, {}))
          return false;
        return raw['ownerId'] == trustedOwnerId &&
            id(raw['artifactId']) &&
            positive(raw['byteLength']) &&
            (raw['byteLength'] as int) <=
                ArtifactRegistrationLimits.maxArtifactBytes &&
            raw['sha256'] == digest;
      }

      const requiredOp = {
        'id',
        'revision',
        'state',
        'candidateId',
        'materialId',
        'sourceVersionId',
        'sourceTextSha256',
        'inputRevision',
        'englishEpoch',
        'englishSha256',
        'snapshotSha256',
        'snapshotOperationKey',
        'snapshotByteLength',
        'requestId',
        'payloadDigest',
        'consentId',
        'consentEpoch',
        'fence',
        'attemptId',
        'snapshotReady',
        'activeConsent',
        'voiceConfigSha256',
        'voiceConfig',
        'processingChoice',
      };
      var open = 0;
      for (final entry in ops.entries) {
        final op = entry.value;
        if (op is! Map<String, dynamic> ||
            !keys(op, requiredOp, {
              'reasonCode',
              'snapshotRef',
              if (schema >= 5) ...{'runAdmission', 'terminalEvidence'},
            }) ||
            !id(entry.key) ||
            op['id'] != entry.key ||
            !id(op['candidateId']) ||
            !id(op['materialId']) ||
            !id(op['sourceVersionId']) ||
            !id(op['consentId']) ||
            !id(op['attemptId']) ||
            !positive(op['revision']) ||
            !positive(op['inputRevision']) ||
            !unsigned(op['englishEpoch']) ||
            !unsigned(op['consentEpoch']) ||
            !positive(op['fence']) ||
            op['snapshotReady'] is! bool ||
            op['activeConsent'] is! bool ||
            !sha(op['sourceTextSha256']) ||
            !sha(op['englishSha256']) ||
            !sha(op['snapshotSha256']) ||
            !sha(op['snapshotOperationKey']) ||
            !sha(op['payloadDigest']) ||
            !sha(op['voiceConfigSha256']) ||
            !positive(op['snapshotByteLength']) ||
            (op['snapshotByteLength'] as int) >
                NarrationContractLimits.maxEncodedBytes ||
            !{
              'preparing',
              'queued',
              'unknown',
              'stale',
              'cancelRequested',
              'cancelled',
              'failed',
              if (schema >= 5) ...{'running', 'resultPrepared', 'attached'},
            }.contains(op['state']) ||
            utf8.encode(jsonEncode(op)).length > 8192)
          bad();
        _candidateString(op['requestId'], 256, singleLine: true);
        if (op.containsKey('reasonCode'))
          _candidateString(op['reasonCode'], 256, singleLine: true);
        final candidate = candidates[op['candidateId']];
        if (candidate is! Map<String, dynamic> ||
            op['materialId'] != candidate['materialId'] ||
            op['sourceVersionId'] != candidate['materialVersionId'] ||
            op['sourceTextSha256'] != candidate['sourceTextSha256'] ||
            (op['inputRevision'] as int) > (candidate['revision'] as int) ||
            (op['englishEpoch'] as int) > (candidate['englishEpoch'] as int))
          bad();
        // Persisted operations and the durable owner choice are one atomic fact.
        // Losing the choice must not reopen legacy implicit text confirmation.
        if (candidate['narrationChoice'] is! Map<String, dynamic>) bad();
        final voice = NarrationCodec.decode(
          NarrationPayloadKind.voiceConfig,
          op['voiceConfig'],
        ) as NarrationVoiceConfig;
        final choice = NarrationCodec.decode(
          NarrationPayloadKind.processingChoice,
          op['processingChoice'],
        ) as NarrationProcessingChoice;
        if (voice.voiceConfigSha256 != op['voiceConfigSha256']) bad();
        final digest = NarrationCodec.sha256Of(
          NarrationPreparePayload(
            scope: scope,
            materialId: op['materialId'] as String,
            sourceVersionId: op['sourceVersionId'] as String,
            sourceTextSha256: op['sourceTextSha256'] as String,
            candidateId: op['candidateId'] as String,
            inputRevision: op['inputRevision'] as int,
            englishEpoch: op['englishEpoch'] as int,
            snapshotSha256: op['snapshotSha256'] as String,
            englishSha256: op['englishSha256'] as String,
            voiceConfigSha256: voice.voiceConfigSha256,
            processingChoice: choice,
          ),
        );
        final operationKey = NarrationCodec.sha256Of(
          NarrationSnapshotOperationKey(
            scope: scope,
            requestId: op['requestId'] as String,
            snapshotSha256: op['snapshotSha256'] as String,
          ),
        );
        if (digest != op['payloadDigest'] ||
            operationKey != op['snapshotOperationKey'] ||
            requests[_narrationRequestKey(op['requestId'] as String)] !=
                entry.key)
          bad();
        if (choice.networkPolicy ==
                NarrationNetworkPolicy.unknownEnginePublicSampleOnly &&
            (choice.usePurpose !=
                    NarrationUsePurpose.originalSyntheticPrivateTest ||
                op['englishSha256'] !=
                    NarrationCodec.sha256Of(
                      NarrationEnglishText(['We process only new partitions.']),
                    )))
          bad();
        final consent = consents[op['consentId']];
        if (consent is! Map<String, dynamic> ||
            !keys(consent, {
              'id',
              'operationId',
              'active',
              'epoch',
              'candidateId',
              'inputRevision',
              'englishEpoch',
              'englishSha256',
              'voiceConfigSha256',
            }, {}) ||
            consent['id'] != op['consentId'] ||
            consent['operationId'] != entry.key ||
            consent['active'] != op['activeConsent'] ||
            !unsigned(consent['epoch']) ||
            (consent['epoch'] as int) < (op['consentEpoch'] as int) ||
            [
              'candidateId',
              'inputRevision',
              'englishEpoch',
              'englishSha256',
              'voiceConfigSha256',
            ].any((key) => consent[key] != op[key]))
          bad();
        final intent = intents[entry.key];
        if (intent is! Map<String, dynamic> ||
            !keys(
              intent,
              {
                'operationId',
                'operationKey',
                'snapshotSha256',
                'byteLength',
                'phase',
              },
              {'artifactRef'},
            ) ||
            intent['operationId'] != entry.key ||
            intent['operationKey'] != operationKey ||
            intent['snapshotSha256'] != op['snapshotSha256'] ||
            intent['byteLength'] != op['snapshotByteLength'] ||
            !{'prepared', 'registered', 'cancelled'}.contains(intent['phase']))
          bad();
        if (op['snapshotReady'] == true) {
          if (!ref(op['snapshotRef'], op['snapshotSha256'] as String) ||
              (op['snapshotRef'] as Map)['byteLength'] !=
                  op['snapshotByteLength'] ||
              intent['phase'] != 'registered' ||
              jsonEncode(intent['artifactRef']) !=
                  jsonEncode(op['snapshotRef']))
            bad();
        } else if (op.containsKey('snapshotRef') ||
            intent.containsKey('artifactRef') ||
            intent['phase'] == 'registered')
          bad();
        if (op['activeConsent'] == true) {
          final local = candidate['narrationChoice'];
          if (!{
                'queued',
                if (schema >= 5) ...{'running', 'resultPrepared', 'attached'},
              }.contains(op['state']) ||
              op['snapshotReady'] != true ||
              consent['epoch'] != op['consentEpoch'] ||
              candidate['state'] != 'pendingReview' ||
              candidate['englishEpoch'] != op['englishEpoch'] ||
              local is! Map ||
              local['lastOperationId'] != entry.key ||
              NarrationCodec.sha256Of(
                    NarrationEnglishText(
                      _candidateSentenceViews(candidate['sentences'])
                          .map((s) => s.english),
                    ),
                  ) !=
                  op['englishSha256'])
            bad();
        } else if ({
          'queued',
          if (schema >= 5) ...{'running', 'resultPrepared', 'attached'},
        }.contains(op['state']))
          bad();
        if ({
          'preparing',
          'queued',
          'unknown',
          'cancelRequested',
          if (schema >= 5) ...{'running', 'resultPrepared', 'attached'},
        }.contains(op['state']))
          open++;
      }
      if (open > 16) bad();
      for (final candidate in candidates.values) {
        final c = candidate as Map<String, dynamic>;
        if (!c.containsKey('narrationChoice')) continue;
        final choice = c['narrationChoice'];
        if (choice is! Map<String, dynamic> ||
            !keys(choice, {
              'mode',
              'firstOperationId',
              'lastOperationId',
            }, {}) ||
            choice['mode'] != 'localOsTts' ||
            !id(choice['firstOperationId']) ||
            !id(choice['lastOperationId']))
          bad();
        for (final key in ['firstOperationId', 'lastOperationId']) {
          final op = ops[choice[key]];
          if (op is! Map || op['candidateId'] != c['id']) bad();
        }
      }
      for (final entry in requests.entries) {
        if (!sha(entry.key) ||
            !id(entry.value) ||
            !ops.containsKey(entry.value))
          bad();
      }
      for (final entry in consents.entries) {
        if (!id(entry.key) ||
            entry.value is! Map ||
            (entry.value as Map)['id'] != entry.key)
          bad();
      }
      for (final entry in intents.entries) {
        if (!id(entry.key) || !ops.containsKey(entry.key)) bad();
      }
      final confirmations =
          p['narrationTextOnlyConfirmations'] as Map<String, dynamic>;
      final versions = p['versions'] as Map<String, dynamic>;
      final referenced = <String>{};
      for (final raw in candidates.values) {
        final c = raw as Map<String, dynamic>;
        if (!c.containsKey('narrationTextOnlyConfirmationRef')) continue;
        final key = c['narrationTextOnlyConfirmationRef'];
        final v = versions[c['confirmedLearningVersionId']];
        if (key is! String ||
            !sha(key) ||
            !referenced.add(key) ||
            v is! Map<String, dynamic> ||
            !_textOnlyConfirmationProven(c, v, p))
          bad();
      }
      if (confirmations.length != referenced.length ||
          confirmations.keys.any((key) => !referenced.contains(key)))
        bad();
    } on FormatException {
      rethrow;
    } catch (_) {
      bad();
    }
  }

  /// Pure proof of an explicit owner text-only acknowledgement in this authority.
  /// A reference's existence alone never authorizes bypassing media confirmation.
  bool _textOnlyConfirmationProven(
    Map<String, dynamic> c,
    Map<String, dynamic> v,
    Map<String, dynamic> authority,
  ) {
    try {
      final key = c['narrationTextOnlyConfirmationRef'];
      final acks = authority['narrationTextOnlyConfirmations'];
      if (key is! String || acks is! Map<String, dynamic>) return false;
      final ack = acks[key];
      const fields = {
        'requestId',
        'payloadDigest',
        'purpose',
        'scopeId',
        'ownerId',
        'candidateId',
        'expectedRevision',
        'materialId',
        'sourceVersionId',
        'sourceTextSha256',
        'learningVersionId',
      };
      if (ack is! Map<String, dynamic> ||
          ack.length != fields.length ||
          ack.keys.any((name) => !fields.contains(name)))
        return false;
      final request = ack['requestId'];
      if (request is! String ||
          request.isEmpty ||
          utf8.encode(request).length > 256 ||
          request.contains(RegExp(r'[\r\n\u0000]')) ||
          key != _narrationRequestKey(request))
        return false;
      final revision = ack['expectedRevision'];
      if (revision is! int ||
          revision < 1 ||
          c['state'] != 'confirmed' ||
          c['revision'] != revision ||
          c['confirmedRevision'] != revision ||
          c['ownerId'] != trustedOwnerId ||
          authority['ownerId'] != trustedOwnerId ||
          ack['purpose'] != 'textOnly' ||
          ack['ownerId'] != trustedOwnerId ||
          ack['scopeId'] != authority['scopeId'] ||
          ack['candidateId'] != c['id'] ||
          ack['materialId'] != c['materialId'] ||
          ack['sourceVersionId'] != c['materialVersionId'] ||
          ack['sourceTextSha256'] != c['sourceTextSha256'] ||
          ack['learningVersionId'] != c['confirmedLearningVersionId'] ||
          ack['learningVersionId'] != v['id'] ||
          v['materialId'] != c['materialId'] ||
          v['materialVersionId'] != c['materialVersionId'] ||
          v['media'] != null)
        return false;
      final local = c['narrationChoice'];
      final operations = authority['narrationOperations'];
      if (local is! Map<String, dynamic> ||
          local['mode'] != 'localOsTts' ||
          operations is! Map<String, dynamic>)
        return false;
      for (final field in ['firstOperationId', 'lastOperationId']) {
        final id = local[field];
        final operation = operations[id];
        if (id is! String ||
            !FileLearningStore._ids.hasMatch(id) ||
            operation is! Map<String, dynamic> ||
            operation['id'] != id ||
            operation['candidateId'] != c['id'] ||
            operation['materialId'] != c['materialId'] ||
            operation['sourceVersionId'] != c['materialVersionId'] ||
            operation['sourceTextSha256'] != c['sourceTextSha256'])
          return false;
      }
      final provenance = v['textProvenance'];
      if (provenance is! Map || provenance['origin'] != 'external')
        return false;
      final external = provenance['external'];
      if (external is! Map ||
          external['candidateId'] != c['id'] ||
          external['candidateRevision'] != revision ||
          external['sourceTextSha256'] != c['sourceTextSha256'])
        return false;
      final scope = NarrationScope(
        scopeId: authority['scopeId'] as String,
        ownerId: trustedOwnerId,
      );
      return ack['payloadDigest'] ==
          NarrationCodec.sha256Of(
            NarrationTextOnlyConfirmation(
              scope: scope,
              candidateId: c['id'] as String,
              expectedRevision: revision,
            ),
          );
    } catch (_) {
      return false;
    }
  }
}
