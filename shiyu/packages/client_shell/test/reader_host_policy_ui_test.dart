// Actual Shell resume callback and observed playback over synthetic temp stores.
// No App, Native, SDK, user profile or audio; never calls a player directly.
import 'package:client_shell/client_shell.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:learning_core/learning_core.dart';
import 'package:material_ui/material_ui.dart';
import 'package:playback_core/playback_core.dart';

import 'client_shell_test.dart' as real;
import 'reader_resume_test.dart' as resume;

PlaybackSnapshot observed(LearningVersion v, String scenario) {
  final foreground = !{
    'background-audio-ready',
    'background-host-false',
    'background-no-capability',
    'background-video',
    'background-all-false',
  }.contains(scenario);
  final host = {
    'foreground-host-true',
    'background-audio-ready',
    'background-no-capability',
    'background-video',
  }.contains(scenario);
  final owner = scenario == 'wrong-owner'
      ? 'other-synthetic-owner'
      : v.binding.ownerId;
  final id = scenario == 'wrong-item'
      ? 'other-synthetic-item'
      : v.binding.learningVersionId;
  final revision = scenario == 'wrong-media'
      ? 'other-synthetic-revision'
      : v.binding.mediaVersionId!;
  final token = PlaybackToken(
    ownerId: owner,
    itemId: id,
    itemRevision: revision,
    generation: 3,
    commandEpoch: 8,
  );
  return PlaybackSnapshot(
    item: scenario == 'missing-item'
        ? null
        : PlaybackItem(
            ownerId: owner,
            itemId: id,
            itemRevision: revision,
            kind: scenario == 'background-video'
                ? MediaKind.video
                : MediaKind.audio,
          ),
    token: token,
    intent: PlaybackIntent.paused,
    actual: switch (scenario) {
      'loading' => PlaybackActual.loading,
      'buffering' => PlaybackActual.buffering,
      'failed' => PlaybackActual.failed,
      'idle' => PlaybackActual.idle,
      _ => PlaybackActual.paused,
    },
    pauseCauses: const {},
    resources: const {},
    requiresFreshPlay: false,
    foreground: foreground,
    position: const Duration(milliseconds: 2029),
    duration: scenario == 'missing-duration'
        ? null
        : Duration(milliseconds: scenario == 'zero-duration' ? 0 : 2755),
    rate: 1,
    capabilities: PlaybackCapabilities(
      backgroundAudio: !{
        'foreground-no-capability',
        'background-no-capability',
        'background-all-false',
      }.contains(scenario),
    ),
    pendingSeek: scenario == 'pending-seek'
        ? PendingSeek(
            requestId: 1,
            target: const Duration(milliseconds: 2029),
            token: token,
          )
        : null,
    error: scenario == 'error' ? 'synthetic_observed_error' : null,
    hostReady: host,
    engineAvailable: scenario != 'engine-unavailable',
    captureEpoch: 0,
    seekPositionApplied: true,
    seekFrameReady: true,
  );
}

void main() {
  const accepted = {
    'foreground-host-false',
    'foreground-no-capability',
    'foreground-host-true',
    'background-audio-ready',
  };
  for (final scenario in [
    'foreground-host-false',
    'foreground-no-capability',
    'foreground-host-true',
    'background-audio-ready',
    'background-host-false',
    'background-no-capability',
    'background-video',
    'background-all-false',
    'engine-unavailable',
    'error',
    'missing-duration',
    'zero-duration',
    'pending-seek',
    'loading',
    'buffering',
    'failed',
    'idle',
    'wrong-owner',
    'wrong-item',
    'wrong-media',
    'wrong-reported-version',
    'missing-item',
  ]) {
    testWidgets('real reader explicit resume $scenario', (tester) async {
      final h = (await tester.runAsync(real.Harness.create))!;
      final v = (await tester.runAsync(
        () => h.ready('Synthetic fixed reader'),
      ))!;
      final playback = ValueNotifier(const ClientPlaybackView());
      var opens = 0, commands = 0;
      try {
        await real.mount(
          tester,
          h,
          playback: playback,
          open: (current) async {
            opens++;
            playback.value = opens == 1
                ? ClientPlaybackView(
                    learningVersionId: current.binding.learningVersionId,
                    snapshot: resume.paused(current),
                  )
                : ClientPlaybackView(
                    learningVersionId: scenario == 'wrong-reported-version'
                        ? 'other-version'
                        : current.binding.learningVersionId,
                    snapshot: observed(current, scenario),
                  );
          },
          command: (_, command) async {
            commands++;
            throw StateError('unexpected reader playback command');
          },
        );
        await resume.choose(tester, v);
        await tester.tap(find.text('plan'));
        await tester.pumpAndSettle();
        final dictionary = find.byKey(const Key('dictionary-card'));
        playback.value = const ClientPlaybackView();
        await tester.pump();
        await tester.tap(find.byKey(const Key('reader-resume-learning')));
        await tester.pumpAndSettle();
        expect(opens, 2);
        expect(commands, 0);
        expect(
          find.descendant(of: dictionary, matching: find.text('plan')),
          findsOneWidget,
        );
        expect(find.byKey(const Key('learning-reader')), findsOneWidget);
        if (accepted.contains(scenario)) {
          expect(find.text('已恢复当前版本，保持暂停。'), findsOneWidget);
          expect(find.textContaining('音频尚未确认打开'), findsNothing);
          expect(find.byKey(const Key('reader-resume-learning')), findsNothing);
          expect(
            playback.value.snapshot!.position,
            const Duration(milliseconds: 2029),
          );
        } else {
          expect(find.text('已恢复当前版本，保持暂停。'), findsNothing);
          expect(find.textContaining('音频尚未确认打开'), findsOneWidget);
          expect(
            find.byKey(const Key('reader-resume-learning')),
            findsOneWidget,
          );
        }
        if (scenario == 'foreground-host-false' ||
            scenario == 'foreground-no-capability') {
          expect(playback.value.snapshot!.hostReady, isFalse);
          expect(playback.value.snapshot!.foreground, isTrue);
        }
        expect(tester.takeException(), isNull);
      } finally {
        await resume.close(tester, h, playback);
      }
    }, variant: TargetPlatformVariant.only(TargetPlatform.windows));
  }
}
