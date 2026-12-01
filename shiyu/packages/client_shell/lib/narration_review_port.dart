import 'package:flutter/foundation.dart';
import 'package:learning_core/learning_core.dart';
import 'package:playback_core/playback_core.dart';

/// Display availability only: configured does not grant access to private data.
enum NarrationServiceAvailability { unavailable, configured }

enum NarrationPreviewPhase { idle, opening, ready, stopping, unknown, failed }

/// Actual owner/player observations only; ready is not a formal learning ACK.
final class NarrationPreviewView {
  const NarrationPreviewView({
    this.phase = NarrationPreviewPhase.idle,
    this.candidateId,
    this.viewId,
    this.snapshot,
    this.errorMessage,
  });
  final NarrationPreviewPhase phase;
  final String? candidateId, viewId;
  final PlaybackSnapshot? snapshot;
  final String? errorMessage;
}

final class NarrationReviewView {
  const NarrationReviewView({
    required this.readonlyState,
    this.commandBusy = false,
    this.previewEnabled = false,
    this.preview = const NarrationPreviewView(),
    this.errorMessage,
    this.availability = NarrationServiceAvailability.unavailable,
  });
  final CandidateNarrationProjection readonlyState;
  final bool commandBusy, previewEnabled;
  final NarrationPreviewView preview;
  final String? errorMessage;
  final NarrationServiceAvailability availability;
}

/// Owner-managed session. Widgets never choose voices, policy, or request IDs.
abstract interface class NarrationReviewPort {
  Future<NarrationReviewSession> openCandidate(String candidateId);
}

abstract interface class NarrationReviewSession {
  ValueListenable<NarrationReviewView> get view;
  Future<void> refresh();
  Future<void> save({
    required int expectedRevision,
    required List<LearningSentenceInput> sentences,
  });
  Future<void> prepareSavedNarration();
  Future<void> cancelCurrent();
  Future<void> confirmTextOnly();
  Future<void> confirmReady();
  Future<void> confirmExistingMedia();
  Future<void> reject();
  Future<void> previewStart();
  Future<void> previewPlay();
  Future<void> previewPause();
  Future<void> previewStop();
  Future<void> previewSeek(Duration position);

  /// Synchronously seals this view's preview before asynchronous stopping.
  /// Returning to clean never starts playback by itself.
  void editingChanged(bool dirty);

  /// Unsubscribe this view, without cancelling generation or retiring the owner.
  void disposeView();
}
