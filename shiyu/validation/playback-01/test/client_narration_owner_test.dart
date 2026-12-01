import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:client_runtime/client_runtime.dart';
import 'package:client_shell/client_shell.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:learning_core/learning_core.dart';
import 'package:shiyu_playback_probe/client_private_storage.dart';
import 'package:shiyu_playback_probe/client_retirement.dart';

Future<ClientPrivateStorage> openStorage() async {
  final base = await Directory.systemTemp.createTemp('shiyu-n3-owner-');
  return ClientPrivateStorage.open(
    root: Directory('${base.path}/profile'),
    proxyCommand: ['missing-proxy-not-started.exe'],
    selection: (_) async => null,
  );
}

Future<String> candidate(ClientPrivateStorage storage) async {
  final draft = await storage.materials.createDraft(
    title: 'Synthetic review owner',
    text: '这是原创合成状态测试。',
  );
  final source = await storage.materials.confirmVersion(
    materialId: draft.materialId,
    expectedRevision: draft.revision,
  );
  final receipt = await storage.learning.receiveCandidate(
    sender: const CandidateSender(
      integrationId: 'n3-synthetic-owner',
      transport: CandidateTransport.controlledTest,
    ),
    input: LearningCandidateInput(
      materialId: source.materialId,
      materialVersionId: source.versionId,
      sourceTextSha256: sha256.convert(utf8.encode(source.text)).toString(),
      deliveryId: 'n3-review-once',
      sentences: const [
        LearningSentenceInput(
          english: 'This is an original synthetic state test.',
          translation: '这是原创合成状态测试。',
        ),
      ],
      declaration: const SourceDeclaration(
        preparation:
            'Original synthetic owner/controller test; no speech or model.',
      ),
    ),
  );
  return receipt.candidateId;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('ordinary default owner exposes unavailable and explicit text confirmation uses one real version', () async {
    final storage = await openStorage();
    final owner = ClientNarrationController(learning: storage.learning);
    NarrationReviewSession? session;
    try {
      final id = await candidate(storage);
      session = await owner.openCandidate(id);
      expect(
        session.view.value.availability,
        NarrationServiceAvailability.unavailable,
      );
      expect(session.view.value.readonlyState.operation, isNull);
      expect(await storage.learning.listVersions(), isEmpty);
      await Future.wait([session.confirmTextOnly(), session.confirmTextOnly()]);
      final projected = session.view.value.readonlyState;
      final versions = await storage.learning.listVersions();
      expect(versions, hasLength(1));
      expect(versions.single.state, LearningState.partial);
      expect(versions.single.media, isNull);
      expect(
        projected.confirmedVersionId,
        versions.single.binding.learningVersionId,
      );
      expect(projected.confirmationKind, NarrationConfirmationKind.legacy);
      await session.refresh();
      expect(await storage.learning.listVersions(), hasLength(1));
      session.disposeView();
      session = null;
      expect(storage.rootLock.isHeld, isTrue);
    } finally {
      session?.disposeView();
      owner.retire();
      await owner.drain();
      await storage.drainWriters();
      await storage.closeStoresAndAuthority();
    }
  });

  test('AppOwner all-settled retirement holds root through controller barrier and blocks late mutation', () async {
    final storage = await openStorage();
    final entered = Completer<void>(), release = Completer<void>();
    final owner = ClientNarrationController(
      learning: storage.learning,
      beforeMutation: (_) async {
        entered.complete();
        await release.future;
      },
    );
    NarrationReviewSession? session;
    Future<void>? mutation, closing;
    try {
      final id = await candidate(storage);
      session = await owner.openCandidate(id);
      final partition = sha256.convert(
        utf8.encode('learning-owner:${storage.materials.trustedOwnerId}'),
      );
      final manifest = File(
        '${storage.rootLock.rootDirectory.path}/learning/$partition/learning.json',
      );
      final before = await manifest.readAsBytes();
      mutation = session.save(
        expectedRevision: 1,
        sentences: const [
          LearningSentenceInput(
            english: 'A late edit must stay out.',
            translation: '退役后不能写入。',
          ),
        ],
      );
      await entered.future;
      final retirement = ClientRetirement(
        admissions: [owner.retire, storage.retire],
        drains: [owner.drain, storage.drainWriters],
      );
      retirement.retire();
      var closed = false;
      closing = retirement.completion.then((_) async {
        await storage.closeStoresAndAuthority();
        closed = true;
      });
      await Future<void>.delayed(const Duration(milliseconds: 40));
      expect(closed, isFalse);
      expect(storage.rootLock.isHeld, isTrue);
      release.complete();
      await mutation;
      await closing;
      expect(await manifest.readAsBytes(), orderedEquals(before));
      expect(storage.authorityReleased, isTrue);
      expect(storage.rootLock.isHeld, isFalse);
    } finally {
      if (!release.isCompleted) release.complete();
      if (mutation != null) await mutation;
      session?.disposeView();
      owner.retire();
      await owner.drain();
      await storage.drainWriters();
      if (closing != null) await closing;
      await storage.closeStoresAndAuthority();
    }
  });
}
