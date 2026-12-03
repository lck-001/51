// Run with a package config bound to pristine baseline learning_core source.
// Intentional exit 1 reproduces the missing terminal-disposition path.
import 'dart:async';
import 'dart:io';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:learning_core/learning_core.dart';
import 'package:material_core/material_core.dart';

final class Gate implements NarrationResourceGate {
  @override
  Future<void> requireAvailable({
    required NarrationSnapshot snapshot,
    required NarrationVoiceConfig voiceConfig,
    required NarrationProcessingChoice processingChoice,
  }) async {}
}

final class Worker implements NarrationWorker {
  @override
  Future<NarrationWorkerOutput> run(
    NarrationWorkerInput input, {
    required Future<void> stopRequested,
  }) async {
    throw StateError('narration_broker_rejected_before_start');
  }
}

Future<void> main() async {
  final root = await Directory.systemTemp.createTemp(
    'synthetic-notstarted-red-',
  );
  final materials = await FileMaterialStore.open(
    root: Directory('${root.path}/materials'),
    trustedOwnerId: 'synthetic-legacy-red-owner',
  );
  final d = await materials.createDraft(
    title: 'Synthetic only',
    text: 'Synthetic only',
  );
  final source = await materials.confirmVersion(
    materialId: d.materialId,
    expectedRevision: d.revision,
  );
  final store = await FileLearningStore.open(
    root: Directory('${root.path}/learning'),
    materials: materials,
    narrationResourceGate: Gate(),
    narrationWorker: Worker(),
  );
  try {
    final c = await store.receiveCandidate(
      sender: const CandidateSender(
        integrationId: 'synthetic',
        transport: CandidateTransport.controlledTest,
      ),
      input: LearningCandidateInput(
        materialId: source.materialId,
        materialVersionId: source.versionId,
        sourceTextSha256: sha256.convert(utf8.encode(source.text)).toString(),
        deliveryId: 'synthetic-legacy-red',
        sentences: const [
          LearningSentenceInput(
            english: 'We process only new partitions.',
            translation: 'Synthetic only',
          ),
        ],
        declaration: const SourceDeclaration(
          preparation: 'Synthetic structure only, no audio or Native',
        ),
      ),
    );
    final p = await store.prepare(
      NarrationPrepareRequest(
        candidateId: c.candidateId,
        expectedRevision: 1,
        requestId: 'synthetic-red-prepare',
        voiceConfig: NarrationVoiceConfig(
          engineFamily: 'System.Speech',
          runtimeIdentity: 'synthetic',
          runtimeEvidenceSha256: 'a' * 64,
          voiceId: 'synthetic',
          voiceName: 'synthetic',
          helperBuildSha256: 'b' * 64,
        ),
        processingChoice: NarrationProcessingChoice(
          usePurpose: NarrationUsePurpose.originalSyntheticPrivateTest,
          rightsEvidence: 'synthetic only',
          disclosureId: 'synthetic',
          networkPolicy: NarrationNetworkPolicy.unknownEnginePublicSampleOnly,
        ),
      ),
    );
    await store.drainNarrationOperations();
    final q = await store.read(p.operationId);
    await store.runNarration(
      operationId: q.operationId,
      expectedOperationRevision: q.revision,
    );
    Object? failure;
    try {
      await store.drainNarrationOperations();
    } catch (e) {
      failure = e;
    }
    final actual = await store.read(p.operationId);
    if (failure != null &&
        actual.state == NarrationOperationState.unknown &&
        actual.workerTerminal == null) {
      stdout.writeln(
        'RED pristine Core: exact not-started transport failure remains unknown with no terminal disposition',
      );
      exitCode = 1;
    } else {
      throw StateError('red scenario no longer reproduced');
    }
  } finally {
    try {
      await store.close();
    } catch (_) {}
    await materials.close();
  }
}
