// Real production shell + synthetic temp stores; headless Windows semantics.
// No native window, actor, profile, SDK, audio or business generation.
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:client_shell/client_shell.dart';
import 'package:learning_core/learning_core.dart';
import 'package:material_ui/material_ui.dart';

import 'client_shell_test.dart' as real;
import 'candidate_review_flow_test.dart' as flow;
import 'reader_resume_test.dart' as resume;

Rect globalRect(SemanticsNode node) {
  final chain = <SemanticsNode>[];
  for (SemanticsNode? n = node; n != null; n = n.parent) {
    chain.add(n);
  }
  final matrix = Matrix4.identity();
  for (final n in chain.reversed) {
    if (n.transform != null) matrix.multiply(n.transform!);
  }
  return MatrixUtils.transformRect(matrix, node.rect);
}

List<SemanticsNode> ancestors(SemanticsNode node) {
  final out = <SemanticsNode>[];
  for (SemanticsNode? n = node.parent; n != null; n = n.parent) {
    out.add(n);
  }
  return out;
}

bool containsRect(Rect outer, Rect inner) =>
    outer.inflate(.1).contains(inner.topLeft) &&
    outer.inflate(.1).contains(inner.bottomRight);

void main() {
  for (final viewport in [
    (const Size(390, 844), 1.0),
    (const Size(1024, 768), 1.25),
    (const Size(1280, 800), 2.0),
  ]) {
    for (final scrolled in [false, true]) {
      testWidgets(
        'bounded inbox content viewport=${viewport.$1} dpr=${viewport.$2} scrolled=$scrolled',
        (tester) async {
          final sem = tester.ensureSemantics();
          final h = (await tester.runAsync(real.Harness.create))!;
          final playback = ValueNotifier(const ClientPlaybackView());
          final ready = (await tester.runAsync(
            () => h.ready('Synthetic fixed A'),
          ))!;
          final ids = <String>[];
          await tester.runAsync(() async {
            for (var i = 0; i < (scrolled ? 12 : 1); i++) {
              final draft = await h.materials.createDraft(
                title: 'Synthetic pending $i',
                text: flow.originalText,
              );
              final source = await h.materials.confirmVersion(
                materialId: draft.materialId,
                expectedRevision: draft.revision,
              );
              final receipt = await (h.learning as LearningCandidateStore)
                  .receiveCandidate(
                    sender: const CandidateSender(
                      integrationId: 'synthetic-modal-semantics',
                      transport: CandidateTransport.controlledTest,
                    ),
                    input: LearningCandidateInput(
                      materialId: source.materialId,
                      materialVersionId: source.versionId,
                      sourceTextSha256: flow.originalSha,
                      deliveryId: 'synthetic-modal-$i',
                      sentences: const [
                        LearningSentenceInput(
                          english: 'Synthetic supplied sentence.',
                          translation: '合成观察句。',
                        ),
                      ],
                      declaration: const SourceDeclaration(
                        preparation: 'Synthetic',
                        provider: 'Synthetic',
                        model: 'Synthetic',
                      ),
                    ),
                  );
              ids.add(receipt.candidateId);
            }
          });
          try {
            tester.view.physicalSize = viewport.$1 * viewport.$2;
            tester.view.devicePixelRatio = viewport.$2;
            await tester.pumpWidget(
              MaterialApp(
                theme: ShiyuClientTokens.lightTheme(),
                home: ShiyuClientShell(
                  materials: h.materials,
                  learning: h.learning,
                  playback: playback,
                  onOpenLearning: (v) async {
                    playback.value = ClientPlaybackView(
                      learningVersionId: v.binding.learningVersionId,
                      snapshot: resume.paused(v),
                    );
                  },
                ),
              ),
            );
            await real.drain(tester);
            await flow.tap(
              tester,
              find.byKey(
                Key('learning-select-${ready.binding.learningVersionId}'),
              ),
            );
            final reader = find.byKey(const Key('learning-reader'));
            await tester.tap(find.byKey(const Key('open-candidate-inbox')));
            await tester.pumpAndSettle();
            final header = find.byKey(
              const Key('reader-candidate-inbox-close'),
            );
            final headerBefore = tester.getRect(header);
            Finder target = find.byKey(Key('candidate-review-${ids.first}'));
            if (scrolled) {
              for (final id in ids) {
                final f = find.byKey(Key('candidate-review-$id'));
                if (tester.getRect(f).top > tester.getRect(target).top)
                  target = f;
              }
            }
            final scroll = find
                .descendant(
                  of: find
                      .ancestor(
                        of: header,
                        matching: find.byType(FractionallySizedBox),
                      )
                      .first,
                  matching: find.byType(Scrollable),
                )
                .first;
            if (scrolled) {
              await tester.scrollUntilVisible(
                target,
                180,
                scrollable: scroll,
                maxScrolls: 40,
              );
              await Scrollable.ensureVisible(
                target.evaluate().single,
                alignment: .5,
              );
              await tester.pumpAndSettle();
            }
            final sheetFinder = find
                .ancestor(
                  of: header,
                  matching: find.byType(FractionallySizedBox),
                )
                .first;
            final logicalSheet = tester.getRect(sheetFinder);
            final sheet = Rect.fromLTRB(
              logicalSheet.left * viewport.$2,
              logicalSheet.top * viewport.$2,
              logicalSheet.right * viewport.$2,
              logicalSheet.bottom * viewport.$2,
            );
            final render = Offset.zero & (viewport.$1 * viewport.$2);
            final scrollOffset = tester
                .state<ScrollableState>(scroll)
                .position
                .pixels;
            if (scrolled)
              expect(
                scrollOffset,
                greaterThan(0),
                reason:
                    'Exercise real scroll clipping, not just a second fixture',
              );
            final headerNode = tester.getSemantics(header),
                targetNode = tester.getSemantics(target);
            final hr = globalRect(headerNode), tr = globalRect(targetNode);
            final targetParents = ancestors(targetNode)
                .map((n) => n.id)
                .toSet();
            final common = ancestors(headerNode)
                .where((n) => targetParents.contains(n.id))
                .toList();
            final bounded = common.where((n) {
              final r = globalRect(n);
              return containsRect(sheet, r) &&
                  containsRect(r, hr) &&
                  containsRect(r, tr) &&
                  r.width > 0 &&
                  r.height > 0 &&
                  r.height < render.height - 1;
            }).toList();
            expect(
              tester.getRect(header),
              headerBefore,
              reason: 'Scroll leaves fixed header in place',
            );
            expect(containsRect(sheet, hr), isTrue);
            expect(containsRect(sheet, tr), isTrue);
            expect(headerNode.getSemanticsData().label, '返回阅读');
            expect(
              headerNode.getSemanticsData().hasAction(ui.SemanticsAction.tap),
              isTrue,
            );
            expect(
              targetNode.getSemanticsData().hasAction(ui.SemanticsAction.tap),
              isTrue,
            );
            expect(
              bounded,
              isNotEmpty,
              reason: 'Header and candidate must share a real content-sized semantics ancestor, never full-render route/barrier',
            );
            if (scrolled) {
              final text = find
                  .descendant(of: header, matching: find.byType(Text))
                  .first;
              Focus.of(tester.element(text)).requestFocus();
              await tester.pump();
              await tester.sendKeyEvent(LogicalKeyboardKey.enter);
            } else {
              await tester.tap(header);
            }
            await tester.pumpAndSettle();
            expect(header, findsNothing);
            expect(reader, findsOneWidget);
            expect(
              playback.value.learningVersionId,
              ready.binding.learningVersionId,
            );
            if (!scrolled) {
              await tester.tap(find.byKey(const Key('open-candidate-inbox')));
              await tester.pumpAndSettle();
              // Headless Widget barrier input, never host mouse input.
              await tester.tapAt(
                Offset(viewport.$1.width / 2, logicalSheet.top / 2),
              );
              await tester.pumpAndSettle();
              expect(header, findsNothing);
              expect(reader, findsOneWidget);
            }
            expect(tester.takeException(), isNull);
          } finally {
            await real.unmountAndClose(tester, h);
            playback.dispose();
            sem.dispose();
          }
        },
        variant: TargetPlatformVariant.only(TargetPlatform.windows),
      );
    }
  }
}
