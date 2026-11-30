import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:learning_core/learning_core.dart';
import 'package:shiyu_playback_probe/client_private_storage.dart';

import '../../../packages/learning_core/test/wav_fixture.dart';
import 'narration_owner_lifecycle_test.dart' show HeldSyntheticGate;

final class HeldSyntheticWorker implements NarrationWorker {
  final entered = Completer<void>(), release = Completer<void>();
  bool stopReceived = false;
  int calls = 0;
  @override
  Future<NarrationWorkerOutput> run(
    NarrationWorkerInput input, {
    required Future<void> stopRequested,
  }) async {
    calls++;
    stopRequested.then((_) => stopReceived = true).ignore();
    entered.complete();
    await release.future;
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

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'real AppOwner holds root lock until worker and all admitted writers end',
    () async {
      final base = await Directory.systemTemp.createTemp(
        'shiyu-n2-worker-owner-',
      );
      final gate = HeldSyntheticGate()..release.complete();
      final worker = HeldSyntheticWorker();
      final storage = await ClientPrivateStorage.open(
        root: Directory('${base.path}/profile'),
        proxyCommand: ['missing-proxy-not-started.exe'],
        selection: (_) async => null,
        narrationResourceGate: gate,
        narrationWorker: worker,
      );
      Future<void>? draining;
      try {
        final draft = await storage.materials.createDraft(
          title: 'Synthetic worker ownership only',
          text: '我们只处理新增分区。',
        );
        final source = await storage.materials.confirmVersion(
          materialId: draft.materialId,
          expectedRevision: draft.revision,
        );
        final received = await storage.learning.receiveCandidate(
          sender: const CandidateSender(
            integrationId: 'synthetic-worker-owner',
            transport: CandidateTransport.controlledTest,
          ),
          input: LearningCandidateInput(
            materialId: source.materialId,
            materialVersionId: source.versionId,
            sourceTextSha256: sha256
                .convert(utf8.encode(source.text))
                .toString(),
            deliveryId: 'one-owned-worker',
            sentences: const [
              LearningSentenceInput(
                english: 'We process only new partitions.',
                translation: '我们只处理新增分区。',
              ),
            ],
            declaration: const SourceDeclaration(
              preparation: 'Synthetic tone and held Future; no speech engine.',
            ),
          ),
        );
        final intent = await storage.learning.prepare(
          NarrationPrepareRequest(
            candidateId: received.candidateId,
            expectedRevision: 1,
            requestId: 'owned-worker-prepare',
            voiceConfig: NarrationVoiceConfig(
              engineFamily: 'synthetic-no-engine',
              runtimeIdentity: 'synthetic-worker',
              runtimeEvidenceSha256: 'a' * 64,
              voiceId: 'synthetic-no-voice',
              voiceName: 'Synthetic test only',
              helperBuildSha256: 'b' * 64,
            ),
            processingChoice: NarrationProcessingChoice(
              usePurpose: NarrationUsePurpose.originalSyntheticPrivateTest,
              networkPolicy:
                  NarrationNetworkPolicy.unknownEnginePublicSampleOnly,
              rightsEvidence: 'Owned original synthetic test.',
              disclosureId: 'n2-owner-test',
            ),
          ),
        );
        await storage.learning.drainNarrationOperations();
        final queued = await storage.learning.read(intent.operationId);
        await storage.learning.runNarration(
          operationId: queued.operationId,
          expectedOperationRevision: queued.revision,
        );
        await worker.entered.future;
        storage.retire();
        var drained = false;
        draining = storage.drainWriters().then((_) => drained = true);
        await Future<void>.delayed(const Duration(milliseconds: 40));
        expect(worker.stopReceived, isTrue);
        expect(drained, isFalse);
        expect(storage.rootLock.isHeld, isTrue);
        await expectLater(
          storage.closeLearning(),
          throwsA(isA<ClientStorageException>()),
        );
        await expectLater(
          storage.releaseAuthority(),
          throwsA(isA<ClientStorageException>()),
        );
        worker.release.complete();
        await draining;
        final historical = await storage.learning.read(queued.operationId);
        expect(historical.currentlyApplicable, isFalse);
        expect(historical.workerTerminal, isTrue);
        expect(await storage.learning.listVersions(), isEmpty);
        expect(worker.calls, 1);
        await storage.closeStoresAndAuthority();
        expect(storage.rootLock.isHeld, isFalse);
        expect(storage.authorityReleased, isTrue);
      } finally {
        if (!worker.release.isCompleted) worker.release.complete();
        if (draining != null) await draining;
        await storage.drainWriters();
        await storage.closeStoresAndAuthority();
      }
    },
  );
}
