import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:learning_core/learning_core.dart';
import 'package:shiyu_playback_probe/client_private_storage.dart';

/// A trusted, controlled policy seam. It never opens a speech engine or worker.
final class HeldSyntheticGate implements NarrationResourceGate {
  final entered = Completer<void>();
  final release = Completer<void>();
  var calls = 0;

  @override
  Future<void> requireAvailable({
    required NarrationSnapshot snapshot,
    required NarrationVoiceConfig voiceConfig,
    required NarrationProcessingChoice processingChoice,
  }) async {
    calls++;
    expect(
      snapshot.sentences.single.english,
      'We process only new partitions.',
    );
    expect(snapshot.sentences.single.translation, '我们只处理新增分区。');
    if (!entered.isCompleted) entered.complete();
    await release.future;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('owner retirement waits for admitted gate and prevents late preparation', () async {
    final base = await Directory.systemTemp.createTemp(
      'shiyu-narration-owner-',
    );
    final gate = HeldSyntheticGate();
    final storage = await ClientPrivateStorage.open(
      root: Directory('${base.path}/profile'),
      proxyCommand: ['missing-proxy-not-started.exe'],
      selection: (_) async => null,
      narrationResourceGate: gate,
    );
    Future<Object?>? observed;
    try {
      final draft = await storage.materials.createDraft(
        title: 'Original synthetic owner-lifecycle source',
        text: '我们只处理新增分区。',
      );
      final source = await storage.materials.confirmVersion(
        materialId: draft.materialId,
        expectedRevision: draft.revision,
      );
      final delivered = await storage.learning.receiveCandidate(
        sender: const CandidateSender(
          integrationId: 'synthetic-owner-lifecycle',
          transport: CandidateTransport.controlledTest,
        ),
        input: LearningCandidateInput(
          materialId: source.materialId,
          materialVersionId: source.versionId,
          sourceTextSha256: sha256.convert(utf8.encode(source.text)).toString(),
          deliveryId: 'synthetic-narration-owner-lifecycle',
          sentences: const [
            LearningSentenceInput(
              english: 'We process only new partitions.',
              translation: '我们只处理新增分区。',
            ),
          ],
          declaration: const SourceDeclaration(
            preparation: 'Synthetic lifecycle test; no model, audio or worker.',
          ),
        ),
      );
      final candidate = await storage.learning.readCandidate(
        delivered.candidateId,
      );
      final owner = storage.materials.trustedOwnerId;
      final partition = sha256.convert(utf8.encode('learning-owner:$owner'));
      final manifest = File(
        '${storage.rootLock.rootDirectory.path}/learning/$partition/learning.json',
      );
      final before = await manifest.readAsBytes();
      NarrationPrepareRequest request(String id) => NarrationPrepareRequest(
        candidateId: candidate.candidateId,
        expectedRevision: candidate.revision,
        requestId: id,
        voiceConfig: NarrationVoiceConfig(
          engineFamily: 'synthetic-no-engine',
          runtimeIdentity: 'synthetic-policy-only',
          runtimeEvidenceSha256: 'a' * 64,
          voiceId: 'synthetic-no-voice',
          voiceName: 'Synthetic; not executed',
          helperBuildSha256: 'b' * 64,
        ),
        processingChoice: NarrationProcessingChoice(
          usePurpose: NarrationUsePurpose.originalSyntheticPrivateTest,
          rightsEvidence: 'Owned synthetic lifecycle fixture only.',
          disclosureId: 'owner-lifecycle-v1',
          networkPolicy: NarrationNetworkPolicy.unknownEnginePublicSampleOnly,
        ),
      );
      observed = storage.learning
          .prepare(request('admitted-before-retire'))
          .then<Object?>(
            (value) => value,
            onError: (Object error, StackTrace _) => error,
          );
      await gate.entered.future;
      storage.retire();
      var drained = false;
      final draining = storage.drainWriters().then((_) {
        drained = true;
      });
      await Future<void>.delayed(Duration.zero);
      expect(drained, isFalse);
      expect(storage.rootLock.isHeld, isTrue);
      await expectLater(
        storage.closeLearning(),
        throwsA(isA<ClientStorageException>()),
      );
      await expectLater(
        storage.learning.prepare(request('after-retire')),
        throwsA(
          isA<LearningStoreException>().having(
            (e) => e.code,
            'code',
            LearningErrorCode.closed,
          ),
        ),
      );
      expect(gate.calls, 1);
      gate.release.complete();
      expect(
        await observed,
        isA<LearningStoreException>().having(
          (e) => e.code,
          'code',
          LearningErrorCode.closed,
        ),
      );
      await draining;
      expect(storage.writersDrained, isTrue);
      expect(await manifest.readAsBytes(), orderedEquals(before));
      expect(await storage.learning.listVersions(), isEmpty);
      await storage.closeStoresAndAuthority();
      expect(storage.authorityReleased, isTrue);
      expect(storage.rootLock.isHeld, isFalse);
    } finally {
      if (!gate.release.isCompleted) gate.release.complete();
      if (observed != null) await observed;
      await storage.drainWriters();
      await storage.closeStoresAndAuthority();
      // Retain only this new synthetic fixture. Never remove a prior actual root.
    }
  });
}
