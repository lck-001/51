// N3-07/08 Widget contracts only. Real synthetic stores; no native Player,
// worker, host input, audio, dictionary service or raster capture.
import 'package:client_shell/client_shell.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:learning_core/learning_core.dart';
import 'package:material_ui/material_ui.dart';

import 'candidate_review_flow_test.dart' as flow;
import 'client_shell_test.dart' as real;

String field(WidgetTester tester, String key) => tester
    .widget<TextField>(find.byKey(Key(key)))
    .controller!
    .text;

Future<void> tap(WidgetTester tester, Finder target) async {
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
  await tester.tap(target);
  // Real FileStore futures must run outside the Widget virtual clock.
  await real.drain(tester);
}

Future<LearningVersion> longReading(real.Harness h) async {
  final draft = await h.materials.createDraft(
    title: 'Synthetic N3 reading geometry',
    text: 'Synthetic public reader and dictionary layout fixture.',
  );
  final source = await h.materials.confirmVersion(
    materialId: draft.materialId,
    expectedRevision: draft.revision,
  );
  return h.learning.createVersion(
    materialVersionId: source.versionId,
    sentences: [
      for (var i = 0; i < 40; i++)
        LearningSentenceInput(
          english: 'Marker$i keeps this exact reading position.',
          translation: '这是第$i句公开合成阅读。',
        ),
    ],
    textProvenance: const ContentProvenance(
      origin: ContentOrigin.synthetic,
      reference: 'fixture:n3-widget-07-08-no-audio',
    ),
  );
}

void expectReaderOrder(WidgetTester tester) {
  final reader = tester.getRect(find.byKey(const Key('learning-reader')));
  final playback = tester.getRect(find.byKey(const Key('playback-controls')));
  final practice = tester.getRect(find.byKey(const Key('practice-controls')));
  final card = tester.getRect(find.byKey(const Key('dictionary-card')));
  expect(playback.top, greaterThanOrEqualTo(reader.bottom - 1));
  expect(practice.top, greaterThanOrEqualTo(playback.bottom - 1));
  expect(card.top, greaterThanOrEqualTo(practice.bottom - 1));
}

void main() {
  testWidgets(
    'N3-07 five rendered navigation routes preserve material dirty Continue and Discard',
    (tester) async {
      final h = (await tester.runAsync(real.Harness.create))!;
      const title = 'Synthetic unsaved N3 material';
      const body = 'This public draft must survive all five routes.';
      try {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1;
        await real.mount(tester, h);
        expect(tester.view.physicalSize, const Size(390, 844));
        expect(tester.view.devicePixelRatio, 1);
        final routes = ['learning', 'materials', 'add', 'share', 'my'];
        final centers = [
          for (final route in routes)
            tester.getCenter(find.byKey(Key('nav-$route'))).dx,
        ];
        for (var i = 1; i < centers.length; i++) {
          expect(centers[i], greaterThan(centers[i - 1]));
        }
        await tap(tester, find.byKey(const Key('nav-add')));
        await tester.enterText(find.byKey(const Key('draft-title')), title);
        await tester.enterText(find.byKey(const Key('draft-text')), body);
        for (final route in ['learning', 'materials', 'share', 'my', 'add']) {
          await tap(tester, find.byKey(Key('nav-$route')));
          await real.drain(tester);
          if (route == 'share') {
            expect(find.text('分享还未接入'), findsOneWidget);
          }
          expect((await tester.runAsync(h.materials.listDrafts))!, isEmpty);
        }
        expect(field(tester, 'draft-title'), title);
        expect(field(tester, 'draft-text'), body);
        await tap(tester, find.byKey(const Key('editor-back')));
        expect(find.text('放弃未保存的内容？'), findsOneWidget);
        expect(find.text('放弃未保存的校对？'), findsNothing);
        await tap(tester, find.text('继续编辑'));
        expect(field(tester, 'draft-text'), body);
        await tap(tester, find.byKey(const Key('editor-back')));
        await tap(tester, find.text('放弃修改'));
        await real.drain(tester);
        expect((await tester.runAsync(h.materials.listDrafts))!, isEmpty);
        await tap(tester, find.byKey(const Key('nav-add')));
        expect(field(tester, 'draft-title'), isEmpty);
        expect(field(tester, 'draft-text'), isEmpty);
        expect(tester.takeException(), isNull);
      } finally {
        await real.unmountAndClose(tester, h);
      }
    },
  );

  testWidgets(
    'N3-07 candidate dirty Continue retains input and Discard reopens unchanged real revision',
    (tester) async {
      final h = (await tester.runAsync(real.Harness.create))!;
      final receipt = (await tester.runAsync(() async {
        final source = await flow.source(h);
        return flow.deliver(h, source);
      }))!;
      final candidates = h.learning as LearningCandidateStore;
      final before = (await tester.runAsync(
        () => candidates.readCandidate(receipt.candidateId),
      ))!;
      const changed = 'Synthetic unsaved candidate wording.';
      try {
        await real.mount(tester, h);
        await tap(
          tester,
          find.byKey(Key('candidate-review-${receipt.candidateId}')),
        );
        await real.drain(tester);
        await tester.enterText(
          find.byKey(const Key('candidate-english-0')),
          changed,
        );
        await tap(tester, find.byKey(const Key('candidate-close')));
        expect(find.text('放弃未保存的校对？'), findsOneWidget);
        expect(find.text('放弃未保存的内容？'), findsNothing);
        await tap(tester, find.text('继续校对'));
        expect(field(tester, 'candidate-english-0'), changed);
        final stillSaved = (await tester.runAsync(
          () => candidates.readCandidate(receipt.candidateId),
        ))!;
        expect(stillSaved.revision, before.revision);
        expect(stillSaved.sentences.single.english, before.sentences.single.english);
        await tap(tester, find.byKey(const Key('candidate-close')));
        await tap(tester, find.text('放弃修改'));
        await real.drain(tester);
        expect(find.byKey(const Key('candidate-english-0')), findsNothing);
        await tap(
          tester,
          find.byKey(Key('candidate-review-${receipt.candidateId}')),
        );
        await real.drain(tester);
        expect(field(tester, 'candidate-english-0'), before.sentences.single.english);
        final after = (await tester.runAsync(
          () => candidates.readCandidate(receipt.candidateId),
        ))!;
        expect(after.revision, before.revision);
        expect(after.state, before.state);
        expect((await tester.runAsync(h.learning.listVersions))!, isEmpty);
        expect(tester.takeException(), isNull);
      } finally {
        await real.unmountAndClose(tester, h);
      }
    },
  );

  testWidgets(
    'N3-08 word-card internal scroll moves its own viewport without moving middle reader anchor',
    (tester) async {
      final h = (await tester.runAsync(real.Harness.create))!;
      final version = (await tester.runAsync(() => longReading(h)))!;
      final lookups = <WordLookupRequest>[];
      var commands = 0;
      final meaning = List.filled(35, 'Synthetic long meaning for scroll geometry.').join('\n');
      try {
        await real.mount(
          tester,
          h,
          lookup: (request) async {
            lookups.add(request);
            return WordLookupResult(
              sourceLabel: 'Synthetic UI geometry only',
              meaning: meaning,
            );
          },
          command: (_, __) async {
            commands++;
            throw StateError('Dictionary interaction must not request playback');
          },
        );
        await tap(
          tester,
          find.byKey(Key('learning-select-${version.binding.learningVersionId}')),
        );
        final reader = find.byKey(const Key('learning-reader'));
        final target = find.byKey(Key('word-${version.sentences[12].sentenceId}-0'));
        final readerScroll = find.descendant(of: reader, matching: find.byType(Scrollable)).first;
        await tester.scrollUntilVisible(target, 180, scrollable: readerScroll, maxScrolls: 40);
        await Scrollable.ensureVisible(target.evaluate().single, alignment: .2);
        await tester.pumpAndSettle();
        await tester.tap(target);
        await real.drain(tester);
        expect(lookups, hasLength(1));
        expect(lookups.single.sentence.sentenceId, version.sentences[12].sentenceId);
        expectReaderOrder(tester);
        expect(tester.getSize(find.byKey(const Key('dictionary-card'))).height, closeTo(72, .1));
        final originalReader = tester.state<ScrollableState>(readerScroll);
        final originalOffset = originalReader.position.pixels;
        final relativeTop = tester.getRect(target).top - tester.getRect(reader).top;
        expect(originalOffset, greaterThan(500));
        await tester.tap(find.byKey(const Key('dictionary-expand')));
        await tester.pumpAndSettle();
        expectReaderOrder(tester);
        expect(tester.state<ScrollableState>(readerScroll), same(originalReader));
        expect(originalReader.position.pixels, closeTo(originalOffset, 2));
        final details = find.byKey(const Key('dictionary-details-scroll'));
        final internal = find.descendant(of: details, matching: find.byType(Scrollable));
        expect(internal, findsOneWidget);
        final cardScroll = tester.state<ScrollableState>(internal);
        expect(cardScroll.position.maxScrollExtent, greaterThan(100));
        final beforeCard = cardScroll.position.pixels;
        await tester.drag(details, const Offset(0, -120));
        await tester.pumpAndSettle();
        expect(cardScroll.position.pixels, greaterThan(beforeCard + 1));
        expect(originalReader.position.pixels, closeTo(originalOffset, 2));
        expect(tester.getRect(target).top - tester.getRect(reader).top, closeTo(relativeTop, 2));
        expect(find.descendant(of: find.byKey(const Key('dictionary-card')),
          matching: find.text(lookups.single.word)), findsOneWidget);
        expect(lookups, hasLength(1));
        expect(commands, 0);
        expect(tester.takeException(), isNull);
      } finally {
        await real.unmountAndClose(tester, h);
      }
    },
  );
}
