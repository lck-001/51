import 'dart:ui' as ui;

import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'client_shell_test.dart' as real;
import 'candidate_review_flow_test.dart' as flow;

void main() {
  testWidgets(
    'candidate dialog owns content bounds and keeps title inputs actions as semantic children',
    (tester) async {
      final semantics = tester.ensureSemantics();
      final h = (await tester.runAsync(real.Harness.create))!;
      final receipt = (await tester.runAsync(() async {
        final source = await flow.source(h);
        return flow.deliver(h, source);
      }))!;
      try {
        await flow.mount(tester, h);
        tester.view.physicalSize = const Size(900, 900);
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(Key('candidate-review-${receipt.candidateId}')),
        );
        await real.drain(tester);
        final boundary = find.byKey(const Key('candidate-dialog'));
        expect(boundary, findsOneWidget);
        final widget = tester.widget<Semantics>(boundary);
        expect(widget.container, isTrue);
        expect(widget.explicitChildNodes, isTrue);
        final dialog = tester.getSemantics(boundary);
        expect(dialog.role, ui.SemanticsRole.dialog);
        expect(dialog.getSemanticsData().label, '校对学习候选');
        final box = tester.getRect(boundary);
        expect(box.height, closeTo(810, .1));
        expect(box.height, lessThan(tester.view.physicalSize.height));
        expect(box.top, greaterThan(0));
        expect(dialog.rect.size, box.size);
        final children = <SemanticsNode>[];
        void collect(SemanticsNode parent) {
          parent.visitChildren((child) {
            children.add(child);
            collect(child);
            return true;
          });
        }

        collect(dialog);
        expect(
          children.any((n) => n.getSemanticsData().label == '校对学习候选'),
          isTrue,
        );
        final ids = children.map((n) => n.id).toSet();
        for (final key in [
          'candidate-english-0',
          'candidate-chinese-0',
          'candidate-save',
          'candidate-confirm',
          'candidate-close',
        ]) {
          final finder = find.byKey(Key(key));
          expect(finder, findsOneWidget);
          final child = tester.getSemantics(finder);
          expect(child.id, isNot(dialog.id));
          expect(
            ids,
            contains(child.id),
            reason:
                '$key must remain a child, not be hidden/merged into dialog',
          );
          expect(box.contains(tester.getRect(finder).center), isTrue);
        }
        expect(
          tester
              .getSemantics(find.byKey(const Key('candidate-english-0')))
              .getSemanticsData()
              .value,
          'Here is the supplied plan.',
        );
        expect(
          tester
              .getSemantics(find.byKey(const Key('candidate-chinese-0')))
              .getSemanticsData()
              .value,
          '这是送入的计划。',
        );
        expect(
          tester
              .getSemantics(find.byKey(const Key('candidate-confirm')))
              .getSemanticsData()
              .hasAction(ui.SemanticsAction.tap),
          isTrue,
        );
        expect(tester.takeException(), isNull);
      } finally {
        await real.unmountAndClose(tester, h);
        semantics.dispose();
      }
    },
  );
}
