// Real file Stores and the full shell; synthetic media is never played.
import 'dart:ui' as ui;

import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'candidate_media_flow_test.dart' as media;
import 'candidate_review_flow_test.dart' as flow;
import 'client_shell_test.dart' as real;

void main() {
  for (final withMedia in [false, true]) {
    testWidgets(
      'pending ${withMedia ? 'media' : 'text'} candidate owns an accessible button',
      (tester) async {
        final semantics = tester.ensureSemantics();
        final h = (await tester.runAsync(real.Harness.create))!;
        try {
          final id = (await tester.runAsync(() async {
            if (withMedia) return media.media(h);
            return (await flow.deliver(h, await flow.source(h))).candidateId;
          }))!;
          await flow.mount(tester, h);
          final card = find.byKey(Key('candidate-review-$id'));
          expect(card, findsOneWidget);
          final subtitle = withMedia
              ? '1 句 · 含音频待校对 · 受控测试内容'
              : '1 句 · 文字待校对 · 受控测试内容';
          expect(find.text('UI candidate source'), findsOneWidget);
          expect(find.text(subtitle), findsOneWidget);

          var root = tester.getSemantics(card);
          while (root.parent != null) {
            root = root.parent!;
          }
          final matches = <SemanticsNode>[];
          void visit(SemanticsNode node) {
            final data = node.getSemanticsData();
            if (data.label == 'UI candidate source\n$subtitle' &&
                data.hasFlag(ui.SemanticsFlag.isButton) &&
                data.hasAction(ui.SemanticsAction.tap)) {
              matches.add(node);
            }
            node.visitChildren((child) {
              visit(child);
              return true;
            });
          }

          visit(root);
          expect(matches, hasLength(1),
              reason: 'Inbox introduction must not absorb the candidate button.');
          tester.binding.pipelineOwner.semanticsOwner!
              .performAction(matches.single.id, ui.SemanticsAction.tap);
          await real.drain(tester);
          await tester.pumpAndSettle();
          expect(find.byKey(const Key('candidate-confirm')), findsOneWidget);
          expect(find.text('确认加入学习'), findsOneWidget);
          expect(tester.takeException(), isNull);
        } finally {
          await real.unmountAndClose(tester, h);
          semantics.dispose();
        }
      },
    );
  }
}
