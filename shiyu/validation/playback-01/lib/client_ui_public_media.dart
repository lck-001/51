/// Read-only validation observations. No player command or Store authority.
library;

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:client_shell/client_shell.dart';
import 'package:learning_playback/learning_playback.dart';
import 'package:playback_core/playback_core.dart';

import 'client_ui_validation_root.dart';
import 'client_ui_wire.dart';

bool publicMediaEnabled(ClientUiRootPlan? plan) => publicMediaScopeMatches(
  enabled: const bool.fromEnvironment('SHIYU_N3_PUBLIC_NARRATION_ONLY'),
  debug: kDebugMode,
  windows: Platform.isWindows,
  plannedScope: const String.fromEnvironment('SHIYU_N3_PUBLIC_NARRATION_SCOPE'),
  runId: plan?.arguments.runId ?? '',
  basePath: plan?.basePath ?? '',
);

bool publicMediaScopeMatches({
  required bool enabled,
  required bool debug,
  required bool windows,
  required String plannedScope,
  required String runId,
  required String basePath,
}) =>
    enabled &&
    debug &&
    windows &&
    plannedScope == 'ui-73b9a610' &&
    runId == plannedScope &&
    basePath.endsWith(r'\.ui-runs-n3h');

Map<String, Object?> publicMediaSnapshot({
  required PlaybackSnapshot playback,
  required NarrationPreviewView preview,
  required LearningPlaybackSnapshot formal,
  required ClientPlaybackView reported,
  required bool hasNativeSource,
}) {
  final item = playback.item, token = playback.token;
  final previewToken = preview.snapshot?.token, formalToken = formal.token;
  final previewMatches =
      item != null &&
      NarrationPreviewCache.isPreviewItem(item) &&
      preview.candidateId != null &&
      previewToken != null &&
      token.sameSession(previewToken);
  final binding = formal.binding;
  final formalMatches =
      item != null &&
      binding != null &&
      formalToken != null &&
      token.sameSession(formalToken) &&
      item.ownerId == binding.ownerId &&
      item.itemId == binding.learningVersionId &&
      item.itemRevision == binding.mediaVersionId;
  final kind = !hasNativeSource
      ? 'none'
      : previewMatches
      ? 'preview'
      : formalMatches
      ? 'formal'
      : 'unknown';
  final facts = <String, Object?>{
    'schema': 'shiyu.n3.public-media.v1',
    'activeKind': kind,
    'token': item == null
        ? null
        : {
            'ownerId': token.ownerId,
            'itemId': token.itemId,
            'itemRevision': token.itemRevision,
            'generation': token.generation,
            'commandEpoch': token.commandEpoch,
          },
    'intent': playback.intent.name,
    'actual': playback.actual.name,
    'positionMs': playback.position.inMilliseconds,
    'durationMs': playback.duration?.inMilliseconds,
    'pendingSeek': playback.pendingSeek != null,
    'seekPositionApplied': playback.seekPositionApplied,
    'engineAvailable': playback.engineAvailable,
    'hostReady': playback.hostReady,
    'hasNativeSource': hasNativeSource,
    'formalVersionId': binding?.learningVersionId,
    'reportedLearningVersionId': reported.snapshot?.token == token
        ? reported.learningVersionId
        : null,
    'activePreviewCandidateId': hasNativeSource && previewMatches
        ? preview.candidateId
        : null,
    'previewPhase': preview.phase.name,
  };
  validatePublicMedia(facts);
  return facts;
}

/// Closed wire validation; never serialize raw native errors, paths or permits.
void validatePublicMedia(Object? value) {
  final m = uiObject(value, {
    'schema',
    'activeKind',
    'token',
    'intent',
    'actual',
    'positionMs',
    'durationMs',
    'pendingSeek',
    'seekPositionApplied',
    'engineAvailable',
    'hostReady',
    'hasNativeSource',
    'formalVersionId',
    'reportedLearningVersionId',
    'activePreviewCandidateId',
    'previewPhase',
  });
  uiNeed(
    m['schema'] == 'shiyu.n3.public-media.v1' &&
        {'none', 'preview', 'formal', 'unknown'}.contains(m['activeKind']),
    'media-schema',
  );
  uiNeed(
    PlaybackIntent.values.any((v) => v.name == m['intent']) &&
        PlaybackActual.values.any((v) => v.name == m['actual']) &&
        NarrationPreviewPhase.values.any((v) => v.name == m['previewPhase']),
    'media-state',
  );
  for (final key in ['positionMs', 'durationMs']) {
    uiNeed(
      (key == 'durationMs' && m[key] == null) || uiInt(m[key]),
      'media-time',
    );
  }
  for (final key in [
    'pendingSeek',
    'seekPositionApplied',
    'engineAvailable',
    'hostReady',
    'hasNativeSource',
  ]) {
    uiNeed(m[key] is bool, 'media-boolean');
  }
  for (final key in [
    'formalVersionId',
    'reportedLearningVersionId',
    'activePreviewCandidateId',
  ]) {
    uiNeed(
      m[key] == null ||
          m[key] is String &&
              RegExp(r'^[a-f0-9]{32}$').hasMatch(m[key] as String),
      'media-id',
    );
  }
  if (m['token'] != null) {
    final t = uiObject(m['token'], {
      'ownerId',
      'itemId',
      'itemRevision',
      'generation',
      'commandEpoch',
    });
    for (final key in ['ownerId', 'itemId', 'itemRevision']) {
      uiNeed(
        t[key] is String &&
            (t[key] as String).length <= 256 &&
            RegExp(r'^[A-Za-z0-9:_-]+$').hasMatch(t[key] as String),
        'media-token',
      );
    }
    uiNeed(
      uiInt(t['generation']) && uiInt(t['commandEpoch']),
      'media-token-epoch',
    );
  }
  uiNeed(
    (m['activeKind'] == 'none') == (m['hasNativeSource'] == false),
    'media-source-kind',
  );
  if (m['activeKind'] == 'preview') {
    uiNeed(
      m['token'] != null && m['activePreviewCandidateId'] != null,
      'media-preview-binding',
    );
  }
  if (m['activeKind'] == 'formal') {
    uiNeed(
      m['token'] != null && m['formalVersionId'] != null,
      'media-formal-binding',
    );
  }
}
