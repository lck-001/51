// Widget contracts use real file-backed candidate mutations; operation events
// below are deterministic view fixtures, never evidence of a native worker.
import 'package:client_shell/client_shell.dart';
import 'package:client_shell/src/candidate_review_sheet.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:learning_core/learning_core.dart';
import 'package:material_ui/material_ui.dart';
import 'package:playback_core/playback_core.dart';

import 'client_shell_test.dart' as real;
import 'candidate_review_flow_test.dart' as flow;

final class _Port implements NarrationReviewPort {
  _Port(this.session);
  final _Session session;
  @override
  Future<NarrationReviewSession> openCandidate(String id) async => session;
}

final class _Session implements NarrationReviewSession {
  _Session(this.store, LearningCandidate candidate)
    : view = ValueNotifier(
        NarrationReviewView(
          readonlyState: CandidateNarrationProjection(
            scope: NarrationScope(
              scopeId: 'ui-projection-fixture',
              ownerId: candidate.ownerId,
            ),
            candidate: candidate,
            hasDurableLocalChoice: false,
          ),
        ),
      );
  final LearningCandidateStore store;
  @override
  final ValueNotifier<NarrationReviewView> view;
  int disposed = 0, cancelCalls = 0, readyCalls = 0, existingCalls = 0;
  int? savedRevision;
  int starts = 0, plays = 0, pauses = 0, stops = 0, seeks = 0;
  final dirtyEvents = <bool>[];
  @override
  Future<void> previewStart() async {
    starts++;
  }

  @override
  Future<void> previewPlay() async {
    plays++;
  }

  @override
  Future<void> previewPause() async {
    pauses++;
  }

  @override
  Future<void> previewStop() async {
    stops++;
  }

  @override
  Future<void> previewSeek(Duration position) async {
    seeks++;
  }

  @override
  void editingChanged(bool dirty) {
    dirtyEvents.add(dirty);
  }

  Future<void> publish({
    NarrationOperationView? operation,
    String? error,
    bool hasRunAdmission = false,
    NarrationReviewSelection? selection,
    bool previewEnabled = false,
    NarrationPreviewView preview = const NarrationPreviewView(),
  }) async {
    final c = await store.readCandidate(
      view.value.readonlyState.candidate.candidateId,
    );
    view.value = NarrationReviewView(
      readonlyState: CandidateNarrationProjection(
        scope: view.value.readonlyState.scope,
        candidate: c,
        hasDurableLocalChoice: false,
        hasRunAdmission: hasRunAdmission,
        operation: operation,
        selection: selection,
        resultDigest: operation?.state == NarrationOperationState.attached
            ? 'a' * 64
            : null,
        confirmedVersionId: c.confirmedLearningVersionId,
        confirmationKind: c.confirmedLearningVersionId == null
            ? null
            : NarrationConfirmationKind.legacy,
      ),
      errorMessage: error,
      previewEnabled: previewEnabled,
      preview: preview,
    );
  }

  @override
  Future<void> refresh() => publish();
  @override
  Future<void> save({
    required int expectedRevision,
    required List<LearningSentenceInput> sentences,
  }) async {
    savedRevision = expectedRevision;
    try {
      await store.reviseCandidate(
        candidateId: view.value.readonlyState.candidate.candidateId,
        expectedRevision: expectedRevision,
        sentences: sentences,
      );
      await publish();
    } on LearningStoreException {
      await publish(error: '候选已变化，当前输入已保留。请重新打开核对。');
    }
  }

  @override
  Future<void> confirmTextOnly() async {
    final c = view.value.readonlyState.candidate;
    await store.confirmCandidate(
      candidateId: c.candidateId,
      expectedRevision: c.revision,
    );
    await publish();
  }

  @override
  Future<void> confirmExistingMedia() async {
    existingCalls++;
    await confirmTextOnly();
  }

  @override
  Future<void> confirmReady() async {
    readyCalls++;
  }

  @override
  Future<void> prepareSavedNarration() async {}
  @override
  Future<void> cancelCurrent() async {
    cancelCalls++;
  }

  @override
  Future<void> reject() async {
    final c = view.value.readonlyState.candidate;
    await store.rejectCandidate(
      candidateId: c.candidateId,
      expectedRevision: c.revision,
    );
    await publish();
  }

  @override
  void disposeView() {
    disposed++;
  }
}

Future<_Session> _mount(
  WidgetTester tester,
  real.Harness h, {
  bool Function()? isCurrentScope,
}) async {
  final fixed = (await tester.runAsync(() => flow.source(h)))!;
  final receipt = (await tester.runAsync(() => flow.deliver(h, fixed)))!;
  final store = h.learning as LearningCandidateStore;
  final candidate = (await tester.runAsync(
    () => store.readCandidate(receipt.candidateId),
  ))!;
  final session = _Session(store, candidate);
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1;
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: CandidateReviewSheet(
          candidates: store,
          materials: h.materials,
          candidateId: candidate.candidateId,
          isCurrentScope: isCurrentScope ?? () => true,
          narrationReview: _Port(session),
        ),
      ),
    ),
  );
  await real.drain(tester);
  return session;
}

NarrationOperationView _attachedView() => const NarrationOperationView(
  operationId: 'ui-attached-fixture',
  revision: 1,
  state: NarrationOperationState.attached,
  currentlyApplicable: true,
  workerTerminal: true,
);

PlaybackSnapshot _playbackView({
  bool seek = true,
  PlaybackActual actual = PlaybackActual.paused,
}) => PlaybackSnapshot(
  item: const PlaybackItem(
    ownerId: 'synthetic-widget-owner',
    itemId: 'narration-preview-fixture',
    itemRevision: '1',
    kind: MediaKind.audio,
  ),
  token: const PlaybackToken(
    ownerId: 'synthetic-widget-owner',
    itemId: 'narration-preview-fixture',
    itemRevision: '1',
    generation: 1,
    commandEpoch: 1,
  ),
  intent: actual == PlaybackActual.playing
      ? PlaybackIntent.playing
      : PlaybackIntent.paused,
  actual: actual,
  pauseCauses: const {},
  resources: const {},
  requiresFreshPlay: false,
  foreground: true,
  position: const Duration(seconds: 2),
  duration: const Duration(seconds: 8),
  rate: 1,
  capabilities: PlaybackCapabilities(seek: seek),
  pendingSeek: null,
  error: null,
  hostReady: true,
  captureEpoch: 0,
  seekPositionApplied: false,
  seekFrameReady: false,
);

void main() {
  testWidgets(
    'unavailable is explicit, text-only creates one real partial without playback',
    (tester) async {
      final h = (await tester.runAsync(real.Harness.create))!;
      try {
        final session = await _mount(tester, h);
        expect(find.textContaining('当前朗读服务未接入'), findsOneWidget);
        expect(find.textContaining('试听'), findsNothing);
        await flow.tap(
          tester,
          find.byKey(const Key('candidate-confirm-text-only')),
        );
        await real.drain(tester);
        final c = (await tester.runAsync(
          () => session.store.readCandidate(
            session.view.value.readonlyState.candidate.candidateId,
          ),
        ))!;
        expect(c.state, LearningCandidateState.confirmed);
        final version = (await tester.runAsync(
          () => h.learning.readVersion(c.confirmedLearningVersionId!),
        ))!;
        expect(version.state, LearningState.partial);
        expect(find.text('已加入文字学习，暂无配套音频。'), findsOneWidget);
        expect(session.readyCalls, 0);
        await tester.pumpWidget(const SizedBox());
        expect(session.disposed, 1);
      } finally {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
        await tester.runAsync(h.close);
      }
    },
  );

  testWidgets(
    'refresh preserves dirty text and base revision, conflict remains visible',
    (tester) async {
      final h = (await tester.runAsync(real.Harness.create))!;
      try {
        final session = await _mount(tester, h);
        final initial = session.view.value.readonlyState.candidate;
        await tester.enterText(
          find.byKey(const Key('candidate-english-0')),
          'My unsaved wording.',
        );
        await tester.runAsync(() async {
          await session.store.reviseCandidate(
            candidateId: initial.candidateId,
            expectedRevision: initial.revision,
            sentences: const [
              LearningSentenceInput(
                english: 'A separate saved edit.',
                translation: '另一次保存。',
              ),
            ],
          );
          await session.publish();
        });
        await tester.pump();
        expect(
          tester
              .widget<TextField>(find.byKey(const Key('candidate-english-0')))
              .controller!
              .text,
          'My unsaved wording.',
        );
        await flow.tap(tester, find.byKey(const Key('candidate-save')));
        await real.drain(tester);
        expect(session.savedRevision, initial.revision);
        expect(find.textContaining('候选已变化'), findsOneWidget);
        expect(
          tester
              .widget<TextField>(find.byKey(const Key('candidate-english-0')))
              .controller!
              .text,
          'My unsaved wording.',
        );
        final stored = (await tester.runAsync(
          () => session.store.readCandidate(initial.candidateId),
        ))!;
        expect(stored.sentences.single.english, 'A separate saved edit.');
        await tester.pumpWidget(const SizedBox());
      } finally {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
        await tester.runAsync(h.close);
      }
    },
  );

  testWidgets(
    'running remains editable; stop request does not fabricate terminal',
    (tester) async {
      final h = (await tester.runAsync(real.Harness.create))!;
      try {
        final session = await _mount(tester, h);
        await tester.runAsync(
          () => session.publish(
            operation: const NarrationOperationView(
              operationId: 'ui-view-only',
              revision: 1,
              state: NarrationOperationState.running,
              currentlyApplicable: true,
              workerTerminal: false,
            ),
          ),
        );
        await tester.pump();
        expect(
          tester
              .widget<TextField>(find.byKey(const Key('candidate-english-0')))
              .enabled,
          isTrue,
        );
        await flow.tap(
          tester,
          find.byKey(const Key('candidate-cancel-narration')),
        );
        expect(session.cancelCalls, 1);
        expect(find.textContaining('正在生成朗读'), findsOneWidget);
        expect(find.textContaining('已取消'), findsNothing);
        await tester.runAsync(
          () => session.publish(
            operation: const NarrationOperationView(
              operationId: 'ui-cancelled-before-run',
              revision: 2,
              state: NarrationOperationState.cancelled,
              currentlyApplicable: false,
            ),
          ),
        );
        await tester.pump();
        expect(find.text('已取消，未启动朗读。'), findsOneWidget);
        await tester.pumpWidget(const SizedBox());
        expect(session.cancelCalls, 1);
        expect(session.disposed, 1);
      } finally {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
        await tester.runAsync(h.close);
      }
    },
  );
  testWidgets(
    'background sentence count change asks to reopen without corrupting editor',
    (tester) async {
      final h = (await tester.runAsync(real.Harness.create))!;
      try {
        final session = await _mount(tester, h);
        final initial = session.view.value.readonlyState.candidate;
        await tester.runAsync(() async {
          await session.store.reviseCandidate(
            candidateId: initial.candidateId,
            expectedRevision: initial.revision,
            sentences: const [
              LearningSentenceInput(
                english: 'First new sentence.',
                translation: '第一句。',
              ),
              LearningSentenceInput(
                english: 'Second new sentence.',
                translation: '第二句。',
              ),
            ],
          );
          await session.publish();
        });
        await tester.pump();
        expect(find.text('候选句子已变化，请返回重新打开核对。'), findsOneWidget);
        final field = tester.widget<TextField>(
          find.byKey(const Key('candidate-english-0')),
        );
        expect(field.controller!.text, initial.sentences.single.english);
        expect(field.enabled, isFalse);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
      } finally {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
        await tester.runAsync(h.close);
      }
    },
  );
  testWidgets(
    'scope loss across clean confirmation await dispatches zero owner confirms',
    (tester) async {
      final h = (await tester.runAsync(real.Harness.create))!;
      var active = true;
      try {
        final session = await _mount(tester, h, isCurrentScope: () => active);
        // Display-only external-route fixture; actual B2 media qualification is
        // covered by owner/Core tests, not claimed by this dispatch guard test.
        await tester.runAsync(
          () => session.publish(selection: NarrationReviewSelection.externalB2),
        );
        await tester.pump();
        final confirm = find.byKey(const Key('candidate-confirm'));
        await tester.ensureVisible(confirm);
        final action = tester.widget<FilledButton>(confirm).onPressed!;
        action();
        active = false;
        await real.drain(tester);
        expect(session.existingCalls, 0);
        final stored = (await tester.runAsync(
          () => session.store.readCandidate(
            session.view.value.readonlyState.candidate.candidateId,
          ),
        ))!;
        expect(stored.state, LearningCandidateState.pendingReview);
        await tester.pumpWidget(const SizedBox());
      } finally {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
        await tester.runAsync(h.close);
      }
    },
  );
  testWidgets(
    'preview starts only on explicit click; dirty sync seals and clean never auto plays',
    (tester) async {
      final h = (await tester.runAsync(real.Harness.create))!;
      try {
        final session = await _mount(tester, h);
        await tester.runAsync(
          () =>
              session.publish(operation: _attachedView(), previewEnabled: true),
        );
        await tester.pump();
        expect(session.starts, 0);
        await flow.tap(
          tester,
          find.byKey(const Key('candidate-preview-start')),
        );
        expect(session.starts, 1);
        await tester.ensureVisible(
          find.byKey(const Key('candidate-english-0')),
        );
        await tester.enterText(
          find.byKey(const Key('candidate-english-0')),
          'An unsaved change.',
        );
        expect(session.dirtyEvents.last, isTrue);
        await tester.enterText(
          find.byKey(const Key('candidate-english-0')),
          'Here is the supplied plan.',
        );
        expect(session.dirtyEvents.last, isFalse);
        expect(session.starts, 1);
        expect(session.plays, 0);
        await tester.pumpWidget(const SizedBox());
      } finally {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
        await tester.runAsync(h.close);
      }
    },
  );

  testWidgets(
    'preview opening leaves editing and close available; stop is explicit',
    (tester) async {
      final h = (await tester.runAsync(real.Harness.create))!;
      try {
        final session = await _mount(tester, h);
        await tester.runAsync(
          () => session.publish(
            operation: _attachedView(),
            previewEnabled: true,
            preview: const NarrationPreviewView(
              phase: NarrationPreviewPhase.opening,
            ),
          ),
        );
        await tester.pump();
        expect(
          tester
              .widget<TextField>(find.byKey(const Key('candidate-english-0')))
              .enabled,
          isTrue,
        );
        expect(
          tester
              .widget<IconButton>(find.byKey(const Key('candidate-close')))
              .onPressed,
          isNotNull,
        );
        await flow.tap(tester, find.byKey(const Key('candidate-preview-stop')));
        expect(session.stops, 1);
        expect(session.starts, 0);
        await tester.pumpWidget(const SizedBox());
      } finally {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
        await tester.runAsync(h.close);
      }
    },
  );

  testWidgets(
    'preview renders real position; unsupported seek has no slider; pause uses explicit owner command',
    (tester) async {
      final h = (await tester.runAsync(real.Harness.create))!;
      try {
        final session = await _mount(tester, h);
        await tester.runAsync(
          () => session.publish(
            operation: _attachedView(),
            previewEnabled: true,
            preview: NarrationPreviewView(
              phase: NarrationPreviewPhase.ready,
              snapshot: _playbackView(
                seek: false,
                actual: PlaybackActual.playing,
              ),
            ),
          ),
        );
        await tester.pump();
        await tester.scrollUntilVisible(
          find.byKey(const Key('candidate-preview-toggle')),
          150,
          scrollable: find
              .descendant(
                of: find.byType(ListView).last,
                matching: find.byType(Scrollable),
              )
              .first,
        );
        expect(find.byKey(const Key('candidate-preview-seek')), findsNothing);
        expect(find.text('0:02 / 0:08'), findsOneWidget);
        await flow.tap(
          tester,
          find.byKey(const Key('candidate-preview-toggle')),
        );
        expect(session.pauses, 1);
        expect(session.plays, 0);
        expect(session.seeks, 0);
        await tester.pumpWidget(const SizedBox());
      } finally {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
        await tester.runAsync(h.close);
      }
    },
  );
  testWidgets(
    'disabled preview retains unknown stop and error, never grants playback',
    (tester) async {
      final h = (await tester.runAsync(real.Harness.create))!;
      try {
        final session = await _mount(tester, h);
        await tester.runAsync(
          () => session.publish(
            operation: _attachedView(),
            previewEnabled: false,
            preview: const NarrationPreviewView(
              phase: NarrationPreviewPhase.unknown,
              errorMessage: '停止尚待核查。',
            ),
          ),
        );
        await tester.pump();
        await flow.tap(tester, find.byKey(const Key('candidate-preview-stop')));
        expect(find.text('重试停止'), findsOneWidget);
        expect(find.text('停止尚待核查。'), findsOneWidget);
        expect(session.stops, 1);
        expect(session.starts, 0);
        expect(session.plays, 0);
        expect(find.byKey(const Key('candidate-preview-start')), findsNothing);
        await tester.pumpWidget(const SizedBox());
      } finally {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
        await tester.runAsync(h.close);
      }
    },
  );

  testWidgets('dirty opening with disabled preview retains close and stop', (
    tester,
  ) async {
    final h = (await tester.runAsync(real.Harness.create))!;
    try {
      final session = await _mount(tester, h);
      await tester.enterText(
        find.byKey(const Key('candidate-english-0')),
        'Unsaved wording.',
      );
      await tester.runAsync(
        () => session.publish(
          operation: _attachedView(),
          previewEnabled: false,
          preview: const NarrationPreviewView(
            phase: NarrationPreviewPhase.opening,
          ),
        ),
      );
      await tester.pump();
      expect(session.dirtyEvents.last, isTrue);
      expect(
        tester
            .widget<IconButton>(find.byKey(const Key('candidate-close')))
            .onPressed,
        isNotNull,
      );
      await flow.tap(tester, find.byKey(const Key('candidate-preview-stop')));
      expect(session.stops, 1);
      expect(session.starts, 0);
      await tester.pumpWidget(const SizedBox());
    } finally {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
      await tester.runAsync(h.close);
    }
  });
}
