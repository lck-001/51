/// Trusted runtime data, not a public result submission or authority API.
library;

import 'dart:convert';
import 'dart:async';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as dispatch_hashes;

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

/// Trusted-owner evidence of an unstarted dispatch, never a process-exit claim.
/// Construction alone is not proof; the installed verifier must bind the same
/// retained owner/scope/input/source objects and sealed, settled observation.
final class NarrationNotStartedEvidence {
  NarrationNotStartedEvidence({
    required this.input,
    required this.requestSha256,
    required this.brokerSourceSha256,
    required this.ownerContextSha256,
    required this.proofSha256,
    required this.sealed,
    required this.nativeEntered,
    required this.requestSettled,
    required this.writersAdmitted,
    required this.transportSettled,
  }) {
    for (final value in [
      requestSha256,
      brokerSourceSha256,
      ownerContextSha256,
      proofSha256,
    ]) {
      _executionSha(value);
    }
    _executionNeed(
      sealed &&
          !nativeEntered &&
          requestSettled &&
          !writersAdmitted &&
          transportSettled,
    );
  }
  final NarrationWorkerInput input;
  final String requestSha256,
      brokerSourceSha256,
      ownerContextSha256,
      proofSha256;
  final bool sealed,
      nativeEntered,
      requestSettled,
      writersAdmitted,
      transportSettled;
  Map<String, dynamic> get dispatchBinding => {
    'scopeId': input.scope.scopeId,
    'ownerId': input.scope.ownerId,
    'operationId': input.operationId,
    'operationRevision': input.operationRevision,
    'runId': input.runId,
    'attemptId': input.attemptId,
    'fence': input.fence,
    'consentId': input.consentId,
    'consentEpoch': input.consentEpoch,
    'materialId': input.materialId,
    'sourceVersionId': input.sourceVersionId,
    'sourceTextSha256': input.sourceTextSha256,
    'candidateId': input.candidateId,
    'inputRevision': input.inputRevision,
    'englishEpoch': input.englishEpoch,
    'snapshotSha256': input.snapshotSha256,
    'englishSha256': input.englishSha256,
    'voiceConfigSha256': input.voiceConfig.voiceConfigSha256,
    'workerBuildSha256': input.voiceConfig.helperBuildSha256,
  };
  Map<String, dynamic> toRecord() => {
    'kind': 'notStarted',
    'version': 1,
    'dispatchBinding': dispatchBinding,
    'dispatchBindingSha256': bindingDigest(dispatchBinding),
    'requestSha256': requestSha256,
    'brokerSourceSha256': brokerSourceSha256,
    'ownerContextSha256': ownerContextSha256,
    'proofSha256': proofSha256,
    'sealed': sealed,
    'nativeEntered': nativeEntered,
    'requestSettled': requestSettled,
    'writersAdmitted': writersAdmitted,
    'transportSettled': transportSettled,
  };
  static String bindingDigest(Map<String, dynamic> binding) {
    final keys = binding.keys.toList()..sort();
    return dispatch_hashes.sha256
        .convert(
          utf8.encode(jsonEncode({for (final key in keys) key: binding[key]})),
        )
        .toString();
  }
}

abstract interface class NarrationNotStartedVerifier {
  /// Must verify original dispatch values/request SHA and trusted historical owner/source events plus current physical G1 handoff, not
  /// file absence. The proof and pins remain retained through the Store commit.
  Future<void> verify(NarrationNotStartedEvidence evidence);
}

abstract interface class NarrationNotStartedEvidenceFactory {
  /// Owner-only causal attestation, never inferred from an absent ledger/file.
  Future<NarrationNotStartedEvidence> attest({
    required NarrationWorkerInput input,
    required String requestSha256,
    required String responseSha256,
  });
}

final class NarrationNotStarted implements Exception {
  const NarrationNotStarted(this.evidence);
  final NarrationNotStartedEvidence evidence;
}

/// Snapshot, not a success/authority/cleanup receipt. Historical errors remain.
final class NarrationDrainReport {
  NarrationDrainReport({
    required this.quiescent,
    required this.admissionSealed,
    required this.pendingLifetimes,
    required Iterable<String> unresolvedOperations,
    required Iterable<AsyncError> historicalErrors,
  }) : unresolvedOperations = List.unmodifiable(unresolvedOperations),
       historicalErrors = List.unmodifiable(historicalErrors);
  final bool quiescent;
  final bool admissionSealed;
  final int pendingLifetimes;
  final List<String> unresolvedOperations;
  final List<AsyncError> historicalErrors;
  bool get coreDrainSettled => admissionSealed && quiescent;
  bool get semanticallySettled => unresolvedOperations.isEmpty;
  bool get settledWithHistoricalErrors =>
      coreDrainSettled && historicalErrors.isNotEmpty;
  bool get businessSucceeded => false;
}

/// Opaque, issued only by this live Store's queue; not a JSON authorization.
abstract interface class NarrationClosePermit {}

abstract interface class NarrationStoreCloseReceipt {
  NarrationDrainReport get report;
  bool get semanticReconciled;
}

/// Owner-only close intent. The descriptor is not proof; Core invokes the
/// installed original-owner verifier and mints a private queue-bound permit.
final class NarrationFailureCloseIntent {
  const NarrationFailureCloseIntent({
    required this.operationId,
    required this.expectedOperationRevision,
    required this.expectedCurrentFence,
    required this.evidence,
  });
  final String operationId;
  final int expectedOperationRevision, expectedCurrentFence;
  final NarrationNotStartedEvidence evidence;
}

/// Current exclusive G1 authority, supplied by the trusted owner. A boolean or
/// serialized descriptor is not an implementation. No default adapter exists.
abstract interface class NarrationRestrictedRecoveryAuthority {
  String get ownerBindingSha256;
  void retainRecovery(Object recovery);
  Future<void> verifyExclusiveG1({
    required String learningRoot,
    required String ownerId,
  });

  /// CREATE_NEW under the held physical root. Retain any uncertain handles even
  /// if creation throws. Never overwrite an existing path.
  Future<NarrationOwnedRecoveryHold> createDerivedHold({
    required String path,
    required Uint8List bytes,
  });
}

abstract interface class NarrationOwnedRecoveryHold {
  /// Check the SAME held file identity and exact original bytes, not absence.
  Future<void> verifyOriginal({required String expectedSha256});

  /// Remove only that original file. Return only after definite completion.
  Future<void> removeOriginal();
  Future<void> closeKnown();
}

final class NarrationRecoveryTarget {
  NarrationRecoveryTarget({
    required this.scope,
    required this.operationId,
    required this.runId,
    required this.expectedRevision,
    required this.expectedCurrentFence,
    required this.requestSha256,
    required this.ownerBindingSha256,
  }) {
    for (final id in [scope.scopeId, operationId, runId]) {
      _executionId(id);
    }
    _executionSha(requestSha256);
    _executionSha(ownerBindingSha256);
    _executionNeed(expectedRevision > 0 && expectedCurrentFence > 0);
  }
  final NarrationScope scope;
  final String operationId, runId, requestSha256, ownerBindingSha256;
  final int expectedRevision, expectedCurrentFence;
}

final class NarrationRecoveryOperationView {
  const NarrationRecoveryOperationView({
    required this.operationId,
    required this.runId,
    required this.revision,
    required this.fence,
    required this.state,
    required this.logicalHoldRetained,
    required this.durableCommit,
    required this.uncertainIO,
  });
  final String operationId, runId;
  final int revision, fence;
  final NarrationOperationState state;

  /// Logical hold not released. After an IO-unknown this is not a claim about
  /// physical file presence; original G1/pins must remain retained.
  final bool logicalHoldRetained, durableCommit, uncertainIO;
}

final class NarrationRestrictedRecoveryResult {
  const NarrationRestrictedRecoveryResult({
    required this.operation,
    required this.holdRemoved,
  });
  final NarrationRecoveryOperationView operation;
  final bool holdRemoved;
  bool get budgetChanged => false;
}

final class NarrationRestrictedRecoveryClose {
  const NarrationRestrictedRecoveryClose({
    required this.holdReleaseConfirmed,
    required this.durableCommit,
  });
  final bool holdReleaseConfirmed, durableCommit;
  bool get authorityReleased => false;
}

abstract interface class NarrationRestrictedRecovery {
  Future<NarrationRecoveryOperationView> read();
  Future<NarrationRestrictedRecoveryResult> reconcile(
    NarrationNotStartedEvidence evidence,
  );
  Future<NarrationRestrictedRecoveryClose> close();
}

final class NarrationRestrictedRecoveryOpenFailure implements Exception {
  const NarrationRestrictedRecoveryOpenFailure(
    this.error,
    this.stack,
    this.retainedRecovery,
  );
  final Object error;
  final StackTrace stack;
  final NarrationRestrictedRecovery retainedRecovery;
}

abstract interface class NarrationRecoveryCloseObserver {
  void acknowledgeClosed(
    NarrationRestrictedRecovery recovery,
    NarrationRestrictedRecoveryClose receipt,
  );
}
