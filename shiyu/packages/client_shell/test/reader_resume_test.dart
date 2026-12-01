// Fixed-version recovery is an explicit UI request. Playback below is an
// observed-state fixture; no native engine/audio is started by these tests.
import 'dart:async';

import 'package:client_shell/client_shell.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:learning_core/learning_core.dart';
import 'package:material_ui/material_ui.dart';
import 'package:playback_core/playback_core.dart';

import 'client_shell_test.dart' as real;
import 'candidate_review_flow_test.dart' as flow;

PlaybackSnapshot paused(
  LearningVersion version, {
  PlaybackActual actual = PlaybackActual.paused,
}) => PlaybackSnapshot(
  item: PlaybackItem(
    ownerId: version.binding.ownerId,
    itemId: version.binding.learningVersionId,
    itemRevision: version.binding.mediaVersionId!,
    kind: MediaKind.audio,
  ),
  token: PlaybackToken(
    ownerId: version.binding.ownerId,
    itemId: version.binding.learningVersionId,
    itemRevision: version.binding.mediaVersionId!,
    generation: 3,
    commandEpoch: 2,
  ),
  intent: PlaybackIntent.paused,
  actual: actual,
  pauseCauses: const {},
  resources: const {},
  requiresFreshPlay: false,
  foreground: true,
  position: const Duration(milliseconds: 900),
  duration: const Duration(seconds: 3),
  rate: 1,
  capabilities: const PlaybackCapabilities(),
  pendingSeek: null,
  error: null,
  hostReady: true,
  captureEpoch: 0,
  seekPositionApplied: false,
  seekFrameReady: false,
);

Future<void> choose(WidgetTester tester, LearningVersion version) async {
  await tester.tap(
    find.byKey(Key('learning-select-${version.binding.learningVersionId}')),
  );
  await tester.pumpAndSettle();
}

Future<void> close(
  WidgetTester tester,
  real.Harness h,
  ValueNotifier<ClientPlaybackView> playback,
) async {
  await tester.pumpWidget(const SizedBox());
  playback.dispose();
  tester.view.resetPhysicalSize();
  tester.view.resetDevicePixelRatio();
  await tester.runAsync(h.close);
}

void main() {
  testWidgets(
    'resume reopens selected fixed version paused preserving dictionary without Play',
    (tester) async {
      final h = (await tester.runAsync(real.Harness.create))!;
      final version = (await tester.runAsync(
        () => h.ready('Same fixed reading'),
      ))!;
      final playback = ValueNotifier(const ClientPlaybackView());
      final opens = <String>[];
      final commands = <PlaybackCommand>[];
      try {
        await real.mount(
          tester,
          h,
          playback: playback,
          open: (v) async {
            opens.add(v.binding.learningVersionId);
            playback.value = ClientPlaybackView(
              learningVersionId: v.binding.learningVersionId,
              snapshot: paused(v),
            );
          },
          command: (v, command) async {
            commands.add(command);
            return CommandResult(
              CommandStatus.accepted,
              token: playback.value.snapshot!.token,
            );
          },
        );
        await choose(tester, version);
        await tester.tap(find.text('plan'));
        await tester.pumpAndSettle();
        final dictionary = find.byKey(const Key('dictionary-card'));
        expect(
          find.descendant(of: dictionary, matching: find.text('plan')),
          findsOneWidget,
        );
        playback.value = const ClientPlaybackView();
        await tester.pump();
        expect(find.byKey(const Key('reader-resume-learning')), findsOneWidget);
        await tester.tap(find.byKey(const Key('reader-resume-learning')));
        await tester.pumpAndSettle();
        expect(opens, [
          version.binding.learningVersionId,
          version.binding.learningVersionId,
        ]);
        expect(commands, isEmpty);
        expect(
          find.descendant(of: dictionary, matching: find.text('plan')),
          findsOneWidget,
        );
        expect(
          playback.value.snapshot!.position,
          const Duration(milliseconds: 900),
        );
        expect(playback.value.snapshot!.intent, PlaybackIntent.paused);
        expect(find.text('已恢复当前版本，保持暂停。'), findsOneWidget);
        expect(find.byKey(const Key('reader-resume-learning')), findsNothing);
        expect(tester.takeException(), isNull);
      } finally {
        await close(tester, h, playback);
      }
    },
  );

  for (final throwOnResume in [false, true]) {
    testWidgets(
      'resume ${throwOnResume ? 'error' : 'unconfirmed callback'} never fakes success or playback',
      (tester) async {
        final h = (await tester.runAsync(real.Harness.create))!;
        final version = (await tester.runAsync(
          () => h.ready('Unconfirmed reading'),
        ))!;
        final playback = ValueNotifier(const ClientPlaybackView());
        var opens = 0;
        try {
          await real.mount(
            tester,
            h,
            playback: playback,
            open: (v) async {
              opens++;
              if (opens > 1 && throwOnResume)
                throw StateError('synthetic reopen failure');
            },
          );
          await choose(tester, version);
          await tester.tap(find.byKey(const Key('reader-resume-learning')));
          await tester.pumpAndSettle();
          expect(find.text('已恢复当前版本，保持暂停。'), findsNothing);
          expect(
            find.textContaining(throwOnResume ? '当前音频未能恢复' : '音频尚未确认打开'),
            findsOneWidget,
          );
          expect(
            tester
                .widget<OutlinedButton>(
                  find.byKey(const Key('reader-resume-learning')),
                )
                .onPressed,
            isNotNull,
          );
          expect(
            tester
                .widget<IconButton>(find.byKey(const Key('reader-play')))
                .onPressed,
            isNull,
          );
          expect(opens, 2);
        } finally {
          await close(tester, h, playback);
        }
      },
    );
  }

  testWidgets(
    'late resume after owner scope replacement cannot restore old reader or publish success',
    (tester) async {
      final a = (await tester.runAsync(real.Harness.create))!;
      final b = (await tester.runAsync(
        () => real.Harness.create(owner: 'replacement-owner'),
      ))!;
      final version = (await tester.runAsync(
        () => a.ready('OLD_FIXED_READER'),
      ))!;
      final playback = ValueNotifier(const ClientPlaybackView());
      final completion = Completer<void>();
      var opens = 0;
      try {
        await real.mount(
          tester,
          a,
          playback: playback,
          open: (v) async {
            opens++;
            if (opens > 1) await completion.future;
          },
        );
        await choose(tester, version);
        await tester.tap(find.byKey(const Key('reader-resume-learning')));
        await tester.pump();
        await real.mount(tester, b, playback: playback, open: (_) async {});
        completion.complete();
        await tester.pumpAndSettle();
        expect(find.text('OLD_FIXED_READER'), findsNothing);
        expect(find.textContaining('已恢复当前版本'), findsNothing);
        expect(find.textContaining('音频尚未确认打开'), findsNothing);
        expect(find.byKey(const Key('reader-play')), findsNothing);
      } finally {
        if (!completion.isCompleted) completion.complete();
        await close(tester, a, playback);
        await tester.runAsync(b.close);
      }
    },
  );

  testWidgets('partial text version has no resume-audio affordance', (
    tester,
  ) async {
    final h = (await tester.runAsync(real.Harness.create))!;
    final playback = ValueNotifier(const ClientPlaybackView());
    try {
      final fixed = (await tester.runAsync(() => flow.source(h)))!;
      final receipt = (await tester.runAsync(() => flow.deliver(h, fixed)))!;
      final store = h.learning as LearningCandidateStore;
      final candidate = (await tester.runAsync(
        () => store.readCandidate(receipt.candidateId),
      ))!;
      final partial = (await tester.runAsync(
        () => store.confirmCandidate(
          candidateId: candidate.candidateId,
          expectedRevision: candidate.revision,
        ),
      ))!;
      expect(partial.state, LearningState.partial);
      await real.mount(tester, h, playback: playback, open: (_) async {});
      await choose(tester, partial);
      expect(find.byKey(const Key('reader-resume-learning')), findsNothing);
      expect(
        tester
            .widget<IconButton>(find.byKey(const Key('reader-play')))
            .onPressed,
        isNull,
      );
    } finally {
      await close(tester, h, playback);
    }
  });
  for (final actual in [PlaybackActual.loading, PlaybackActual.failed]) {
    testWidgets(
      'same-version ${actual.name} observation is not restored and retains retry',
      (tester) async {
        final h = (await tester.runAsync(real.Harness.create))!;
        final version = (await tester.runAsync(
          () => h.ready('Incomplete live state'),
        ))!;
        final playback = ValueNotifier(const ClientPlaybackView());
        var opens = 0;
        try {
          await real.mount(
            tester,
            h,
            playback: playback,
            open: (v) async {
              opens++;
              if (opens > 1)
                playback.value = ClientPlaybackView(
                  learningVersionId: v.binding.learningVersionId,
                  snapshot: paused(v, actual: actual),
                );
            },
          );
          await choose(tester, version);
          await tester.tap(find.byKey(const Key('reader-resume-learning')));
          await tester.pumpAndSettle();
          expect(find.text('已恢复当前版本，保持暂停。'), findsNothing);
          expect(find.text('已重新连接当前版本，请核对播放器状态。'), findsNothing);
          expect(find.textContaining('音频尚未确认打开'), findsOneWidget);
          expect(
            tester
                .widget<OutlinedButton>(
                  find.byKey(const Key('reader-resume-learning')),
                )
                .onPressed,
            isNotNull,
          );
          expect(opens, 2);
        } finally {
          await close(tester, h, playback);
        }
      },
    );
  }
}
