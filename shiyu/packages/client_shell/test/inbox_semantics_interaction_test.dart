// Real shell semantics and keyboard actions; synthetic temp stores only.
// No Native window input, device profile, player or SDK generation.
import 'dart:async';
import 'dart:ui' as ui;

import 'package:client_shell/client_shell.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_core/material_core.dart';
import 'package:material_ui/material_ui.dart';

import 'client_shell_test.dart' as real;
import 'candidate_review_flow_test.dart' as flow;
import 'reader_resume_test.dart' as resume;

class _GatedStore implements MaterialStore {
  _GatedStore(this.inner);
  final MaterialStore inner;
  Completer<void>? saveGate, confirmGate;
  @override
  String get trustedOwnerId => inner.trustedOwnerId;
  @override
  RecoveryReport get recoveryReport => inner.recoveryReport;
  @override
  Future<MaterialDraft> createDraft({
    required String title,
    String text = '',
    Iterable<ArtifactRef> artifacts = const [],
  }) async {
    await saveGate?.future;
    return inner.createDraft(title: title, text: text, artifacts: artifacts);
  }

  @override
  Future<MaterialDraft> updateDraft({
    required String materialId,
    required int expectedRevision,
    String? title,
    String? text,
    Iterable<ArtifactRef>? artifacts,
  }) async {
    await saveGate?.future;
    return inner.updateDraft(
      materialId: materialId,
      expectedRevision: expectedRevision,
      title: title,
      text: text,
      artifacts: artifacts,
    );
  }

  @override
  Future<MaterialVersion> confirmVersion({
    required String materialId,
    required int expectedRevision,
  }) async {
    await confirmGate?.future;
    return inner.confirmVersion(
      materialId: materialId,
      expectedRevision: expectedRevision,
    );
  }

  @override
  Future<MaterialDraft> readDraft(String id) => inner.readDraft(id);
  @override
  Future<List<MaterialDraft>> listDrafts() => inner.listDrafts();
  @override
  Future<MaterialVersion> readVersion(String id) => inner.readVersion(id);
  @override
  Future<List<MaterialVersion>> listVersions(String id) =>
      inner.listVersions(id);
  @override
  Future<ArtifactRef> importArtifact(Uint8List bytes) =>
      inner.importArtifact(bytes);
  @override
  Future<Uint8List> readArtifact(ArtifactRef ref) => inner.readArtifact(ref);
  @override
  Future<void> close() => inner.close();
}

const inboxKey = Key('open-candidate-inbox');
Future<void> mount(
  WidgetTester tester,
  real.Harness h, {
  ValueNotifier<ClientPlaybackView>? playback,
}) async {
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1;
  await tester.pumpWidget(
    MaterialApp(
      theme: ShiyuClientTokens.lightTheme(),
      home: ShiyuClientShell(
        materials: h.materials,
        learning: h.learning,
        playback: playback,
        onOpenLearning: (v) async {
          if (playback != null) {
            playback.value = ClientPlaybackView(
              learningVersionId: v.binding.learningVersionId,
              snapshot: resume.paused(v),
            );
          }
        },
      ),
    ),
  );
  await real.drain(tester);
}

void main() {
  testWidgets(
    'inbox keyboard activation and return preserve the reader and visible badge',
    (tester) async {
      final semantics = tester.ensureSemantics();
      final h = (await tester.runAsync(real.Harness.create))!;
      final playback = ValueNotifier(const ClientPlaybackView());
      final version = (await tester.runAsync(
        () => h.ready('Keyboard reader'),
      ))!;
      await tester.runAsync(() async {
        await flow.deliver(h, await flow.source(h));
      });
      try {
        await mount(tester, h, playback: playback);
        await resume.choose(tester, version);
        final button = find.byKey(inboxKey);
        expect(
          find.descendant(of: button, matching: find.text('1')),
          findsOneWidget,
        );
        expect(tester.widget<IconButton>(button).tooltip, '待校对内容 · 1 份');
        final icon = find
            .descendant(of: button, matching: find.byType(Icon))
            .first;
        final focus = Focus.of(tester.element(icon));
        focus.requestFocus();
        await tester.pump();
        expect(focus.hasFocus, isTrue);
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('reader-candidate-inbox-close')),
          findsOneWidget,
        );
        await tester.tap(find.byKey(const Key('reader-candidate-inbox-close')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('learning-reader')), findsOneWidget);
        expect(
          playback.value.learningVersionId,
          version.binding.learningVersionId,
        );
        expect(tester.getSemantics(button).getSemanticsData().label, isEmpty);
        expect(
          tester
              .getSemantics(button)
              .getSemanticsData()
              .hasAction(ui.SemanticsAction.tap),
          isTrue,
        );
        expect(tester.takeException(), isNull);
      } finally {
        await real.unmountAndClose(tester, h);
        playback.dispose();
        semantics.dispose();
      }
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );
  for (final confirming in [false, true]) {
    testWidgets(
      'inbox stays named and disabled during ${confirming ? 'confirm' : 'save'}',
      (tester) async {
        final semantics = tester.ensureSemantics();
        final h = (await tester.runAsync(real.Harness.create))!;
        final draft = (await tester.runAsync(() async {
          await flow.deliver(h, await flow.source(h));
          return h.materials.createDraft(
            title: 'Saved title',
            text: 'Saved body',
          );
        }))!;
        final store = _GatedStore(h.materials);
        h.materials = store;
        final gate = Completer<void>();
        try {
          await mount(tester, h);
          await tester.tap(find.byKey(const Key('nav-materials')));
          await real.drain(tester);
          await tester.tap(
            find.descendant(
              of: find
                  .ancestor(
                    of: find.text(draft.title),
                    matching: find.byType(Container),
                  )
                  .first,
              matching: find.text('校对草稿'),
            ),
          );
          await tester.pumpAndSettle();
          if (confirming) {
            store.confirmGate = gate;
          } else {
            store.saveGate = gate;
            await tester.enterText(
              find.byKey(const Key('draft-text')),
              'Pending save',
            );
          }
          final action = find.byKey(
            Key(confirming ? 'draft-confirm' : 'draft-save'),
          );
          await tester.ensureVisible(action);
          await tester.tap(action);
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 100));
          final button = find.byKey(inboxKey),
              data = tester.getSemantics(button).getSemanticsData();
          expect(tester.widget<IconButton>(button).onPressed, isNull);
          expect(data.label, isEmpty);
          expect(data.tooltip, '待校对内容 · 1 份');
          expect(data.hasAction(ui.SemanticsAction.tap), isFalse);
          expect(
            find.descendant(of: button, matching: find.text('1')),
            findsOneWidget,
          );
          await tester.tap(button);
          await tester.pump();
          expect(find.byKey(const Key('draft-text')), findsOneWidget);
          expect(
            find.byKey(const Key('reader-candidate-inbox-close')),
            findsNothing,
          );
          gate.complete();
          await real.drain(tester);
          expect(tester.widget<IconButton>(button).onPressed, isNotNull);
          expect(tester.takeException(), isNull);
        } finally {
          if (!gate.isCompleted) gate.complete();
          await real.drain(tester);
          await real.unmountAndClose(tester, h);
          semantics.dispose();
        }
      },
      variant: TargetPlatformVariant.only(TargetPlatform.windows),
    );
  }
}
