// Synthetic viewport regression, not native-device acceptance.
import 'package:client_shell/client_shell.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:learning_core/learning_core.dart';
import 'package:material_ui/material_ui.dart';

import 'client_shell_test.dart' as real;
import 'candidate_review_flow_test.dart' as flow;

Future<LearningVersion> partial(real.Harness h) async {
  final draft = await h.materials.createDraft(
    title: 'Synthetic viewport regression',
    text: '我们只处理新增分区。',
  );
  final source = await h.materials.confirmVersion(
    materialId: draft.materialId,
    expectedRevision: draft.revision,
  );
  return h.learning.createVersion(
    materialVersionId: source.versionId,
    sentences: const [
      LearningSentenceInput(
        english: 'We only process new partitions.',
        translation: '我们只处理新增分区。',
      ),
    ],
    textProvenance: const ContentProvenance(
      origin: ContentOrigin.synthetic,
      reference: 'fixture:reader-viewport-synthetic',
    ),
  );
}

Future<void> mount(
  WidgetTester tester,
  real.Harness h, {
  double width = 360,
  double height = 640,
  double scale = 1,
  PlaybackCommandCallback? command,
  OpenLearningCallback? open,
  WordLookupCallback? lookup,
}) async {
  tester.view.physicalSize = Size(width * 2, height * 2);
  tester.view.devicePixelRatio = 2;
  await tester.pumpWidget(
    MaterialApp(
      theme: ShiyuClientTokens.lightTheme(),
      builder: (_, child) => MediaQuery(
        data: MediaQueryData(
          size: Size(width, height),
          devicePixelRatio: 2,
          textScaler: TextScaler.linear(scale),
          padding: const EdgeInsets.only(top: 24, bottom: 24),
          viewPadding: const EdgeInsets.only(top: 24, bottom: 24),
        ),
        child: child!,
      ),
      home: Scaffold(
        body: ShiyuClientShell(
          materials: h.materials,
          learning: h.learning,
          onOpenLearning: open ?? (_) async {},
          onPlaybackCommand: command,
          onLookupWord: lookup,
        ),
      ),
    ),
  );
  await real.drain(tester);
}

void main() {
  testWidgets(
    'normal phone immediately shows paragraph playback practice and compact word card without scrolling',
    (tester) async {
      final h = (await tester.runAsync(real.Harness.create))!;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final version = (await tester.runAsync(() => partial(h)))!;
      try {
        await mount(tester, h);
        await flow.tap(
          tester,
          find.byKey(
            Key('learning-select-${version.binding.learningVersionId}'),
          ),
        );
        await real.drain(tester);
        expect(tester.takeException(), isNull);
        expect(version.state, LearningState.partial);
        expect(
          tester
              .widget<IconButton>(find.byKey(const Key('reader-play')))
              .onPressed,
          isNull,
          reason: 'Text-only content must not acquire a fake playable state.',
        );
        final regions = <String, Rect>{
          'paragraph': tester.getRect(
            find.byKey(Key('sentence-${version.sentences.single.sentenceId}')),
          ),
          'playback': tester.getRect(
            find.byKey(const Key('playback-controls')),
          ),
          'practice': tester.getRect(
            find.byKey(const Key('practice-controls')),
          ),
          'compact dictionary': tester.getRect(
            find.byKey(const Key('dictionary-card')),
          ),
        };
        debugPrint('normal-phone geometry: ' + regions.toString());
        const safeViewport = Rect.fromLTRB(0, 24, 360, 616);
        final outside = regions.entries
            .where(
              (entry) =>
                  entry.value.left < safeViewport.left - 1 ||
                  entry.value.top < safeViewport.top - 1 ||
                  entry.value.right > safeViewport.right + 1 ||
                  entry.value.bottom > safeViewport.bottom + 1,
            )
            .toList();
        expect(
          outside,
          isEmpty,
          reason:
              'Before scrolling all core regions must fit the usable phone viewport. Measured: $regions; safe viewport: $safeViewport',
        );
        expect(
          regions['compact dictionary']!.top,
          greaterThanOrEqualTo(regions['practice']!.bottom - 1),
        );
        expect(regions['paragraph']!.height, greaterThan(40));
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.runAsync(h.close);
      }
    },
  );
  for (final height in [480.0, 640.0]) {
    testWidgets(
      'large text at phone height $height keeps controls reachable without overflow',
      (tester) async {
        final h = (await tester.runAsync(real.Harness.create))!;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final version = (await tester.runAsync(() => partial(h)))!;
        try {
          await mount(tester, h, height: height, scale: 1.6);
          await flow.tap(
            tester,
            find.byKey(
              Key('learning-select-${version.binding.learningVersionId}'),
            ),
          );
          await real.drain(tester);
          expect(tester.takeException(), isNull);
          expect(
            find.byKey(Key('sentence-${version.sentences.single.sentenceId}')),
            findsOneWidget,
          );
          for (final key in [
            'playback-controls',
            'practice-controls',
            'dictionary-card',
          ]) {
            final region = find.byKey(Key(key));
            await tester.ensureVisible(region);
            await tester.pumpAndSettle();
            expect(tester.takeException(), isNull);
            final rect = tester.getRect(region);
            expect(
              rect.top,
              greaterThanOrEqualTo(23),
              reason: '$key must scroll into the usable viewport.',
            );
            expect(
              rect.bottom,
              lessThanOrEqualTo(height - 23),
              reason: '$key must remain reachable at large text.',
            );
          }
          expect(
            tester
                .widget<IconButton>(find.byKey(const Key('reader-play')))
                .onPressed,
            isNull,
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
          expect(
            find.byKey(Key('sentence-${version.sentences.single.sentenceId}')),
            findsOneWidget,
          );
        } finally {
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.runAsync(h.close);
        }
      },
    );
  }
  for (final desktop in [false, true]) {
    testWidgets(
      '${desktop ? 'desktop 1280x800' : 'phone 1.3 text'} preserves visible reader order and word-card expansion without playback commands',
      (tester) async {
        final h = (await tester.runAsync(real.Harness.create))!;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final version = (await tester.runAsync(() => partial(h)))!;
        var commands = 0;
        var opens = 0;
        final width = desktop ? 1280.0 : 360.0;
        final height = desktop ? 800.0 : 640.0;
        try {
          await mount(
            tester,
            h,
            width: width,
            height: height,
            scale: desktop ? 1 : 1.3,
            open: (_) async {
              opens++;
            },
            command: (_, __) async {
              commands++;
              throw StateError('Layout must not issue playback commands');
            },
          );
          await flow.tap(
            tester,
            find.byKey(
              Key('learning-select-${version.binding.learningVersionId}'),
            ),
          );
          await real.drain(tester);
          final initialOpens = opens;
          expect(tester.takeException(), isNull);
          final keys = [
            'playback-controls',
            'practice-controls',
            'dictionary-card',
          ];
          final before = <String, Rect>{
            'paragraph': tester.getRect(
              find.byKey(
                Key('sentence-${version.sentences.single.sentenceId}'),
              ),
            ),
            for (final key in keys) key: tester.getRect(find.byKey(Key(key))),
          };
          debugPrint(
            '${desktop ? 'desktop' : 'phone-1.3'} initial geometry: $before',
          );
          for (final key in keys) {
            final target = find.byKey(Key(key));
            if (!desktop) {
              await tester.ensureVisible(target);
              await tester.pumpAndSettle();
            }
            final rect = tester.getRect(target);
            expect(rect.left, greaterThanOrEqualTo(-1));
            expect(rect.right, lessThanOrEqualTo(width + 1));
            expect(rect.top, greaterThanOrEqualTo(23));
            expect(rect.bottom, lessThanOrEqualTo(height - 23));
            expect(tester.takeException(), isNull);
          }
          expect(
            before['dictionary-card']!.top,
            greaterThanOrEqualTo(before['practice-controls']!.bottom - 1),
          );
          expect(
            before['practice-controls']!.top,
            greaterThanOrEqualTo(before['playback-controls']!.bottom - 1),
          );
          final word = find.byKey(
            Key('word-${version.sentences.single.sentenceId}-2'),
          );
          await tester.ensureVisible(word);
          await tester.pumpAndSettle();
          await tester.tap(word);
          await real.drain(tester);
          final expand = find.byKey(const Key('dictionary-expand'));
          await tester.ensureVisible(expand);
          await tester.pumpAndSettle();
          await tester.tap(expand);
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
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
            tester
                .widget<Text>(find.byKey(const Key('dictionary-meaning')))
                .data,
            contains('词典尚未接入'),
          );
          if (desktop) {
            for (final key in keys) {
              final rect = tester.getRect(find.byKey(Key(key)));
              expect(rect.top, greaterThanOrEqualTo(23));
              expect(rect.bottom, lessThanOrEqualTo(height - 23));
            }
          }
          await tester.ensureVisible(expand);
          await tester.pumpAndSettle();
          await tester.tap(expand);
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          expect(
            tester
                .widget<Semantics>(
                  find.byKey(const Key('dictionary-expansion-state')),
                )
                .properties
                .expanded,
            isFalse,
          );
          expect(
            tester
                .widget<IconButton>(find.byKey(const Key('reader-play')))
                .onPressed,
            isNull,
          );
          expect(
            find.byKey(Key('sentence-${version.sentences.single.sentenceId}')),
            findsOneWidget,
          );
          expect(
            commands,
            0,
            reason: 'Lookup, scroll, expand and collapse must not send playback commands.',
          );
          expect(
            opens,
            initialOpens,
            reason: 'Layout interactions must not reopen or change the selected version.',
          );
          debugPrint(
            '${desktop ? 'desktop' : 'phone-1.3'} commands=$commands, initialOpens=$initialOpens, finalOpens=$opens',
          );
        } finally {
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.runAsync(h.close);
        }
      },
    );
  }
  testWidgets(
    'middle reading anchor survives compact expanded layout breakpoint round trip',
    (tester) async {
      final h = (await tester.runAsync(real.Harness.create))!;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final version = (await tester.runAsync(() async {
        final source = await partial(h);
        return h.learning.createVersion(
          materialVersionId: source.binding.materialVersionId,
          sentences: [
            for (var i = 0; i < 30; i++)
              LearningSentenceInput(
                english: 'Anchor$i marks this reading position.',
                translation: '这是第$i句合成阅读锚点。',
              ),
          ],
          textProvenance: const ContentProvenance(
            origin: ContentOrigin.synthetic,
            reference: 'fixture:reader-anchor-breakpoint',
          ),
        );
      }))!;
      var commands = 0;
      var opens = 0;
      final lookups = <WordLookupRequest>[];
      try {
        await mount(
          tester,
          h,
          height: 557,
          open: (_) async {
            opens++;
          },
          command: (_, __) async {
            commands++;
            throw StateError(
              'Word-card layout must not issue playback commands',
            );
          },
          lookup: (request) async {
            lookups.add(request);
            return const WordLookupResult(
              sourceLabel: 'Synthetic anchor fixture',
              meaning: '合成锚点释义',
              example: 'An anchor keeps your place.',
            );
          },
        );
        await flow.tap(
          tester,
          find.byKey(
            Key('learning-select-${version.binding.learningVersionId}'),
          ),
        );
        await real.drain(tester);
        final initialOpens = opens;
        final reader = find.byKey(const Key('learning-reader'));
        final layout = find
            .ancestor(of: reader, matching: find.byType(LayoutBuilder))
            .first;
        final availableHeight = tester.getSize(layout).height;
        debugPrint(
          'anchor round trip actual available height=$availableHeight',
        );
        expect(
          availableHeight,
          inExclusiveRange(400, 440),
          reason: 'Exercise the real split-to-natural breakpoint, not the always-natural large-text branch.',
        );
        expect(find.byKey(const Key('reader-page-scroll')), findsNothing);
        final sentence = version.sentences[12];
        final target = find.byKey(Key('word-${sentence.sentenceId}-0'));
        final scrollable = find
            .descendant(of: reader, matching: find.byType(Scrollable))
            .first;
        await tester.scrollUntilVisible(
          target,
          180,
          scrollable: scrollable,
          maxScrolls: 40,
        );
        await Scrollable.ensureVisible(target.evaluate().single, alignment: .2);
        await tester.pumpAndSettle();
        final beforeOffset = tester
            .state<ScrollableState>(scrollable)
            .position
            .pixels;
        expect(beforeOffset, greaterThan(500));
        expect(tester.getRect(target).overlaps(tester.getRect(reader)), isTrue);
        await tester.tap(target);
        await real.drain(tester);
        expect(lookups, hasLength(1));
        expect(lookups.single.sentence.sentenceId, sentence.sentenceId);
        expect(
          lookups.single.binding.learningVersionId,
          version.binding.learningVersionId,
        );
        final expand = find.byKey(const Key('dictionary-expand'));
        await tester.tap(expand);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.byKey(const Key('reader-page-scroll')), findsOneWidget);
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
          '合成锚点释义',
        );
        await tester.ensureVisible(expand);
        await tester.pumpAndSettle();
        await tester.tap(expand);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.byKey(const Key('reader-page-scroll')), findsNothing);
        final afterOffset = tester
            .state<ScrollableState>(
              find
                  .descendant(of: reader, matching: find.byType(Scrollable))
                  .first,
            )
            .position
            .pixels;
        debugPrint(
          'anchor round trip offset before=$beforeOffset after=$afterOffset commands=$commands opens=$opens lookups=${lookups.length}',
        );
        expect(commands, 0);
        expect(opens, initialOpens);
        expect(lookups, hasLength(1));
        expect(
          tester
              .widget<IconButton>(find.byKey(const Key('reader-play')))
              .onPressed,
          isNull,
        );
        expect(
          afterOffset,
          closeTo(beforeOffset, 2),
          reason: 'Collapsing the word card must restore the middle reading position rather than reset to the first sentence.',
        );
        expect(target, findsOneWidget);
        expect(
          tester.getRect(target).overlaps(tester.getRect(reader)),
          isTrue,
          reason: 'The same chosen middle word must remain in the reading viewport.',
        );
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.runAsync(h.close);
      }
    },
  );
}
