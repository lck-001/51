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

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  testWidgets(
    'real factory controller and panel keep generated audio pending until one explicit ready confirmation',
    (tester) async {
      tester.view.physicalSize = const Size(800, 1200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      late ClientPrivateStorage storage;
      late ClientNarrationController owner;
      late NarrationReviewSession observed;
      late Zone realZone;
      late String candidateId;
      final worker = HeldSyntheticWorker(), gate = ConfiguredSyntheticGate();
      await tester.runAsync(() async {
        realZone = Zone.current;
        final base = await Directory.systemTemp.createTemp(
          'shiyu-n3-real-panel-',
        );
        storage = await ClientPrivateStorage.open(
          root: Directory('${base.path}/profile'),
          proxyCommand: ['missing-proxy-not-started.exe'],
          selection: (_) async => null,
          narrationResourceGate: gate,
          narrationWorker: worker,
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
            sourceTextSha256: sha256
                .convert(utf8.encode(source.text))
                .toString(),
            deliveryId: 'n3-configured-one',
            sentences: const [
              LearningSentenceInput(
                english: 'We process only new partitions.',
                translation: '我们只处理新增分区。',
              ),
            ],
            declaration: const SourceDeclaration(
              preparation: 'Real file UI mechanism with synthetic tone; no actual speech.',
            ),
          ),
        );
        candidateId = received.candidateId;
        gate.sourceId = source.versionId;
        gate.candidateId = candidateId;
        owner = ClientNarrationController(
          learning: storage.learning,
          pollInterval: const Duration(milliseconds: 20),
          configuration: NarrationOwnerConfiguration(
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
          ),
        );
        observed = await owner.openCandidate(candidateId);
      });
      try {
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
              .byKey(const Key('candidate-prepare-narration'))
              .evaluate()
              .isNotEmpty,
        );
        final prepare = find.byKey(const Key('candidate-prepare-narration'));
        expect(tester.widget<OutlinedButton>(prepare).onPressed, isNotNull);
        await tester.ensureVisible(prepare);
        await tester.tap(prepare);
        await tester.pump();
        await until(
          tester,
          () => worker.entered.isCompleted && !observed.view.value.commandBusy,
        );
        await tester.pump();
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
        await tester.runAsync(() async {
          expect(await storage.learning.listVersions(), isEmpty);
        });
        worker.release.complete();
        await until(
          tester,
          () =>
              observed.view.value.readonlyState.operation?.state ==
              NarrationOperationState.attached,
        );
        await tester.pump();
        await tester.runAsync(() async {
          expect(await storage.learning.listVersions(), isEmpty);
        });
        final confirm = find.byKey(const Key('candidate-confirm-ready'));
        expect(confirm, findsOneWidget);
        await tester.ensureVisible(confirm);
        await tester.tap(confirm);
        await tester.pump();
        await until(
          tester,
          () =>
              observed.view.value.readonlyState.confirmedVersionId != null &&
              !observed.view.value.commandBusy,
        );
        await tester.pump();
        expect(find.text('已加入学习。'), findsOneWidget);
        await tester.runAsync(() async {
          final versions = await storage.learning.listVersions();
          expect(versions, hasLength(1));
          expect(versions.single.state, LearningState.ready);
          expect(
            versions.single.media!.provenance.origin,
            ContentOrigin.localOsTts,
          );
          expect(worker.calls, 1);
          expect(storage.rootLock.isHeld, isTrue);
        });
      } finally {
        if (!worker.release.isCompleted) worker.release.complete();
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.runAsync(() async {
          observed.disposeView();
          owner.retire();
          await owner.drain();
          await storage.drainWriters();
          await storage.closeStoresAndAuthority();
        });
      }
    },
  );
}
