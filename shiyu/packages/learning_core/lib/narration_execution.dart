/// Trusted runtime data, not a public result submission or authority API.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'narration_contracts.dart';

/// Only an owner-installed adapter implements this interface. Every completion,
/// including errors, must follow real process/stream/writer termination. Unknown
/// termination keeps this Future pending and retains the owned native resources.
abstract interface class NarrationWorker {
  Future<NarrationWorkerOutput> run(
    NarrationWorkerInput input, {
    required Future<void> stopRequested,
  });
}

final class NarrationWorkerInput {
  NarrationWorkerInput({
    required this.scope,
    required this.operationId,
    required this.operationRevision,
    required this.attemptId,
    required this.fence,
    required this.consentId,
    required this.consentEpoch,
    required this.runId,
    required this.materialId,
    required this.sourceVersionId,
    required this.sourceTextSha256,
    required this.candidateId,
    required this.inputRevision,
    required this.englishEpoch,
    required this.snapshotSha256,
    required this.englishSha256,
    required Iterable<String> englishSentences,
    required this.voiceConfig,
    required this.processingChoice,
  }) : englishSentences = List<String>.unmodifiable(englishSentences) {
    for (final id in [
      scope.scopeId,
      operationId,
      attemptId,
      consentId,
      runId,
      materialId,
      sourceVersionId,
      candidateId,
    ]) {
      _executionId(id);
    }
    for (final sha in [sourceTextSha256, snapshotSha256, englishSha256]) {
      _executionSha(sha);
    }
    _executionNeed(
      operationRevision > 0 &&
          inputRevision > 0 &&
          fence > 0 &&
          consentEpoch >= 0 &&
          englishEpoch >= 0,
    );
    final text = NarrationEnglishText(this.englishSentences);
    _executionNeed(NarrationCodec.sha256Of(text) == englishSha256);
    // Enforce the existing aggregate canonical encoding bound as well.
    NarrationCodec.encode(text);
  }
  final NarrationScope scope;
  final String operationId,
      attemptId,
      consentId,
      runId,
      materialId,
      sourceVersionId,
      sourceTextSha256,
      candidateId,
      snapshotSha256,
      englishSha256;
  final int operationRevision, fence, consentEpoch, inputRevision, englishEpoch;
  final List<String> englishSentences;
  final NarrationVoiceConfig voiceConfig;
  final NarrationProcessingChoice processingChoice;
}

/// Values collected from this run by a trusted adapter. Construction is not
/// proof: the store compares the run/build and requires every terminal fact.
final class NarrationWorkerTerminalEvidence {
  NarrationWorkerTerminalEvidence({
    required this.runId,
    required this.workerBuildSha256,
    required this.processExitCode,
    required this.processExited,
    required this.stdoutEof,
    required this.stderrEof,
    required this.outputClosed,
    required this.writersSettled,
  }) {
    _executionId(runId);
    _executionSha(workerBuildSha256);
  }
  final String runId, workerBuildSha256;
  final int processExitCode;
  final bool processExited, stdoutEof, stderrEof, outputClosed, writersSettled;

  bool get isSuccessfulTerminal =>
      processExitCode == 0 &&
      processExited &&
      stdoutEof &&
      stderrEof &&
      outputClosed &&
      writersSettled;

  Map<String, dynamic> toRecord() => {
    'runId': runId,
    'workerBuildSha256': workerBuildSha256,
    'processExitCode': processExitCode,
    'processExited': processExited,
    'stdoutEof': stdoutEof,
    'stderrEof': stderrEof,
    'outputClosed': outputClosed,
    'writersSettled': writersSettled,
  };
}

final class NarrationWorkerOutput {
  NarrationWorkerOutput({
    required Uint8List wavBytes,
    required this.actualEngineId,
    required this.actualVoiceId,
    required this.actualVoiceName,
    required this.actualCulture,
    required this.terminalEvidence,
  }) : _wavBytes = Uint8List.fromList(wavBytes) {
    _executionNeed(
      _wavBytes.length >= 44 &&
          _wavBytes.length <= NarrationContractLimits.maxAudioBytes,
    );
    for (final text in [actualEngineId, actualVoiceId, actualVoiceName]) {
      _executionText(text, 1024);
    }
    _executionNeed(actualCulture == 'en-US');
    // PCM/WAV validity, hash, frames and current authority are independently
    // checked by the store; this value does not certify any of those facts.
  }
  final Uint8List _wavBytes;
  Uint8List get wavBytes => Uint8List.fromList(_wavBytes);
  final String actualEngineId, actualVoiceId, actualVoiceName, actualCulture;
  final NarrationWorkerTerminalEvidence terminalEvidence;
}

/// Immutable media-only provenance. Actual audio reference/timings live in the
/// version's media record; the store verifies this evidence against its journal.
final class NarrationMediaEvidence {
  NarrationMediaEvidence({
    required this.scope,
    required this.operationId,
    required this.attemptId,
    required this.fence,
    required this.runId,
    required this.resultDigest,
    required this.inputRevision,
    required this.attachedRevision,
    required this.englishEpoch,
    required this.englishSha256,
    required this.snapshotSha256,
    required this.voiceConfigSha256,
    required this.sourceTextSha256,
    required this.actualEngineId,
    required this.actualVoiceId,
    required this.actualVoiceName,
    required this.actualCulture,
  }) {
    for (final id in [scope.scopeId, operationId, attemptId, runId]) {
      _executionId(id);
    }
    for (final sha in [
      resultDigest,
      englishSha256,
      snapshotSha256,
      voiceConfigSha256,
      sourceTextSha256,
    ]) {
      _executionSha(sha);
    }
    _executionNeed(
      fence > 0 &&
          inputRevision > 0 &&
          attachedRevision > inputRevision &&
          englishEpoch >= 0,
    );
    for (final text in [actualEngineId, actualVoiceId, actualVoiceName]) {
      _executionText(text, 1024);
    }
    _executionNeed(actualCulture == 'en-US');
  }
  final NarrationScope scope;
  final String operationId,
      attemptId,
      runId,
      resultDigest,
      englishSha256,
      snapshotSha256,
      voiceConfigSha256,
      sourceTextSha256,
      actualEngineId,
      actualVoiceId,
      actualVoiceName,
      actualCulture;
  final int fence, inputRevision, attachedRevision, englishEpoch;

  Map<String, dynamic> toRecord() => {
    'scopeId': scope.scopeId,
    'ownerId': scope.ownerId,
    'operationId': operationId,
    'attemptId': attemptId,
    'fence': fence,
    'runId': runId,
    'resultDigest': resultDigest,
    'inputRevision': inputRevision,
    'attachedRevision': attachedRevision,
    'englishEpoch': englishEpoch,
    'englishSha256': englishSha256,
    'snapshotSha256': snapshotSha256,
    'voiceConfigSha256': voiceConfigSha256,
    'sourceTextSha256': sourceTextSha256,
    'actualEngineId': actualEngineId,
    'actualVoiceId': actualVoiceId,
    'actualVoiceName': actualVoiceName,
    'actualCulture': actualCulture,
  };
}

void _executionNeed(bool condition) {
  if (!condition)
    throw const NarrationException(NarrationErrorCode.invalidInput);
}

void _executionId(String value) =>
    _executionNeed(RegExp(r'^[0-9a-f]{32}$').hasMatch(value));
void _executionSha(String value) =>
    _executionNeed(RegExp(r'^[0-9a-f]{64}$').hasMatch(value));
void _executionText(String value, int maxBytes) {
  // Reuse existing Unicode scalar validation without adding digest purposes.
  NarrationCodec.encode(NarrationEnglishText([value]));
  _executionNeed(utf8.encode(value).length <= maxBytes);
}
