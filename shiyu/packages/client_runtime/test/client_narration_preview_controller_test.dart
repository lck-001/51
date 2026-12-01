import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:client_shell/client_shell.dart';
import 'package:client_runtime/client_narration_preview.dart';
import 'package:learning_core/learning_core.dart';

import 'client_narration_controller_test.dart' as real;

final class PreviewProbe implements NarrationPreviewOwner {
  @override
  final ValueNotifier<NarrationPreviewView> view = ValueNotifier(
    const NarrationPreviewView(),
  );
  final openEntered = Completer<void>(),
      openRelease = Completer<void>(),
      stopRelease = Completer<void>();
  bool holdOpen = false, holdStop = false, retired = false;
  int generation = 0, invalidations = 0, plays = 0, pauses = 0, seeks = 0;
  String? activeView, activeCandidate;
  @override
  Future<void> open({
    required String viewId,
    required CandidateNarrationProjection expected,
  }) async {
    final epoch = ++generation;
    activeView = viewId;
    activeCandidate = expected.candidate.candidateId;
    view.value = NarrationPreviewView(
      phase: NarrationPreviewPhase.opening,
      viewId: viewId,
      candidateId: activeCandidate,
    );
    if (!openEntered.isCompleted) openEntered.complete();
    if (holdOpen) await openRelease.future;
    if (retired || epoch != generation) return;
    view.value = NarrationPreviewView(
      phase: NarrationPreviewPhase.ready,
      viewId: viewId,
      candidateId: activeCandidate,
    );
  }

  @override
  Future<void> play({required String viewId}) async {
    if (!retired && viewId == activeView) plays++;
  }

  @override
  Future<void> pause({required String viewId}) async {
    if (!retired && viewId == activeView) pauses++;
  }

  @override
  Future<void> seek({
    required String viewId,
    required Duration position,
  }) async {
    if (!retired && viewId == activeView) seeks++;
  }

  @override
  Future<void> stop({String? candidateId, String? viewId}) =>
      invalidate(candidateId: candidateId, viewId: viewId);
  @override
  Future<void> invalidate({String? candidateId, String? viewId}) async {
    if ((candidateId != null && candidateId != activeCandidate) ||
        (viewId != null && viewId != activeView))
      return;
    invalidations++;
    generation++;
    if (holdStop) await stopRelease.future;
    view.value = const NarrationPreviewView();
    activeView = null;
    activeCandidate = null;
  }

  @override
  void retire() {
    retired = true;
    generation++;
  }

  @override
  Future<void> drain() async {
    if (holdOpen && openEntered.isCompleted) await openRelease.future;
    if (holdStop) await stopRelease.future;
  }
}

void main() {
  test('opening preview does not lock panel and dirty synchronously fences its own view', () async {
    final preview = PreviewProbe()
      ..holdOpen = true
      ..holdStop = true;
    final h = await real.Harness.open(configured: true, previewOwner: preview);
    final s = await h.controller.openCandidate(h.id);
    try {
      await s.prepareSavedNarration();
      await real.until(
        () =>
            s.view.value.readonlyState.operation?.state ==
            NarrationOperationState.attached,
      );
      final start = s.previewStart();
      await preview.openEntered.future;
      expect(s.view.value.commandBusy, isFalse);
      expect(s.view.value.preview.phase, NarrationPreviewPhase.opening);
      s.editingChanged(true);
      expect(preview.invalidations, 1);
      expect(s.view.value.previewEnabled, isFalse);
      s.disposeView();
      preview.openRelease.complete();
      preview.stopRelease.complete();
      await start;
      expect(await h.learning.listVersions(), isEmpty);
    } finally {
      if (!preview.openRelease.isCompleted) preview.openRelease.complete();
      if (!preview.stopRelease.isCompleted) preview.stopRelease.complete();
      s.disposeView();
      await h.close();
    }
  });
  test('old view detach cannot stop newer preview; commands use its opaque identity', () async {
    final preview = PreviewProbe(),
        h = await real.Harness.open(configured: true, previewOwner: preview);
    final a = await h.controller.openCandidate(h.id),
        b = await h.controller.openCandidate(h.id);
    try {
      await a.prepareSavedNarration();
      await real.until(
        () =>
            a.view.value.readonlyState.operation?.state ==
            NarrationOperationState.attached,
      );
      await a.previewStart();
      final first = preview.activeView;
      await b.previewStart();
      final second = preview.activeView;
      expect(second, isNot(first));
      expect(a.view.value.preview.phase, NarrationPreviewPhase.idle);
      await a.previewStop();
      expect(
        preview.activeView,
        second,
        reason: 'even an explicit late old-view Stop is scoped',
      );
      a.disposeView();
      await h.controller.drain();
      expect(preview.activeView, second);
      expect(b.view.value.preview.phase, NarrationPreviewPhase.ready);
      await b.previewPlay();
      await b.previewPause();
      await b.previewSeek(const Duration(milliseconds: 200));
      expect(preview.plays, 1);
      expect(preview.pauses, 1);
      expect(preview.seeks, 1);
      final before = preview.plays;
      b.editingChanged(true);
      b.editingChanged(false);
      expect(preview.plays, before);
      expect(await h.learning.listVersions(), isEmpty);
      expect((await h.persisted())['checkpoints'], isEmpty);
    } finally {
      a.disposeView();
      b.disposeView();
      await h.close();
    }
  });
  test(
    'mutation waits actual preview stop then rechecks original revision',
    () async {
      final preview = PreviewProbe(),
          h = await real.Harness.open(configured: true, previewOwner: preview);
      final s = await h.controller.openCandidate(h.id);
      try {
        await s.prepareSavedNarration();
        await real.until(
          () =>
              s.view.value.readonlyState.operation?.state ==
              NarrationOperationState.attached,
        );
        await s.previewStart();
        preview.holdStop = true;
        final intended = s.view.value.readonlyState.candidate.revision;
        final confirming = s.confirmReady();
        expect(preview.invalidations, 1);
        expect(await h.learning.listVersions(), isEmpty);
        await h.learning.reviseCandidate(
          candidateId: h.id,
          expectedRevision: intended,
          sentences: const [
            LearningSentenceInput(
              english: real.english,
              translation: '异步停止期间更新的中文。',
            ),
          ],
        );
        preview.stopRelease.complete();
        await confirming;
        expect(s.view.value.errorMessage, contains('已更新'));
        expect(await h.learning.listVersions(), isEmpty);
      } finally {
        if (!preview.stopRelease.isCompleted) preview.stopRelease.complete();
        s.disposeView();
        await h.close();
      }
    },
  );
  test(
    'retire seals new preview and drain retains admitted open and stop work',
    () async {
      final preview = PreviewProbe()
        ..holdOpen = true
        ..holdStop = true;
      final h = await real.Harness.open(
        configured: true,
        previewOwner: preview,
      );
      final s = await h.controller.openCandidate(h.id);
      try {
        await s.prepareSavedNarration();
        await real.until(
          () =>
              s.view.value.readonlyState.operation?.state ==
              NarrationOperationState.attached,
        );
        final opening = s.previewStart();
        await preview.openEntered.future;
        h.controller.retire();
        expect(preview.retired, isTrue);
        var drained = false;
        final draining = h.controller.drain().then((_) => drained = true);
        await Future<void>.delayed(const Duration(milliseconds: 30));
        expect(drained, isFalse);
        await s.previewPlay();
        expect(preview.plays, 0);
        preview.openRelease.complete();
        preview.stopRelease.complete();
        await opening;
        await draining;
        expect(await h.learning.listVersions(), isEmpty);
      } finally {
        if (!preview.openRelease.isCompleted) preview.openRelease.complete();
        if (!preview.stopRelease.isCompleted) preview.stopRelease.complete();
        s.disposeView();
        await h.close();
      }
    },
  );
  test(
    'dirty edits during actual stop cannot confirm the previously clean click',
    () async {
      final preview = PreviewProbe(),
          h = await real.Harness.open(configured: true, previewOwner: preview);
      final s = await h.controller.openCandidate(h.id);
      try {
        await s.prepareSavedNarration();
        await real.until(
          () =>
              s.view.value.readonlyState.operation?.state ==
              NarrationOperationState.attached,
        );
        await s.previewStart();
        preview.holdStop = true;
        final confirming = s.confirmReady();
        s.editingChanged(true);
        preview.stopRelease.complete();
        await confirming;
        expect(await h.learning.listVersions(), isEmpty);
        expect(s.view.value.errorMessage, contains('已更新'));
        await s.confirmTextOnly();
        await s.prepareSavedNarration();
        expect(await h.learning.listVersions(), isEmpty);
        expect(s.view.value.previewEnabled, isFalse);
        expect(h.worker.calls, 1);
      } finally {
        if (!preview.stopRelease.isCompleted) preview.stopRelease.complete();
        s.disposeView();
        await h.close();
      }
    },
  );
  test('atomic background projection change actively fences an already opened preview', () async {
    final preview = PreviewProbe(),
        h = await real.Harness.open(configured: true, previewOwner: preview);
    final s = await h.controller.openCandidate(h.id);
    try {
      await s.prepareSavedNarration();
      await real.until(
        () =>
            s.view.value.readonlyState.operation?.state ==
            NarrationOperationState.attached,
      );
      await s.previewStart();
      final revision = s.view.value.readonlyState.candidate.revision;
      await h.learning.reviseCandidate(
        candidateId: h.id,
        expectedRevision: revision,
        sentences: const [
          LearningSentenceInput(
            english: 'An edited sentence.',
            translation: '新英文使原试听失效。',
          ),
        ],
      );
      await s.refresh();
      expect(preview.invalidations, greaterThan(0));
      expect(preview.activeView, isNull);
      expect(s.view.value.previewEnabled, isFalse);
      expect(await h.learning.listVersions(), isEmpty);
    } finally {
      s.disposeView();
      await h.close();
    }
  });
  test('dirty then clean during initial read never revives an earlier preview Start', () async {
    final preview = PreviewProbe(),
        h = await real.Harness.open(configured: true, previewOwner: preview);
    final s = await h.controller.openCandidate(h.id);
    try {
      await s.prepareSavedNarration();
      await real.until(
        () =>
            s.view.value.readonlyState.operation?.state ==
            NarrationOperationState.attached,
      );
      final opening = s.previewStart();
      s.editingChanged(true);
      s.editingChanged(false);
      await opening;
      expect(
        preview.openEntered.isCompleted,
        isFalse,
        reason: 'dirty=false cannot revive the superseded start intent',
      );
      expect(await h.learning.listVersions(), isEmpty);
    } finally {
      s.disposeView();
      await h.close();
    }
  });
}
