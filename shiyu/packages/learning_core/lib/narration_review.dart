/// Owner-only review projections. These values never replace Store authority.
library;

import 'dart:typed_data';

import 'learning_core.dart' show LearningCandidate;
import 'narration_contracts.dart';

enum NarrationReviewSelection { externalB2, localOsTts, textOnly }

enum NarrationConfirmationKind { legacy, textOnly, ready }

final class CandidateNarrationProjection {
  const CandidateNarrationProjection({
    required this.scope,
    required this.candidate,
    required this.hasDurableLocalChoice,
    this.hasRunAdmission = false,
    this.completedResultReady = false,
    this.selection,
    this.operation,
    this.resultDigest,
    this.attachedRevision,
    this.confirmedVersionId,
    this.confirmationKind,
    this.confirmationReceipt,
  });
  final NarrationScope scope;
  final LearningCandidate candidate;
  final NarrationReviewSelection? selection;
  final bool hasDurableLocalChoice;

  /// The selected operation durably admitted a run; this is not proof that a
  /// native process started or terminated. No admission means none could start.
  final bool hasRunAdmission;

  /// Advisory read/confirmation qualification for a durable completed result.
  /// It grants no worker execution or consent; preview still needs a Store permit.
  final bool completedResultReady;
  final NarrationOperationView? operation;
  final String? resultDigest, confirmedVersionId;
  final int? attachedRevision;
  final NarrationConfirmationKind? confirmationKind;
  final NarrationReceipt? confirmationReceipt;
}

/// Opaque owner capability: implementations supplied by callers grant nothing.
/// The issuing Store validates its own private implementation and identity.
abstract interface class NarrationPreviewPermit {
  NarrationScope get scope;
  String get candidateId;
  int get candidateRevision;
  String get resultDigest;
}

/// Verified readback for a private owner cache. A constructed value alone cannot
/// authorize a player; the owner revalidates the issued permit and session token.
final class NarrationPreviewAudio {
  NarrationPreviewAudio({
    required this.permit,
    required Uint8List wavBytes,
    required this.audioSha256,
    required this.frameCount,
    required Iterable<NarrationFrameRange> timings,
  }) : _wavBytes = Uint8List.fromList(wavBytes),
       timings = List<NarrationFrameRange>.unmodifiable(timings) {
    if (!RegExp(r'^[0-9a-f]{64}$').hasMatch(audioSha256) ||
        frameCount <= 0 ||
        frameCount > NarrationContractLimits.maxFrames ||
        _wavBytes.length != 44 + frameCount * 2 ||
        _wavBytes.length > NarrationContractLimits.maxAudioBytes ||
        this.timings.isEmpty ||
        this.timings.length > NarrationContractLimits.maxSentences) {
      throw const NarrationException(NarrationErrorCode.invalidInput);
    }
    var previous = 0;
    for (var i = 0; i < this.timings.length; i++) {
      final t = this.timings[i];
      if (t.index != i || t.startFrame != previous) {
        throw const NarrationException(NarrationErrorCode.invalidInput);
      }
      previous = t.endFrame;
    }
    if (previous != frameCount)
      throw const NarrationException(NarrationErrorCode.invalidInput);
  }
  final NarrationPreviewPermit permit;
  final Uint8List _wavBytes;
  Uint8List get wavBytes => Uint8List.fromList(_wavBytes);
  final String audioSha256;
  final int frameCount;
  final List<NarrationFrameRange> timings;
}
