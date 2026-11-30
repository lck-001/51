/// Pure, immutable narration data. These values and their hashes are not authority:
/// the trusted learning store supplies persisted scope, source and candidate facts.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;

import 'learning_core.dart' show LearningSentenceInput;

part 'src/narration_codec.dart';

enum NarrationErrorCode {
  invalidInput,
  invalidEncoding,
  unsupportedPayload,
  resourceUnavailable,
}

final class NarrationException implements Exception {
  const NarrationException(this.code);
  final NarrationErrorCode code;
  @override
  String toString() => 'NarrationException(${code.name})';
}

abstract final class NarrationContractLimits {
  static const maxSentences = 128;
  static const maxTextBytes = 100 * 1024;
  static const maxEncodedBytes = 1024 * 1024;
  static const maxVoiceConfigBytes = 2048;
  static const maxAudioBytes = 2 * 1024 * 1024;
  static const maxFrames = (maxAudioBytes - 44) ~/ 2;
}

enum NarrationPayloadKind {
  english,
  snapshot,
  voiceConfig,
  processingChoice,
  prepare,
  result,
  confirm,
  snapshotOperationKey,
  audioOperationKey,
  textOnlyConfirmation,
}

sealed class NarrationDigestValue {
  const NarrationDigestValue();
  NarrationPayloadKind get kind;
  List<Object?> _array();
}

final class NarrationScope {
  NarrationScope({required this.scopeId, required this.ownerId}) {
    _nText(scopeId, maxBytes: 256);
    _nText(ownerId, maxBytes: 256);
  }
  final String scopeId, ownerId;
}

final class NarrationEnglishText extends NarrationDigestValue {
  NarrationEnglishText(Iterable<String> value)
    : english = List<String>.unmodifiable(value) {
    _nEnglish(english);
  }
  final List<String> english;
  @override
  NarrationPayloadKind get kind => NarrationPayloadKind.english;
  @override
  List<Object?> _array() => List<Object?>.of(english);
}

final class NarrationSnapshot extends NarrationDigestValue {
  NarrationSnapshot({
    required this.scope,
    required this.materialId,
    required this.sourceVersionId,
    required this.sourceTextSha256,
    required this.candidateId,
    required this.inputRevision,
    required this.englishEpoch,
    required Iterable<LearningSentenceInput> sentences,
  }) : sentences = List<LearningSentenceInput>.unmodifiable(sentences) {
    for (final value in [materialId, sourceVersionId, candidateId]) {
      _nText(value, maxBytes: 256);
    }
    _nSha(sourceTextSha256);
    _nUnsigned(inputRevision);
    _nUnsigned(englishEpoch);
    _nSentences(this.sentences);
  }
  final NarrationScope scope;
  final String materialId, sourceVersionId, sourceTextSha256, candidateId;
  final int inputRevision, englishEpoch;
  final List<LearningSentenceInput> sentences;
  String get englishSha256 => NarrationCodec.sha256Of(
    NarrationEnglishText(sentences.map((value) => value.english)),
  );
  String get snapshotSha256 => NarrationCodec.sha256Of(this);
  @override
  NarrationPayloadKind get kind => NarrationPayloadKind.snapshot;
  @override
  List<Object?> _array() => [
    'shiyu.english-snapshot.v1',
    scope.scopeId,
    scope.ownerId,
    materialId,
    sourceVersionId,
    sourceTextSha256,
    candidateId,
    inputRevision,
    englishEpoch,
    [
      for (final value in sentences) [value.english, value.translation],
    ],
    englishSha256,
  ];
}

/// Provider/voice declarations are input binding, not certification of that
/// runtime, its rights, offline behavior, sound quality or pronunciation scoring.
final class NarrationVoiceConfig extends NarrationDigestValue {
  NarrationVoiceConfig({
    required this.engineFamily,
    required this.runtimeIdentity,
    required this.runtimeEvidenceSha256,
    required this.voiceId,
    required this.voiceName,
    required this.helperBuildSha256,
    this.rate = 0,
    this.volume = 100,
  }) {
    _nText(engineFamily, maxBytes: 256);
    _nText(runtimeIdentity, maxBytes: 512);
    _nText(voiceId, maxBytes: 1024);
    _nText(voiceName, maxBytes: 256);
    _nSha(runtimeEvidenceSha256);
    _nSha(helperBuildSha256);
    _nNeed(rate >= -10 && rate <= 10);
    _nNeed(volume >= 1 && volume <= 100);
    _nNeed(
      _nEncodeArray(_array(), kind).length <=
          NarrationContractLimits.maxVoiceConfigBytes,
    );
  }
  final String engineFamily,
      runtimeIdentity,
      runtimeEvidenceSha256,
      voiceId,
      voiceName,
      helperBuildSha256;
  final int rate, volume;
  String get locale => 'en-US';
  String get inputMode => 'plainText';
  String get outputApi => 'SetOutputToAudioStream';
  int get sampleRateHz => 16000;
  int get bitsPerSample => 16;
  int get channels => 1;
  String get voiceConfigSha256 => NarrationCodec.sha256Of(this);
  @override
  NarrationPayloadKind get kind => NarrationPayloadKind.voiceConfig;
  @override
  List<Object?> _array() => [
    'shiyu.narration.voice-config.v1',
    'localOsTts',
    engineFamily,
    runtimeIdentity,
    runtimeEvidenceSha256,
    voiceId,
    voiceName,
    locale,
    inputMode,
    rate,
    volume,
    outputApi,
    sampleRateHz,
    bitsPerSample,
    channels,
    'snapshot-sentence-order-no-text-rewrite-v1',
    'concat-complete-sentence-pcm-no-added-silence-v1',
    'cumulative-final-frames-ms-floor-v1',
    helperBuildSha256,
  ];
}

enum NarrationUsePurpose {
  originalSyntheticPrivateTest,
  ownerAuthorizedPrivateLearning,
}

enum NarrationNetworkPolicy {
  declaredNoNetworkNoCloud,
  unknownEnginePublicSampleOnly,
}

/// An explicit processing choice/disclosure, never proof that an engine is
/// offline. Unknown-network permission is restricted further by a trusted gate
/// checking the immutable snapshot against its approved public source tuple.
final class NarrationProcessingChoice extends NarrationDigestValue {
  NarrationProcessingChoice({
    required this.usePurpose,
    required this.rightsEvidence,
    required this.disclosureId,
    this.networkPolicy = NarrationNetworkPolicy.declaredNoNetworkNoCloud,
  }) {
    _nText(rightsEvidence, maxBytes: 1024);
    _nText(disclosureId, maxBytes: 256);
    _nNeed(
      networkPolicy != NarrationNetworkPolicy.unknownEnginePublicSampleOnly ||
          usePurpose == NarrationUsePurpose.originalSyntheticPrivateTest,
    );
  }
  final NarrationUsePurpose usePurpose;
  final NarrationNetworkPolicy networkPolicy;
  final String rightsEvidence, disclosureId;
  @override
  NarrationPayloadKind get kind => NarrationPayloadKind.processingChoice;
  @override
  List<Object?> _array() => [
    'shiyu.narration.processing-choice.v1',
    'prepare-narration-only',
    'local-os-file-only',
    'english-snapshot-only',
    'private-owner-only',
    switch (networkPolicy) {
      NarrationNetworkPolicy.declaredNoNetworkNoCloud => 'no-network-no-cloud',
      NarrationNetworkPolicy.unknownEnginePublicSampleOnly =>
        'engine-network-unknown-public-sample-only',
    },
    'no-new-charge',
    switch (usePurpose) {
      NarrationUsePurpose.originalSyntheticPrivateTest =>
        'original-synthetic-private-test',
      NarrationUsePurpose.ownerAuthorizedPrivateLearning =>
        'owner-authorized-private-learning',
    },
    rightsEvidence,
    disclosureId,
  ];
}

final class NarrationPreparePayload extends NarrationDigestValue {
  NarrationPreparePayload({
    required this.scope,
    required this.materialId,
    required this.sourceVersionId,
    required this.sourceTextSha256,
    required this.candidateId,
    required this.inputRevision,
    required this.englishEpoch,
    required this.snapshotSha256,
    required this.englishSha256,
    required this.voiceConfigSha256,
    required this.processingChoice,
  }) {
    for (final value in [materialId, sourceVersionId, candidateId]) {
      _nText(value, maxBytes: 256);
    }
    for (final value in [
      sourceTextSha256,
      snapshotSha256,
      englishSha256,
      voiceConfigSha256,
    ]) {
      _nSha(value);
    }
    _nUnsigned(inputRevision);
    _nUnsigned(englishEpoch);
  }
  factory NarrationPreparePayload.fromSnapshot({
    required NarrationSnapshot snapshot,
    required NarrationVoiceConfig voiceConfig,
    required NarrationProcessingChoice processingChoice,
  }) => NarrationPreparePayload(
    scope: snapshot.scope,
    materialId: snapshot.materialId,
    sourceVersionId: snapshot.sourceVersionId,
    sourceTextSha256: snapshot.sourceTextSha256,
    candidateId: snapshot.candidateId,
    inputRevision: snapshot.inputRevision,
    englishEpoch: snapshot.englishEpoch,
    snapshotSha256: snapshot.snapshotSha256,
    englishSha256: snapshot.englishSha256,
    voiceConfigSha256: voiceConfig.voiceConfigSha256,
    processingChoice: processingChoice,
  );
  final NarrationScope scope;
  final String materialId,
      sourceVersionId,
      sourceTextSha256,
      candidateId,
      snapshotSha256,
      englishSha256,
      voiceConfigSha256;
  final int inputRevision, englishEpoch;
  final NarrationProcessingChoice processingChoice;
  @override
  NarrationPayloadKind get kind => NarrationPayloadKind.prepare;
  @override
  List<Object?> _array() => [
    'shiyu.narration.prepare-payload.v1',
    scope.scopeId,
    scope.ownerId,
    materialId,
    sourceVersionId,
    sourceTextSha256,
    candidateId,
    inputRevision,
    englishEpoch,
    snapshotSha256,
    englishSha256,
    voiceConfigSha256,
    processingChoice._array(),
  ];
}

final class NarrationFrameRange {
  NarrationFrameRange({
    required this.index,
    required this.startFrame,
    required this.endFrame,
  }) {
    _nUnsigned(index);
    _nUnsigned(startFrame);
    _nUnsigned(endFrame);
    _nNeed(
      startFrame < endFrame && endFrame <= NarrationContractLimits.maxFrames,
    );
  }
  final int index, startFrame, endFrame;
  int get startMsFloor => startFrame * 1000 ~/ 16000;
  int get endMsFloor => endFrame * 1000 ~/ 16000;
}

final class NarrationResultPayload extends NarrationDigestValue {
  NarrationResultPayload({
    required this.scope,
    required this.operationId,
    required this.attemptId,
    required this.fence,
    required this.snapshotSha256,
    required this.consentId,
    required this.consentEpoch,
    required this.voiceConfigSha256,
    required this.audioSha256,
    required this.byteLength,
    required this.frameCount,
    required Iterable<NarrationFrameRange> timings,
    required this.actualEngineId,
    required this.actualVoiceId,
    required this.actualVoiceName,
  }) : timings = List<NarrationFrameRange>.unmodifiable(timings) {
    for (final value in [operationId, attemptId, consentId]) {
      _nText(value, maxBytes: 256);
    }
    for (final value in [snapshotSha256, voiceConfigSha256, audioSha256]) {
      _nSha(value);
    }
    for (final value in [actualEngineId, actualVoiceId, actualVoiceName]) {
      _nText(value, maxBytes: 1024);
    }
    _nUnsigned(fence);
    _nUnsigned(consentEpoch);
    _nUnsigned(frameCount);
    _nUnsigned(byteLength);
    _nNeed(
      frameCount > 0 &&
          frameCount <= NarrationContractLimits.maxFrames &&
          byteLength == 44 + frameCount * 2 &&
          byteLength <= NarrationContractLimits.maxAudioBytes,
    );
    _nNeed(
      this.timings.isNotEmpty &&
          this.timings.length <= NarrationContractLimits.maxSentences,
    );
    var previous = 0;
    for (var i = 0; i < this.timings.length; i++) {
      final value = this.timings[i];
      _nNeed(value.index == i && value.startFrame == previous);
      previous = value.endFrame;
    }
    _nNeed(previous == frameCount);
  }
  final NarrationScope scope;
  final String operationId,
      attemptId,
      snapshotSha256,
      consentId,
      voiceConfigSha256,
      audioSha256,
      actualEngineId,
      actualVoiceId,
      actualVoiceName;
  final int fence, consentEpoch, byteLength, frameCount;
  final List<NarrationFrameRange> timings;
  @override
  NarrationPayloadKind get kind => NarrationPayloadKind.result;
  @override
  List<Object?> _array() => [
    'shiyu.narration.result.v1',
    scope.scopeId,
    scope.ownerId,
    operationId,
    attemptId,
    fence,
    snapshotSha256,
    consentId,
    consentEpoch,
    voiceConfigSha256,
    audioSha256,
    byteLength,
    frameCount,
    16000,
    [
      for (final value in timings)
        [value.index, value.startFrame, value.endFrame],
    ],
    actualEngineId,
    actualVoiceId,
    actualVoiceName,
    'en-US',
  ];
}

final class NarrationConfirmPayload extends NarrationDigestValue {
  NarrationConfirmPayload({
    required this.scope,
    required this.candidateId,
    required this.currentRevision,
    required this.resultDigest,
  }) {
    _nText(candidateId, maxBytes: 256);
    _nUnsigned(currentRevision);
    _nSha(resultDigest);
  }
  final NarrationScope scope;
  final String candidateId, resultDigest;
  final int currentRevision;
  @override
  NarrationPayloadKind get kind => NarrationPayloadKind.confirm;
  @override
  List<Object?> _array() => [
    'shiyu.narration.confirm.v1',
    scope.scopeId,
    scope.ownerId,
    candidateId,
    currentRevision,
    resultDigest,
    'ready',
  ];
}

final class NarrationSnapshotOperationKey extends NarrationDigestValue {
  NarrationSnapshotOperationKey({
    required this.scope,
    required this.requestId,
    required this.snapshotSha256,
  }) {
    _nText(requestId, maxBytes: 256);
    _nSha(snapshotSha256);
  }
  final NarrationScope scope;
  final String requestId, snapshotSha256;
  @override
  NarrationPayloadKind get kind => NarrationPayloadKind.snapshotOperationKey;
  @override
  List<Object?> _array() => [
    'shiyu.narration.snapshot.v1',
    scope.scopeId,
    scope.ownerId,
    requestId,
    snapshotSha256,
  ];
}

final class NarrationAudioOperationKey extends NarrationDigestValue {
  NarrationAudioOperationKey({
    required this.scope,
    required this.operationId,
    required this.attemptId,
    required this.fence,
  }) {
    _nText(operationId, maxBytes: 256);
    _nText(attemptId, maxBytes: 256);
    _nUnsigned(fence);
  }
  final NarrationScope scope;
  final String operationId, attemptId;
  final int fence;
  @override
  NarrationPayloadKind get kind => NarrationPayloadKind.audioOperationKey;
  @override
  List<Object?> _array() => [
    'shiyu.narration.audio.v1',
    scope.scopeId,
    scope.ownerId,
    operationId,
    attemptId,
    fence,
  ];
}

/// Explicit owner-selected partial confirmation, never an implicit fallback.
final class NarrationTextOnlyConfirmation extends NarrationDigestValue {
  NarrationTextOnlyConfirmation({
    required this.scope,
    required this.candidateId,
    required this.expectedRevision,
  }) {
    _nText(candidateId, maxBytes: 256);
    _nUnsigned(expectedRevision);
  }
  final NarrationScope scope;
  final String candidateId;
  final int expectedRevision;
  @override
  NarrationPayloadKind get kind => NarrationPayloadKind.textOnlyConfirmation;
  @override
  List<Object?> _array() => [
    'shiyu.narration.confirm-text-only.v1',
    scope.scopeId,
    scope.ownerId,
    candidateId,
    expectedRevision,
    'textOnly',
  ];
}

final class NarrationPrepareRequest {
  NarrationPrepareRequest({
    required this.candidateId,
    required this.expectedRevision,
    required this.voiceConfig,
    required this.requestId,
    required this.processingChoice,
  }) {
    _nText(candidateId, maxBytes: 256);
    _nUnsigned(expectedRevision);
    _nText(requestId, maxBytes: 256);
  }
  final String candidateId, requestId;
  final int expectedRevision;
  final NarrationVoiceConfig voiceConfig;
  final NarrationProcessingChoice processingChoice;
}

enum NarrationOperationState {
  preparing,
  queued,
  running,
  resultPrepared,
  attached,
  blocked,
  failed,
  unknown,
  stale,
  cancelRequested,
  cancelled,
}

/// Historical request acknowledgement only. It does not certify a current
/// binding, resource availability, ready learning version or execution terminal.
final class NarrationReceipt {
  const NarrationReceipt({
    required this.requestId,
    required this.payloadDigest,
    required this.accepted,
    this.resultDigest,
  });
  final String requestId, payloadDigest;
  final bool accepted;
  final String? resultDigest;
}

final class NarrationOperationView {
  const NarrationOperationView({
    required this.operationId,
    required this.revision,
    required this.state,
    required this.currentlyApplicable,
    this.snapshotReady = false,
    this.activeConsent = false,
    this.historicalReceipt,
    this.resultReceipt,
    this.workerTerminal,
    this.snapshotSha256,
    this.inputRevision,
    this.englishEpoch,
    this.reasonCode,
  });
  final String operationId;
  final int revision;
  final NarrationOperationState state;
  final bool currentlyApplicable, snapshotReady, activeConsent;
  final NarrationReceipt? historicalReceipt;

  /// Historical result acceptance, independently of current applicability.
  /// Replaying this receipt never reattaches an invalidated binding.
  final NarrationReceipt? resultReceipt;

  /// True only with bound evidence that the actual worker and all its writers
  /// ended. This does not mean success. Null means no complete terminal proof;
  /// cancellation, failure state, a deadline or receipt alone cannot prove it.
  final bool? workerTerminal;
  final String? snapshotSha256, reasonCode;
  final int? inputRevision, englishEpoch;
}

/// The trusted runtime supplies this pure policy/resource check. External wire
/// declarations cannot inject it. It must inspect the actual immutable snapshot;
/// an asserted usePurpose is not authorization for private/production material.
abstract interface class NarrationResourceGate {
  Future<void> requireAvailable({
    required NarrationSnapshot snapshot,
    required NarrationVoiceConfig voiceConfig,
    required NarrationProcessingChoice processingChoice,
  });
}

final class UnavailableNarrationResourceGate implements NarrationResourceGate {
  const UnavailableNarrationResourceGate();
  @override
  Future<void> requireAvailable({
    required NarrationSnapshot snapshot,
    required NarrationVoiceConfig voiceConfig,
    required NarrationProcessingChoice processingChoice,
  }) async {
    throw const NarrationException(NarrationErrorCode.resourceUnavailable);
  }
}

abstract interface class NarrationFacade {
  Future<NarrationOperationView> prepare(NarrationPrepareRequest request);
  Future<NarrationOperationView> read(String operationId);
  Future<NarrationOperationView> cancel({
    required String operationId,
    required int expectedOperationRevision,
  });
}
