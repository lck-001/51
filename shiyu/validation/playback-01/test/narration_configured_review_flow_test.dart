import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:client_runtime/client_runtime.dart';
import 'package:client_shell/client_shell.dart';
import 'package:client_shell/src/candidate_review_sheet.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:learning_core/learning_core.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shiyu_playback_probe/client_private_storage.dart';

import '../../../packages/client_runtime/test/support/narration_real_io.dart';
import 'narration_worker_owner_lifecycle_test.dart' show HeldSyntheticWorker;

final class ConfiguredSyntheticGate implements NarrationResourceGate {
  String? sourceId, candidateId;
  @override
  Future<void> requireAvailable({
    required NarrationSnapshot snapshot,
    required NarrationVoiceConfig voiceConfig,
    required NarrationProcessingChoice processingChoice,
  }) async {
    if (snapshot.sourceVersionId != sourceId ||
        snapshot.candidateId != candidateId ||
        snapshot.sentences.single.english !=
            'We process only new partitions.') {
      throw const NarrationException(NarrationErrorCode.resourceUnavailable);
    }
  }
}

Future<void> until(WidgetTester tester, bool Function() condition) async {
  final clock = Stopwatch()..start();
  while (!condition()) {
    if (clock.elapsed > const Duration(seconds: 10)) {
      throw StateError('expected_real_store_or_ui_signal_not_observed');
    }
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump(const Duration(milliseconds: 20));
  }
}

final class PanelFixture {
  final worker = HeldSyntheticWorker(), gate = ConfiguredSyntheticGate();
  late ClientPrivateStorage storage;
  late ClientNarrationController owner;
  late NarrationReviewSession observed;
  late Zone realZone;
  late Directory base;
  late String candidateId;

  Future<void> open(WidgetTester tester, {bool configured = true}) async {
    tester.view.physicalSize = const Size(800, 1200);
    tester.view.devicePixelRatio = 1;
    await tester.runAsync(() async {
      realZone = Zone.current;
      base = await Directory.systemTemp.createTemp('shiyu-n3-real-panel-');
      storage = await ClientPrivateStorage.open(
        root: Directory('${base.path}/profile'),
        proxyCommand: ['missing-proxy-not-started.exe'],
        selection: (_) async => null,
        narrationResourceGate: configured
            ? gate
            : const UnavailableNarrationResourceGate(),
        narrationWorker: configured ? worker : null,
      );
      final draft = await storage.materials.createDraft(
        title: 'Original synthetic configured panel',
        text: '我们只处理新增分区。',
      );
      final source = await storage.materials.confirmVersion(
        materialId: draft.materialId,
        expectedRevision: draft.revision,
      );
      final received = await storage.learning.receiveCandidate(
        sender: const CandidateSender(
          integrationId: 'n3-configured-ui-only',
          transport: CandidateTransport.controlledTest,
        ),
        input: LearningCandidateInput(
          materialId: source.materialId,
          materialVersionId: source.versionId,
          sourceTextSha256: sha256.convert(utf8.encode(source.text)).toString(),
          deliveryId: 'n3-configured-one',
          sentences: const [
            LearningSentenceInput(
              english: 'We process only new partitions.',
              translation: '我们只处理新增分区。',
            ),
          ],
          declaration: const SourceDeclaration(
            preparation:
                'Real file UI mechanism with synthetic tone; no actual speech.',
          ),
        ),
      );
      candidateId = received.candidateId;
      gate.sourceId = source.versionId;
      gate.candidateId = candidateId;
      owner = ClientNarrationController(
        learning: storage.learning,
        pollInterval: const Duration(milliseconds: 20),
        configuration: configured
            ? NarrationOwnerConfiguration(
                voiceConfig: NarrationVoiceConfig(
                  engineFamily: 'synthetic-no-engine',
                  runtimeIdentity: 'synthetic-panel-only',
                  runtimeEvidenceSha256: 'a' * 64,
                  voiceId: 'synthetic-no-voice',
                  voiceName: 'Synthetic test only',
                  helperBuildSha256: 'b' * 64,
                ),
                processingChoice: NarrationProcessingChoice(
                  usePurpose: NarrationUsePurpose.originalSyntheticPrivateTest,
                  networkPolicy:
                      NarrationNetworkPolicy.unknownEnginePublicSampleOnly,
                  rightsEvidence: 'Original synthetic panel mechanism.',
                  disclosureId: 'n3-configured-panel',
                ),
              )
            : null,
      );
      observed = await owner.openCandidate(candidateId);
    });
    await mount(tester);
  }

  Future<void> mount(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: CandidateReviewSheet(
            candidates: storage.learning,
            materials: RealZoneMaterials(storage.materials, realZone),
            candidateId: candidateId,
            isCurrentScope: () => true,
            narrationReview: RealZoneNarrationPort(owner, realZone),
          ),
        ),
      ),
    );
    await until(
      tester,
      () => find
          .byKey(const Key('candidate-media-summary'))
          .evaluate()
          .isNotEmpty,
    );
  }

  Future<void> tap(WidgetTester tester, String key) async {
    final target = find.byKey(Key(key));
    await tester.ensureVisible(target);
    await tester.pumpAndSettle();
    await tester.tap(target);
    await tester.pump();
  }

  Future<void> prepare(WidgetTester tester) async {
    expect(
      tester
          .widget<OutlinedButton>(
            find.byKey(const Key('candidate-prepare-narration')),
          )
          .onPressed,
      isNotNull,
    );
    await tap(tester, 'candidate-prepare-narration');
    await until(
      tester,
      () => worker.entered.isCompleted && !observed.view.value.commandBusy,
    );
  }

  Future<CandidateNarrationProjection> read(WidgetTester tester) async =>
      (await tester.runAsync(
        () => storage.learning.readCandidateNarration(candidateId),
      ))!;

  Future<List<LearningVersion>> versions(WidgetTester tester) async =>
      (await tester.runAsync(storage.learning.listVersions))!;

  Future<void> reopen(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    await mount(tester);
  }

  Future<void> close(WidgetTester tester) async {
    if (!worker.release.isCompleted) worker.release.complete();
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.runAsync(() async {
      observed.disposeView();
      owner.retire();
      await owner.drain();
      await storage.drainWriters();
      await storage.closeStoresAndAuthority();
      final actual = await base.resolveSymbolicLinks(),
          temp = await Directory.systemTemp.resolveSymbolicLinks();
      if (!actual.startsWith(
        '$temp${Platform.pathSeparator}shiyu-n3-real-panel-',
      )) {
        throw StateError('refusing cleanup outside owned synthetic temp');
      }
      await base.delete(recursive: true);
    });
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  }
}

void sameReceipt(NarrationReceipt? actual, NarrationReceipt? expected) {
  expect(actual?.requestId, expected?.requestId);
  expect(actual?.payloadDigest, expected?.payloadDigest);
  expect(actual?.resultDigest, expected?.resultDigest);
  expect(actual?.accepted, expected?.accepted);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  testWidgets(
    'real factory controller and panel keep generated audio pending until one explicit ready confirmation',
    (tester) async {
      final f = PanelFixture();
      await f.open(tester);
      try {
        await f.prepare(tester);
        expect(
          tester
              .widget<TextField>(find.byKey(const Key('candidate-english-0')))
              .enabled,
          isNot(false),
        );
        expect(
          find.byKey(const Key('candidate-cancel-narration')),
          findsOneWidget,
        );
        expect(await f.versions(tester), isEmpty);
        f.worker.release.complete();
        await until(
          tester,
          () =>
              f.observed.view.value.readonlyState.operation?.state ==
              NarrationOperationState.attached,
        );
        expect(await f.versions(tester), isEmpty);
        final confirm = find.byKey(const Key('candidate-confirm-ready'));
        expect(confirm, findsOneWidget);
        final oldRequest = tester.widget<FilledButton>(confirm).onPressed!;
        await f.tap(tester, 'candidate-confirm-ready');
        await until(
          tester,
          () =>
              f.observed.view.value.readonlyState.confirmedVersionId != null &&
              !f.observed.view.value.commandBusy,
        );
        expect(find.text('已加入学习。'), findsOneWidget);
        final projection = await f.read(tester),
            versions = await f.versions(tester);
        expect(versions, hasLength(1));
        expect(versions.single.state, LearningState.ready);
        expect(
          versions.single.media!.provenance.origin,
          ContentOrigin.localOsTts,
        );
        expect(projection.confirmationKind, NarrationConfirmationKind.ready);
        expect(projection.confirmationReceipt, isNotNull);
        expect(f.worker.calls, 1);
        expect(f.storage.rootLock.isHeld, isTrue);
        // Retained old UI request, not two visible confirmation buttons.
        await tester.runAsync(() async {
          oldRequest();
          oldRequest();
        });
        await tester.pump();
        await f.reopen(tester);
        final reopened = await f.read(tester);
        expect(
          (await f.versions(tester)).single.binding.learningVersionId,
          versions.single.binding.learningVersionId,
        );
        sameReceipt(
          reopened.confirmationReceipt,
          projection.confirmationReceipt,
        );
        expect(reopened.confirmedVersionId, projection.confirmedVersionId);
        expect(f.worker.calls, 1);
        expect(tester.takeException(), isNull);
      } finally {
        await f.close(tester);
      }
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  testWidgets(
    'real panel cancel and saved newer input survive the late held result without a formal version',
    (tester) async {
      final f = PanelFixture();
      await f.open(tester);
      try {
        await f.prepare(tester);
        final running = await f.read(tester);
        await f.tap(tester, 'candidate-cancel-narration');
        await until(
          tester,
          () =>
              f.observed.view.value.readonlyState.operation?.state ==
                  NarrationOperationState.cancelRequested &&
              !f.observed.view.value.commandBusy,
        );
        final cancelled = await f.read(tester);
        expect(cancelled.hasRunAdmission, isTrue);
        expect(
          cancelled.operation!.operationId,
          running.operation!.operationId,
        );
        expect(await f.versions(tester), isEmpty);
        const newerEnglish = 'We verify the next saved input.';
        final field = find.byKey(const Key('candidate-english-0'));
        expect(tester.widget<TextField>(field).enabled, isNot(false));
        await tester.ensureVisible(field);
        await tester.enterText(field, newerEnglish);
        await tester.pump();
        final save = find.byKey(const Key('candidate-save'));
        expect(tester.widget<OutlinedButton>(save).onPressed, isNotNull);
        await f.tap(tester, 'candidate-save');
        await until(
          tester,
          () =>
              f
                      .observed
                      .view
                      .value
                      .readonlyState
                      .candidate
                      .sentences
                      .single
                      .english ==
                  newerEnglish &&
              !f.observed.view.value.commandBusy,
        );
        final saved = await f.read(tester);
        expect(
          saved.candidate.revision,
          greaterThan(running.candidate.revision),
        );
        f.worker.release.complete();
        await tester.runAsync(f.storage.learning.drainNarrationOperations);
        await f.tap(tester, 'candidate-refresh-narration');
        await until(
          tester,
          () =>
              !f.observed.view.value.commandBusy &&
              f.observed.view.value.readonlyState.operation?.workerTerminal ==
                  true,
        );
        final late = await f.read(tester);
        expect(
          late.hasRunAdmission,
          isTrue,
        ); // Historical admission stays truthful.
        expect(late.operation?.workerTerminal, isTrue);
        expect(late.candidate.revision, saved.candidate.revision);
        expect(late.candidate.sentences.single.english, newerEnglish);
        expect(late.candidate.state, LearningCandidateState.pendingReview);
        expect(late.operation?.currentlyApplicable, isNot(true));
        expect(late.completedResultReady, isFalse);
        expect(late.confirmedVersionId, isNull);
        expect(await f.versions(tester), isEmpty);
        expect(f.worker.calls, 1);
        expect(f.worker.stopReceived, isTrue);
        expect(tester.takeException(), isNull);
        // This is a newer saved UI intent, not a newly admitted second run.
      } finally {
        await f.close(tester);
      }
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  testWidgets(
    'real explicit text clicks preserve ordinary and durable-choice partial contracts under old requests',
    (tester) async {
      // Separate synthetic stores: these are two contract branches, not one run.
      for (final durableChoice in [false, true]) {
        final f = PanelFixture();
        await f.open(tester, configured: durableChoice);
        try {
          if (durableChoice) {
            await f.prepare(tester);
            expect((await f.read(tester)).hasDurableLocalChoice, isTrue);
          } else {
            expect(
              f.observed.view.value.availability,
              NarrationServiceAvailability.unavailable,
            );
            expect(
              tester
                  .widget<OutlinedButton>(
                    find.byKey(const Key('candidate-prepare-narration')),
                  )
                  .onPressed,
              isNull,
            );
            expect(f.worker.calls, 0);
          }
          final target = find.byKey(const Key('candidate-confirm-text-only'));
          final oldRequest = tester.widget<OutlinedButton>(target).onPressed!;
          await f.tap(tester, 'candidate-confirm-text-only');
          await until(
            tester,
            () =>
                f.observed.view.value.readonlyState.candidate.state ==
                    LearningCandidateState.confirmed &&
                !f.observed.view.value.commandBusy,
          );
          final confirmed = await f.read(tester),
              versions = await f.versions(tester);
          expect(versions, hasLength(1));
          expect(versions.single.state, LearningState.partial);
          expect(versions.single.media, isNull);
          expect(
            confirmed.confirmedVersionId,
            versions.single.binding.learningVersionId,
          );
          expect(
            confirmed.confirmationKind,
            durableChoice
                ? NarrationConfirmationKind.textOnly
                : NarrationConfirmationKind.legacy,
          );
          if (durableChoice) expect(confirmed.confirmationReceipt, isNotNull);
          // Retained/duplicate old request simulation, not an extra visible button.
          await tester.runAsync(() async {
            oldRequest();
            oldRequest();
          });
          await tester.pump();
          if (durableChoice) {
            f.worker.release.complete();
            await tester.runAsync(f.storage.learning.drainNarrationOperations);
          }
          await f.reopen(tester);
          final reopened = await f.read(tester),
              after = await f.versions(tester);
          expect(after, hasLength(1));
          expect(
            after.single.binding.learningVersionId,
            versions.single.binding.learningVersionId,
          );
          expect(after.single.state, LearningState.partial);
          expect(after.single.media, isNull);
          expect(reopened.confirmationKind, confirmed.confirmationKind);
          sameReceipt(
            reopened.confirmationReceipt,
            confirmed.confirmationReceipt,
          );
          expect(f.worker.calls, durableChoice ? 1 : 0);
          expect(tester.takeException(), isNull);
        } finally {
          await f.close(tester);
        }
      }
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );
}
