part of '../narration_contracts.dart';

Never _nFail([NarrationErrorCode code = NarrationErrorCode.invalidInput]) =>
    throw NarrationException(code);
void _nNeed(bool value) {
  if (!value) _nFail();
}

void _nUnsigned(int value) => _nNeed(value >= 0);
void _nUnicode(String value) {
  final units = value.codeUnits;
  for (var i = 0; i < units.length; i++) {
    final unit = units[i];
    if (unit >= 0xd800 && unit <= 0xdbff) {
      if (++i >= units.length || units[i] < 0xdc00 || units[i] > 0xdfff) {
        _nFail(NarrationErrorCode.invalidEncoding);
      }
    } else if (unit >= 0xdc00 && unit <= 0xdfff) {
      _nFail(NarrationErrorCode.invalidEncoding);
    }
  }
}

void _nText(String value, {int maxBytes = 1024, bool empty = false}) {
  _nUnicode(value);
  _nNeed((empty || value.isNotEmpty) && utf8.encode(value).length <= maxBytes);
}

void _nSha(String value) => _nNeed(RegExp(r'^[0-9a-f]{64}$').hasMatch(value));
void _nEnglish(List<String> value) {
  _nNeed(
    value.isNotEmpty && value.length <= NarrationContractLimits.maxSentences,
  );
  var bytes = 0;
  for (final text in value) {
    _nText(text, maxBytes: NarrationContractLimits.maxTextBytes);
    bytes += utf8.encode(text).length;
  }
  _nNeed(bytes <= NarrationContractLimits.maxTextBytes);
}

void _nSentences(List<LearningSentenceInput> value) {
  _nNeed(
    value.isNotEmpty && value.length <= NarrationContractLimits.maxSentences,
  );
  var bytes = 0;
  for (final sentence in value) {
    _nText(sentence.english, maxBytes: NarrationContractLimits.maxTextBytes);
    _nText(
      sentence.translation,
      maxBytes: NarrationContractLimits.maxTextBytes,
    );
    bytes +=
        utf8.encode(sentence.english).length +
        utf8.encode(sentence.translation).length;
  }
  _nNeed(bytes <= NarrationContractLimits.maxTextBytes);
}

void _nWriteString(StringBuffer out, String value) {
  _nUnicode(value);
  out.write('"');
  for (final unit in value.codeUnits) {
    switch (unit) {
      case 0x22:
        out.write(r'\"');
      case 0x5c:
        out.write(r'\\');
      case 0x08:
        out.write(r'\b');
      case 0x09:
        out.write(r'\t');
      case 0x0a:
        out.write(r'\n');
      case 0x0c:
        out.write(r'\f');
      case 0x0d:
        out.write(r'\r');
      default:
        if (unit < 0x20) {
          out.write('\\u${unit.toRadixString(16).padLeft(4, '0')}');
        } else {
          out.writeCharCode(unit);
        }
    }
  }
  out.write('"');
}

Uint8List _nEncodeArray(List<Object?> values, NarrationPayloadKind kind) {
  final out = StringBuffer();
  void visit(Object? value, List<int> path) {
    if (value is String) {
      _nWriteString(out, value);
      return;
    }
    if (value is int) {
      final rate =
          kind == NarrationPayloadKind.voiceConfig &&
          path.length == 1 &&
          path.single == 9;
      _nNeed(value >= 0 || (rate && value >= -10));
      out.write(value.toString());
      return;
    }
    if (value is List) {
      out.write('[');
      for (var i = 0; i < value.length; i++) {
        if (i > 0) out.write(',');
        visit(value[i], [...path, i]);
      }
      out.write(']');
      return;
    }
    _nFail(); // No maps, null, booleans or floating-point coercion.
  }

  visit(values, const []);
  final result = Uint8List.fromList(utf8.encode(out.toString()));
  _nNeed(result.length <= NarrationContractLimits.maxEncodedBytes);
  return result;
}

List<Object?> _nList(Object? value, {int? length}) {
  _nNeed(value is List && value.length <= NarrationContractLimits.maxSentences);
  final list = List<Object?>.of(value as List);
  if (length != null) _nNeed(list.length == length);
  return list;
}

String _nString(Object? value) {
  _nNeed(value is String);
  return value as String;
}

int _nInt(Object? value) {
  _nNeed(value is int);
  return value as int;
}

void _nFixed(List<Object?> value, int index, Object expected) {
  final actual = value[index];
  _nNeed(
    expected is int
        ? actual is int && actual == expected
        : actual is String && actual == expected,
  );
}

List<Object?> _nPurpose(Object? value, int length, String purpose) {
  final list = _nList(value, length: length);
  if (list[0] is! String || list[0] != purpose) {
    _nFail(NarrationErrorCode.unsupportedPayload);
  }
  return list;
}

NarrationScope _nScope(List<Object?> values) =>
    NarrationScope(scopeId: _nString(values[1]), ownerId: _nString(values[2]));

/// Canonical purpose-specific array codec. No IO, authority or provider effects.
/// encode/hash and decode share the same typed seam. decodeBytes additionally
/// rejects noncanonical JSON tokens (including -0, floats, exponent/whitespace,
/// redundant escaping and BOM); decode accepts already-parsed data, not tokens.
abstract final class NarrationCodec {
  static Uint8List encode(NarrationDigestValue value) =>
      _nEncodeArray(value._array(), value.kind);
  static String sha256Of(NarrationDigestValue value) =>
      crypto.sha256.convert(encode(value)).toString();
  static NarrationDigestValue decodeBytes(
    NarrationPayloadKind kind,
    List<int> bytes,
  ) {
    if (bytes.isEmpty ||
        bytes.length > NarrationContractLimits.maxEncodedBytes) {
      _nFail(NarrationErrorCode.invalidEncoding);
    }
    Object? decoded;
    try {
      decoded = jsonDecode(utf8.decode(bytes, allowMalformed: false));
    } on FormatException {
      _nFail(NarrationErrorCode.invalidEncoding);
    } on ArgumentError {
      _nFail(NarrationErrorCode.invalidEncoding);
    }
    final value = decode(kind, decoded);
    final canonical = encode(value);
    if (canonical.length != bytes.length) {
      _nFail(NarrationErrorCode.invalidEncoding);
    }
    for (var i = 0; i < canonical.length; i++) {
      if (canonical[i] != bytes[i]) _nFail(NarrationErrorCode.invalidEncoding);
    }
    return value;
  }

  static NarrationDigestValue decode(NarrationPayloadKind kind, Object? value) {
    switch (kind) {
      case NarrationPayloadKind.english:
        return NarrationEnglishText(_nList(value).map(_nString));
      case NarrationPayloadKind.snapshot:
        final a = _nPurpose(value, 11, 'shiyu.english-snapshot.v1');
        final sentences = _nList(a[9]).map((raw) {
          final pair = _nList(raw, length: 2);
          return LearningSentenceInput(
            english: _nString(pair[0]),
            translation: _nString(pair[1]),
          );
        });
        final snapshot = NarrationSnapshot(
          scope: _nScope(a),
          materialId: _nString(a[3]),
          sourceVersionId: _nString(a[4]),
          sourceTextSha256: _nString(a[5]),
          candidateId: _nString(a[6]),
          inputRevision: _nInt(a[7]),
          englishEpoch: _nInt(a[8]),
          sentences: sentences,
        );
        _nNeed(snapshot.englishSha256 == _nString(a[10]));
        return snapshot;
      case NarrationPayloadKind.voiceConfig:
        final a = _nPurpose(value, 19, 'shiyu.narration.voice-config.v1');
        for (final pair in <int, Object>{
          1: 'localOsTts',
          7: 'en-US',
          8: 'plainText',
          11: 'SetOutputToAudioStream',
          12: 16000,
          13: 16,
          14: 1,
          15: 'snapshot-sentence-order-no-text-rewrite-v1',
          16: 'concat-complete-sentence-pcm-no-added-silence-v1',
          17: 'cumulative-final-frames-ms-floor-v1',
        }.entries) {
          _nFixed(a, pair.key, pair.value);
        }
        return NarrationVoiceConfig(
          engineFamily: _nString(a[2]),
          runtimeIdentity: _nString(a[3]),
          runtimeEvidenceSha256: _nString(a[4]),
          voiceId: _nString(a[5]),
          voiceName: _nString(a[6]),
          rate: _nInt(a[9]),
          volume: _nInt(a[10]),
          helperBuildSha256: _nString(a[18]),
        );
      case NarrationPayloadKind.processingChoice:
        final a = _nPurpose(value, 10, 'shiyu.narration.processing-choice.v1');
        for (final pair in <int, Object>{
          1: 'prepare-narration-only',
          2: 'local-os-file-only',
          3: 'english-snapshot-only',
          4: 'private-owner-only',
          6: 'no-new-charge',
        }.entries) {
          _nFixed(a, pair.key, pair.value);
        }
        final network = switch (_nString(a[5])) {
          'no-network-no-cloud' =>
            NarrationNetworkPolicy.declaredNoNetworkNoCloud,
          'engine-network-unknown-public-sample-only' =>
            NarrationNetworkPolicy.unknownEnginePublicSampleOnly,
          _ => _nFail(),
        };
        final purpose = switch (_nString(a[7])) {
          'original-synthetic-private-test' =>
            NarrationUsePurpose.originalSyntheticPrivateTest,
          'owner-authorized-private-learning' =>
            NarrationUsePurpose.ownerAuthorizedPrivateLearning,
          _ => _nFail(),
        };
        return NarrationProcessingChoice(
          usePurpose: purpose,
          rightsEvidence: _nString(a[8]),
          disclosureId: _nString(a[9]),
          networkPolicy: network,
        );
      case NarrationPayloadKind.prepare:
        final a = _nPurpose(value, 13, 'shiyu.narration.prepare-payload.v1');
        return NarrationPreparePayload(
          scope: _nScope(a),
          materialId: _nString(a[3]),
          sourceVersionId: _nString(a[4]),
          sourceTextSha256: _nString(a[5]),
          candidateId: _nString(a[6]),
          inputRevision: _nInt(a[7]),
          englishEpoch: _nInt(a[8]),
          snapshotSha256: _nString(a[9]),
          englishSha256: _nString(a[10]),
          voiceConfigSha256: _nString(a[11]),
          processingChoice: decode(
            NarrationPayloadKind.processingChoice,
            a[12],
          ) as NarrationProcessingChoice,
        );
      case NarrationPayloadKind.result:
        final a = _nPurpose(value, 19, 'shiyu.narration.result.v1');
        _nFixed(a, 13, 16000);
        _nFixed(a, 18, 'en-US');
        final ranges = _nList(a[14]).map((raw) {
          final row = _nList(raw, length: 3);
          return NarrationFrameRange(
            index: _nInt(row[0]),
            startFrame: _nInt(row[1]),
            endFrame: _nInt(row[2]),
          );
        });
        return NarrationResultPayload(
          scope: _nScope(a),
          operationId: _nString(a[3]),
          attemptId: _nString(a[4]),
          fence: _nInt(a[5]),
          snapshotSha256: _nString(a[6]),
          consentId: _nString(a[7]),
          consentEpoch: _nInt(a[8]),
          voiceConfigSha256: _nString(a[9]),
          audioSha256: _nString(a[10]),
          byteLength: _nInt(a[11]),
          frameCount: _nInt(a[12]),
          timings: ranges,
          actualEngineId: _nString(a[15]),
          actualVoiceId: _nString(a[16]),
          actualVoiceName: _nString(a[17]),
        );
      case NarrationPayloadKind.confirm:
        final a = _nPurpose(value, 7, 'shiyu.narration.confirm.v1');
        _nFixed(a, 6, 'ready');
        return NarrationConfirmPayload(
          scope: _nScope(a),
          candidateId: _nString(a[3]),
          currentRevision: _nInt(a[4]),
          resultDigest: _nString(a[5]),
        );
      case NarrationPayloadKind.snapshotOperationKey:
        final a = _nPurpose(value, 5, 'shiyu.narration.snapshot.v1');
        return NarrationSnapshotOperationKey(
          scope: _nScope(a),
          requestId: _nString(a[3]),
          snapshotSha256: _nString(a[4]),
        );
      case NarrationPayloadKind.textOnlyConfirmation:
        final a = _nPurpose(value, 6, 'shiyu.narration.confirm-text-only.v1');
        _nFixed(a, 5, 'textOnly');
        return NarrationTextOnlyConfirmation(
          scope: _nScope(a),
          candidateId: _nString(a[3]),
          expectedRevision: _nInt(a[4]),
        );
      case NarrationPayloadKind.audioOperationKey:
        final a = _nPurpose(value, 6, 'shiyu.narration.audio.v1');
        return NarrationAudioOperationKey(
          scope: _nScope(a),
          operationId: _nString(a[3]),
          attemptId: _nString(a[4]),
          fence: _nInt(a[5]),
        );
    }
  }
}
