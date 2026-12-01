import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:client_runtime/client_runtime.dart';
import 'package:client_shell/client_shell.dart';
import 'package:client_shell/src/candidate_review_sheet.dart';
import 'package:learning_core/learning_core.dart';
import 'package:material_core/material_core.dart';

import '../../learning_core/test/wav_fixture.dart';
import 'support/narration_real_io.dart';

const english = 'We process only new partitions.';
const sentence = LearningSentenceInput(
  english: english,
  translation: '我们只处理新增分区。',
);
NarrationVoiceConfig voice() => NarrationVoiceConfig(
  engineFamily: 'System.Speech',
  runtimeIdentity: 'synthetic-test-only',
  runtimeEvidenceSha256: 'a' * 64,
  voiceId: 'synthetic',
  voiceName: 'Synthetic test voice',
  helperBuildSha256: 'b' * 64,
);
NarrationProcessingChoice choice() => NarrationProcessingChoice(
  usePurpose: NarrationUsePurpose.originalSyntheticPrivateTest,
  rightsEvidence: 'Synthetic mechanism test, no Speech.',
  disclosureId: 'n3-test',
  networkPolicy: NarrationNetworkPolicy.unknownEnginePublicSampleOnly,
);

final class Gate implements NarrationResourceGate {
  bool hold = false, refuse = false;
  final entered = Completer<void>(), release = Completer<void>();
  @override
  Future<void> requireAvailable({
    required NarrationSnapshot snapshot,
    required NarrationVoiceConfig voiceConfig,
    required NarrationProcessingChoice processingChoice,
  }) async {
    expect(snapshot.sentences.single.english, english);
    if (refuse)
      throw const NarrationException(NarrationErrorCode.resourceUnavailable);
    if (hold) {
      if (!entered.isCompleted) entered.complete();
      await release.future;
    }
  }
}

final class Worker implements NarrationWorker {
  bool hold = false;
  int calls = 0;
  final entered = Completer<void>(), release = Completer<void>();
  @override
  Future<NarrationWorkerOutput> run(
    NarrationWorkerInput input, {
    required Future<void> stopRequested,
  }) async {
    calls++;
    if (!entered.isCompleted) entered.complete();
    if (hold) await release.future;
    return NarrationWorkerOutput(
      wavBytes: pcmTone(const Duration(milliseconds: 800), sampleRate: 16000),
      actualEngineId: input.voiceConfig.engineFamily,
      actualVoiceId: input.voiceConfig.voiceId,
      actualVoiceName: input.voiceConfig.voiceName,
      actualCulture: 'en-US',
      terminalEvidence: NarrationWorkerTerminalEvidence(
        runId: input.runId,
        workerBuildSha256: input.voiceConfig.helperBuildSha256,
        processExitCode: 0,
        processExited: true,
        stdoutEof: true,
        stderrEof: true,
        outputClosed: true,
        writersSettled: true,
      ),
    );
  }
}

final class Harness {
  Harness(
    this.learning,
    this.materials,
    this.root,
    this.id,
    this.controller,
    this.gate,
    this.worker,
    this.ioZone,
  );
  final FileLearningStore learning;
  final FileMaterialStore materials;
  final Directory root;
  final String id;
  final ClientNarrationController controller;
  final Gate gate;
  final Worker worker;
  final Zone ioZone;
  static Future<Harness> open({
    bool configured = false,
    bool media = false,
    Future<void> Function(String)? hook,
    Gate? gate,
    Worker? worker,
    NarrationPreviewOwner? previewOwner,
  }) async {
    final root = await Directory.systemTemp.createTemp('shiyu-n3-controller-');
    final materials = await FileMaterialStore.open(
      root: Directory('${root.path}/materials'),
      trustedOwnerId: 'n3-synthetic-owner',
    );
    final d = await materials.createDraft(
      title: 'New synthetic original',
      text: '我们只处理新增分区。',
    );
    final source = await materials.confirmVersion(
      materialId: d.materialId,
      expectedRevision: d.revision,
    );
    final g = gate ?? Gate(), w = worker ?? Worker();
    final learning = await FileLearningStore.open(
      root: Directory('${root.path}/learning'),
      materials: materials,
      narrationResourceGate: g,
      narrationWorker: configured ? w : null,
    );
    const sender = CandidateSender(
      integrationId: 'n3-test',
      transport: CandidateTransport.controlledTest,
    );
    final input = LearningCandidateInput(
      materialId: source.materialId,
      materialVersionId: source.versionId,
      sourceTextSha256: sha256.convert(utf8.encode(source.text)).toString(),
      deliveryId: 'fresh-text',
      sentences: const [sentence],
      declaration: const SourceDeclaration(
        preparation: 'Synthetic test, no provider call.',
      ),
    );
    final receipt = media
        ? await learning.receiveMediaCandidate(
            sender: sender,
            input: LearningMediaCandidateInput(
              text: input,
              media: LearningCandidateMediaInput(
                artifact: await materials.importArtifact(
                  pcmTone(const Duration(milliseconds: 800), sampleRate: 16000),
                ),
                englishSha256: NarrationCodec.sha256Of(
                  NarrationEnglishText([english]),
                ),
                declaration: const SourceDeclaration(
                  preparation: 'Synthetic tone, not speech',
                ),
                timingDeclaration: 'exact tone fixture',
                timings: [
                  const SentenceTiming(
                    sentenceIndex: 0,
                    startMs: 0,
                    endMs: 800,
                  ),
                ],
              ),
            ),
          )
        : await learning.receiveCandidate(sender: sender, input: input);
    final controller = ClientNarrationController(
      learning: learning,
      configuration: configured
          ? NarrationOwnerConfiguration(
              voiceConfig: voice(),
              processingChoice: choice(),
            )
          : null,
      pollInterval: const Duration(milliseconds: 20),
      beforeMutation: hook,
      previewOwner: previewOwner,
    );
    return Harness(
      learning,
      materials,
      root,
      receipt.candidateId,
      controller,
      g,
      w,
      Zone.current,
    );
  }

  Future<Map<String, dynamic>> persisted() async =>
      (jsonDecode(
            await File(
              '${root.path}/learning/${sha256.convert(utf8.encode('learning-owner:${materials.trustedOwnerId}'))}/learning.json',
            ).readAsString(),
          ) as Map<String, dynamic>)['payload']
          as Map<String, dynamic>;
  Future<void> close() async {
    if (!gate.release.isCompleted) gate.release.complete();
    if (!worker.release.isCompleted) worker.release.complete();
    controller.retire();
    await controller.drain();
    await learning.close();
    await materials.close();
  }
}

Future<void> until(bool Function() predicate) async {
  final deadline = DateTime.now().add(const Duration(seconds: 4));
  while (!predicate()) {
    if (DateTime.now().isAfter(deadline))
      throw StateError('bounded controller observation expired');
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}

void main() {
  test(
    'Unavailable has no fake task; explicit ordinary text creates one partial',
    () async {
      final h = await Harness.open();
      final session = await h.controller.openCandidate(h.id);
      try {
        final before = jsonEncode(await h.persisted());
        await session.prepareSavedNarration();
        expect(
          session.view.value.availability,
          NarrationServiceAvailability.unavailable,
        );
        expect(session.view.value.errorMessage, isNotNull);
        expect(jsonEncode(await h.persisted()), before);
        expect(h.worker.calls, 0);
        await session.confirmTextOnly();
        expect(
          session.view.value.readonlyState.candidate.state,
          LearningCandidateState.confirmed,
        );
        expect(
          (await h.learning.listVersions()).single.state,
          LearningState.partial,
        );
        await session.confirmTextOnly();
        expect((await h.learning.listVersions()).length, 1);
      } finally {
        session.disposeView();
        await h.close();
      }
    },
  );
  test('save CAS failure preserves draft authority and does not prepare or confirm', () async {
    var hooks = 0;
    final h = await Harness.open(
      configured: true,
      hook: (_) async {
        hooks++;
      },
    );
    final s = await h.controller.openCandidate(h.id);
    try {
      final before = jsonEncode(await h.persisted());
      await s.save(expectedRevision: 2, sentences: const [sentence]);
      expect(s.view.value.errorMessage, contains('已更新'));
      expect(jsonEncode(await h.persisted()), before);
      expect(hooks, 1);
      expect(h.worker.calls, 0);
      expect(await h.learning.listVersions(), isEmpty);
    } finally {
      s.disposeView();
      await h.close();
    }
  });
  test('prepare doubles merge; owner continues queued to one run after view detaches', () async {
    final gate = Gate()..hold = true;
    final h = await Harness.open(configured: true, gate: gate);
    final s = await h.controller.openCandidate(h.id);
    try {
      final first = s.prepareSavedNarration(),
          second = s.prepareSavedNarration();
      expect(identical(first, second), isTrue);
      await gate.entered.future;
      s.disposeView();
      gate.release.complete();
      await first;
      await h.controller.drain();
      await h.learning.drainNarrationOperations();
      final reopened = await h.controller.openCandidate(h.id);
      expect(
        reopened.view.value.readonlyState.operation!.state,
        NarrationOperationState.attached,
      );
      expect(h.worker.calls, 1);
      expect(await h.learning.listVersions(), isEmpty);
      reopened.disposeView();
    } finally {
      s.disposeView();
      await h.close();
    }
  });
  test('attached does not auto confirm; ready doubles create one real ACK and reopen same version', () async {
    final h = await Harness.open(configured: true);
    final s = await h.controller.openCandidate(h.id);
    try {
      await s.prepareSavedNarration();
      await until(
        () =>
            s.view.value.readonlyState.operation?.state ==
            NarrationOperationState.attached,
      );
      expect(await h.learning.listVersions(), isEmpty);
      final op = s.view.value.readonlyState.operation;
      await s.prepareSavedNarration();
      expect(
        s.view.value.readonlyState.operation!.operationId,
        op!.operationId,
      );
      expect(h.worker.calls, 1);
      final first = s.confirmReady(), second = s.confirmReady();
      expect(identical(first, second), isTrue);
      await first;
      final id = s.view.value.readonlyState.confirmedVersionId;
      expect(id, isNotNull);
      expect(
        (await h.learning.listVersions()).single.state,
        LearningState.ready,
      );
      s.disposeView();
      final restored = await h.controller.openCandidate(h.id);
      await restored.confirmReady();
      expect(restored.view.value.readonlyState.confirmedVersionId, id);
      expect((await h.learning.listVersions()).length, 1);
      restored.disposeView();
    } finally {
      s.disposeView();
      await h.close();
    }
  });
  test(
    'cancel while running keeps worker admission; late result is not confirmed',
    () async {
      final worker = Worker()..hold = true;
      final h = await Harness.open(configured: true, worker: worker);
      final s = await h.controller.openCandidate(h.id);
      try {
        await s.prepareSavedNarration();
        await worker.entered.future;
        await s.refresh();
        await s.cancelCurrent();
        expect(s.view.value.readonlyState.hasRunAdmission, isTrue);
        expect(
          s.view.value.readonlyState.operation!.state,
          NarrationOperationState.cancelRequested,
        );
        worker.release.complete();
        await h.learning.drainNarrationOperations();
        await s.refresh();
        expect(
          s.view.value.readonlyState.operation!.currentlyApplicable,
          isFalse,
        );
        expect(await h.learning.listVersions(), isEmpty);
        await s.confirmReady();
        expect(s.view.value.errorMessage, isNotNull);
        expect(await h.learning.listVersions(), isEmpty);
      } finally {
        s.disposeView();
        await h.close();
      }
    },
  );
  test(
    'existing local choice routes explicit textOnly to its durable ACK',
    () async {
      final worker = Worker()..hold = true;
      final h = await Harness.open(configured: true, worker: worker);
      final s = await h.controller.openCandidate(h.id);
      try {
        await s.prepareSavedNarration();
        await worker.entered.future;
        await s.refresh();
        await s.confirmTextOnly();
        expect(
          s.view.value.readonlyState.confirmationKind,
          NarrationConfirmationKind.textOnly,
        );
        expect(s.view.value.readonlyState.confirmationReceipt, isNotNull);
        expect(
          (await h.learning.listVersions()).single.state,
          LearningState.partial,
        );
        worker.release.complete();
        await h.learning.drainNarrationOperations();
        expect((await h.learning.listVersions()).length, 1);
      } finally {
        s.disposeView();
        await h.close();
      }
    },
  );
  test('legacy B2 cannot silently become textOnly; explicit original media confirm stays truthful', () async {
    final h = await Harness.open(media: true);
    final s = await h.controller.openCandidate(h.id);
    try {
      await s.confirmTextOnly();
      expect(s.view.value.errorMessage, isNotNull);
      expect(await h.learning.listVersions(), isEmpty);
      await s.confirmExistingMedia();
      expect(
        s.view.value.readonlyState.confirmationKind,
        NarrationConfirmationKind.legacy,
      );
      expect(
        (await h.learning.listVersions()).single.media!.provenance.origin,
        ContentOrigin.external,
      );
    } finally {
      s.disposeView();
      await h.close();
    }
  });
  test(
    'retire during accepted prepare stops later run and late UI publication',
    () async {
      final gate = Gate()..hold = true;
      final h = await Harness.open(configured: true, gate: gate);
      final s = await h.controller.openCandidate(h.id);
      try {
        var changes = 0;
        s.view.addListener(() => changes++);
        final preparing = s.prepareSavedNarration();
        await gate.entered.future;
        h.controller.retire();
        final frozen = changes;
        gate.release.complete();
        await preparing;
        await h.controller.drain();
        expect(changes, frozen);
        expect(h.worker.calls, 0);
        expect(await h.learning.listVersions(), isEmpty);
        await s.confirmTextOnly();
        expect(await h.learning.listVersions(), isEmpty);
      } finally {
        s.disposeView();
        await h.close();
      }
    },
  );
  test(
    'beforeMutation stop barrier is included in drain and covers reject',
    () async {
      final entered = Completer<void>(), release = Completer<void>();
      var hooks = 0;
      final h = await Harness.open(
        hook: (_) async {
          hooks++;
          entered.complete();
          await release.future;
        },
      );
      final s = await h.controller.openCandidate(h.id);
      try {
        final rejecting = s.reject();
        await entered.future;
        h.controller.retire();
        var drained = false;
        final d = h.controller.drain().then((_) => drained = true);
        await Future<void>.delayed(const Duration(milliseconds: 30));
        expect(drained, isFalse);
        release.complete();
        await rejecting;
        await d;
        expect(hooks, 1);
        expect(
          (await h.learning.readCandidate(h.id)).state,
          LearningCandidateState.pendingReview,
        );
      } finally {
        if (!release.isCompleted) release.complete();
        s.disposeView();
        await h.close();
      }
    },
  );
  test(
    'configured material gate rejection is distinct from unconfigured service',
    () async {
      final h = await Harness.open(
        configured: true,
        gate: Gate()..refuse = true,
      );
      final s = await h.controller.openCandidate(h.id);
      try {
        final before = jsonEncode(await h.persisted());
        await s.prepareSavedNarration();
        expect(
          s.view.value.availability,
          NarrationServiceAvailability.configured,
        );
        expect(s.view.value.errorMessage, contains('当前材料'));
        expect(s.view.value.errorMessage, isNot(contains('未接入')));
        expect(jsonEncode(await h.persisted()), before);
        expect(h.worker.calls, 0);
      } finally {
        s.disposeView();
        await h.close();
      }
    },
  );
  test('confirmation click cannot silently adopt a changed revision while preview stop waits', () async {
    final entered = Completer<void>(), release = Completer<void>();
    final h = await Harness.open(
      hook: (_) async {
        entered.complete();
        await release.future;
      },
    );
    final s = await h.controller.openCandidate(h.id);
    try {
      final confirming = s.confirmTextOnly();
      await entered.future;
      await h.learning.reviseCandidate(
        candidateId: h.id,
        expectedRevision: 1,
        sentences: const [
          LearningSentenceInput(english: english, translation: '后台校对已更新。'),
        ],
      );
      release.complete();
      await confirming;
      expect(s.view.value.errorMessage, contains('已更新'));
      expect(await h.learning.listVersions(), isEmpty);
      expect(s.view.value.readonlyState.candidate.revision, 2);
    } finally {
      if (!release.isCompleted) release.complete();
      s.disposeView();
      await h.close();
    }
  });
  testWidgets(
    'ordinary panel consumes real controller and Store without fake resource or automatic confirmation',
    (tester) async {
      final h = (await tester.runAsync(() => Harness.open()))!;
      final observer = (await tester.runAsync(
        () => h.controller.openCandidate(h.id),
      ))!;
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      try {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: CandidateReviewSheet(
                candidates: h.learning,
                materials: RealZoneMaterials(h.materials, h.ioZone),
                candidateId: h.id,
                isCurrentScope: () => true,
                narrationReview: RealZoneNarrationPort(h.controller, h.ioZone),
              ),
            ),
          ),
        );
        for (
          var i = 0;
          i < 12 &&
              find
                  .byKey(const Key('candidate-confirm-text-only'))
                  .evaluate()
                  .isEmpty;
          i++
        ) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 30)),
          );
          await tester.pump();
        }
        final prepare = find.byKey(const Key('candidate-prepare-narration'));
        expect(tester.widget<OutlinedButton>(prepare).onPressed, isNull);
        expect((await tester.runAsync(h.learning.listVersions))!, isEmpty);
        final textOnly = find.byKey(const Key('candidate-confirm-text-only'));
        await tester.ensureVisible(textOnly);
        await tester.runAsync(() async {
          tester.widget<OutlinedButton>(textOnly).onPressed!();
          await until(
            () =>
                observer.view.value.readonlyState.candidate.state ==
                LearningCandidateState.confirmed,
          );
        });
        await tester.pump();
        expect(
          (await tester.runAsync(h.learning.listVersions))!.single.state,
          LearningState.partial,
        );
        expect(find.text('这份候选已加入学习。'), findsOneWidget);
        expect(h.worker.calls, 0);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
        observer.disposeView();
        await tester.runAsync(h.close);
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      }
    },
  );
}
