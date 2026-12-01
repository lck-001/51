// Real-file Widget state test; observed playback fixture, no native/audio.
import 'package:client_shell/client_shell.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:learning_core/learning_core.dart';
import 'package:material_ui/material_ui.dart';
import 'package:playback_core/playback_core.dart';

import 'client_shell_test.dart' as real;
import 'candidate_review_flow_test.dart' as flow;
import 'reader_resume_test.dart' as resume;

void main() {
  testWidgets(
    'reader candidate overlay preserves middle word expanded card and offset; explicit resume stays paused; ordinary exit clears',
    (tester) async {
      final h = (await tester.runAsync(real.Harness.create))!;
      final playback = ValueNotifier(const ClientPlaybackView());
      final opens = <String>[];
      final commands = <PlaybackCommand>[];
      final lookups = <WordLookupRequest>[];
      final version = (await tester.runAsync(() async {
        final seed = await h.ready('Long fixed V1');
        return h.learning.createVersion(
          materialVersionId: seed.binding.materialVersionId,
          sentences: [
            for (var i = 0; i < 30; i++)
              LearningSentenceInput(
                english: 'Marker$i keeps this exact reading position.',
                translation: '这是第$i句公开合成阅读。',
              ),
          ],
          textProvenance: seed.textProvenance,
          media: LearningMediaInput(
            artifact: seed.media!.artifact,
            provenance: seed.media!.provenance,
            timings: [
              for (var i = 0; i < 30; i++)
                SentenceTiming(
                  sentenceIndex: i,
                  startMs: i * 100,
                  endMs: (i + 1) * 100,
                ),
            ],
          ),
        );
      }))!;
      final received = (await tester.runAsync(() async {
        final source = await flow.source(h);
        return flow.deliver(h, source);
      }))!;
      try {
        await real.mount(
          tester,
          h,
          playback: playback,
          open: (v) async {
            opens.add(v.binding.learningVersionId);
            playback.value = ClientPlaybackView(
              learningVersionId: v.binding.learningVersionId,
              snapshot: resume.paused(v),
            );
          },
          command: (_, command) async {
            commands.add(command);
            return CommandResult(
              CommandStatus.accepted,
              token: playback.value.snapshot!.token,
            );
          },
          lookup: (request) async {
            lookups.add(request);
            return const WordLookupResult(
              sourceLabel: 'Synthetic fixture',
              meaning: '保留的中段词义',
            );
          },
        );
        await resume.choose(tester, version);
        final reader = find.byKey(const Key('learning-reader'));
        final target = find.byKey(
          Key('word-${version.sentences[12].sentenceId}-0'),
        );
        final scroll = find
            .descendant(of: reader, matching: find.byType(Scrollable))
            .first;
        await tester.scrollUntilVisible(
          target,
          180,
          scrollable: scroll,
          maxScrolls: 40,
        );
        await Scrollable.ensureVisible(target.evaluate().single, alignment: .2);
        await tester.pumpAndSettle();
        await tester.tap(target);
        await real.drain(tester);
        await tester.tap(find.byKey(const Key('dictionary-expand')));
        await tester.pumpAndSettle();
        await Scrollable.ensureVisible(target.evaluate().single, alignment: .2);
        await tester.pumpAndSettle();
        final originalScroll = tester.state<ScrollableState>(scroll);
        final offset = originalScroll.position.pixels;
        expect(
          lookups.single.sentence.sentenceId,
          version.sentences[12].sentenceId,
        );
        expect(
          lookups.single.binding.learningVersionId,
          version.binding.learningVersionId,
        );
        expect(
          tester.takeException(),
          isNull,
          reason: 'middle expanded reader',
        );
        expect(offset, greaterThan(500));
        expect(
          tester
              .widget<Semantics>(
                find.byKey(const Key('dictionary-expansion-state')),
              )
              .properties
              .expanded,
          isTrue,
        );
        final selectedWord = tester
            .widget<Text>(
              find.descendant(of: target, matching: find.byType(Text)).first,
            )
            .data;
        await tester.tap(find.byKey(const Key('open-candidate-inbox')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('reader-candidate-inbox-close')));
        await tester.pumpAndSettle();
        expect(tester.state<ScrollableState>(scroll), same(originalScroll));
        expect(originalScroll.position.pixels, closeTo(offset, 2));
        expect(commands, isEmpty);
        await tester.tap(find.byKey(const Key('open-candidate-inbox')));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('reader-candidate-inbox-close')),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull, reason: 'inbox overlay opened');
        await tester.tap(
          find.byKey(Key('candidate-review-${received.candidateId}')),
        );
        await real.drain(tester);
        expect(find.byKey(const Key('candidate-close')), findsOneWidget);
        expect(
          tester.takeException(),
          isNull,
          reason: 'candidate review opened',
        );
        // Models the owner switching its single player to candidate preview.
        // This assignment is only an observed-state fixture, never device proof.
        playback.value = const ClientPlaybackView();
        await tester.pump();
        expect(
          tester.takeException(),
          isNull,
          reason: 'formal observed state cleared under review',
        );
        await tester.tap(find.byKey(const Key('candidate-close')));
        await real.drain(tester);
        expect(
          tester.takeException(),
          isNull,
          reason: 'candidate review closed',
        );
        expect(
          find.byKey(const Key('reader-candidate-inbox-close')),
          findsNothing,
        );
        expect(tester.state<ScrollableState>(scroll), same(originalScroll));
        expect(originalScroll.position.pixels, closeTo(offset, 2));
        expect(target, findsOneWidget);
        expect(
          tester
              .widget<Text>(
                find.descendant(of: target, matching: find.byType(Text)).first,
              )
              .data,
          selectedWord,
        );
        expect(
          tester
              .widget<Semantics>(
                find.byKey(const Key('dictionary-expansion-state')),
              )
              .properties
              .expanded,
          isTrue,
        );
        expect(
          tester.widget<Text>(find.byKey(const Key('dictionary-meaning'))).data,
          '保留的中段词义',
        );
        expect(opens, [version.binding.learningVersionId]);
        expect(commands, isEmpty);
        expect(lookups, hasLength(1));
        await tester.tap(find.byKey(const Key('reader-resume-learning')));
        await tester.pumpAndSettle();
        expect(opens, [
          version.binding.learningVersionId,
          version.binding.learningVersionId,
        ]);
        expect(
          playback.value.snapshot!.position,
          const Duration(milliseconds: 900),
        );
        expect(playback.value.snapshot!.actual, PlaybackActual.paused);
        expect(playback.value.snapshot!.intent, PlaybackIntent.paused);
        expect(commands, isEmpty);
        expect(originalScroll.position.pixels, closeTo(offset, 2));
        await tester.tap(find.byTooltip('返回学习列表'));
        await real.drain(tester);
        expect(find.byKey(const Key('learning-reader')), findsNothing);
        await resume.choose(tester, version);
        expect(
          tester.widget<Text>(find.byKey(const Key('dictionary-meaning'))).data,
          isNot('保留的中段词义'),
        );
        expect(
          tester
              .widget<Semantics>(
                find.byKey(const Key('dictionary-expansion-state')),
              )
              .properties
              .expanded,
          isFalse,
        );
        expect(commands, isEmpty);
        expect(tester.takeException(), isNull);
      } finally {
        await resume.close(tester, h, playback);
      }
    },
  );
}
