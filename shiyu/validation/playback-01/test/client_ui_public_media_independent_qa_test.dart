// Independent observation-contract tests. No Native App, HTTP or player.
import 'package:client_shell/client_shell.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:learning_core/learning_core.dart';
import 'package:learning_playback/learning_playback.dart';
import 'package:playback_core/playback_core.dart';
import 'package:shiyu_playback_probe/client_ui_public_media.dart';

import 'client_ui_public_media_test.dart' as author;

void main() {
  test('no source never claims preview identity but preserves literal observed position', () {
    final s = author.observed();
    final facts = publicMediaSnapshot(
      playback: s,
      preview: NarrationPreviewView(
        phase: NarrationPreviewPhase.unknown,
        candidateId: 'a' * 32,
        snapshot: s,
      ),
      formal: author.idleFormal,
      reported: const ClientPlaybackView(),
      hasNativeSource: false,
    );
    expect(facts['activeKind'], 'none');
    expect(facts['activePreviewCandidateId'], isNull);
    expect(facts['positionMs'], 650);
    expect(facts['actual'], 'paused');
    expect(facts['previewPhase'], 'unknown');
    expect(facts['formalVersionId'], isNull);
    expect(facts['reportedLearningVersionId'], isNull);
  });

  test('same session newer command remains preview but stale runtime exact token is null', () {
    final old = author.observed(epoch: 3), now = author.observed(epoch: 4);
    final facts = publicMediaSnapshot(
      playback: now,
      preview: NarrationPreviewView(
        phase: NarrationPreviewPhase.stopping,
        candidateId: 'a' * 32,
        snapshot: old,
      ),
      formal: author.idleFormal,
      reported: ClientPlaybackView(learningVersionId: 'b' * 32, snapshot: old),
      hasNativeSource: true,
    );
    expect(facts['activeKind'], 'preview');
    expect(facts['previewPhase'], 'stopping');
    expect(facts['reportedLearningVersionId'], isNull);
    expect((facts['token'] as Map)['commandEpoch'], 4);
  });

  test('foreign formal media binding is unknown without relabelling current source', () {
    final s = author.observed(item: 'b' * 32);
    final facts = publicMediaSnapshot(
      playback: s,
      preview: const NarrationPreviewView(),
      formal: LearningPlaybackSnapshot(
        phase: LearningPlaybackPhase.ready,
        checkpointRevision: 2,
        checkpointRestored: true,
        token: s.token,
        binding: LearningBinding(
          ownerId: 'other-owner',
          materialId: 'c' * 32,
          materialVersionId: 'd' * 32,
          learningVersionId: 'b' * 32,
          mediaVersionId: s.itemRevision,
        ),
      ),
      reported: const ClientPlaybackView(),
      hasNativeSource: true,
    );
    expect(facts['activeKind'], 'unknown');
    // This is coordinator's raw binding, not a promise of active/UI selection.
    expect(facts['formalVersionId'], 'b' * 32);
    expect(facts['reportedLearningVersionId'], isNull);
    expect(facts['activePreviewCandidateId'], isNull);
  });

  test('unknown source may have no token and no duration; never substitutes a ready token', () {
    final s = author.observed();
    final unknown = PlaybackSnapshot(
      item: null,
      token: s.token,
      intent: PlaybackIntent.stopped,
      actual: PlaybackActual.failed,
      pauseCauses: {},
      resources: {},
      requiresFreshPlay: true,
      foreground: true,
      position: Duration.zero,
      duration: null,
      rate: 1,
      capabilities: const PlaybackCapabilities(),
      pendingSeek: PendingSeek(
        requestId: 5,
        target: const Duration(milliseconds: 400),
        token: s.token,
      ),
      error: r'private C:\not-for-wire',
      hostReady: false,
      captureEpoch: 0,
      seekPositionApplied: false,
      seekFrameReady: false,
      engineAvailable: false,
    );
    final facts = publicMediaSnapshot(
      playback: unknown,
      preview: const NarrationPreviewView(),
      formal: author.idleFormal,
      reported: const ClientPlaybackView(),
      hasNativeSource: true,
    );
    expect(facts['activeKind'], 'unknown');
    expect(facts['token'], isNull);
    expect(facts['durationMs'], isNull);
    expect(facts['pendingSeek'], true);
    expect(facts['engineAvailable'], false);
    expect(facts['hostReady'], false);
    expect(facts.toString(), isNot(contains('not-for-wire')));
  });

  test('cross-field wire minimums reject forged preview formal and no-source classifications', () {
    final facts = publicMediaSnapshot(
      playback: author.observed(),
      preview: const NarrationPreviewView(),
      formal: author.idleFormal,
      reported: const ClientPlaybackView(),
      hasNativeSource: true,
    );
    for (final bad in [
      {...facts, 'activeKind': 'none'},
      {...facts, 'activeKind': 'preview', 'activePreviewCandidateId': null},
      {...facts, 'activeKind': 'formal', 'formalVersionId': null},
      {...facts, 'positionMs': 9007199254740992},
      {
        ...facts,
        'token': {...facts['token'] as Map, 'generation': true},
      },
    ]) {
      expect(() => validatePublicMedia(bad), throwsFormatException);
    }
  });

  test('only public status validates malformed owner media; default ignores it and neither mutates', () async {
    final (session, owner) = await author.publicSession();
    owner.media = {'schema': 'bad', 'error': 'private'};
    final action = session.handle('ext.shiyu.validation.status', {
      'contextHash': session.contextHash!,
      'seq': '1',
      'phase': 'observe',
    });
    if (const bool.fromEnvironment('SHIYU_N3_PUBLIC_NARRATION_ONLY')) {
      await expectLater(action, throwsA(anything));
      expect(session.phase, 'failed');
    } else {
      final result = await action;
      expect((result['facts'] as Map).containsKey('publicMedia'), false);
    }
    expect(owner.closes, 0);
  });
}
