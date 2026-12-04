// Generic synthetic-tone regression. No actual profile/export, SDK, Native TTS,
// fixed run IDs, credentials or external paths are used by these tests.
import 'dart:io';
import 'dart:convert';

import 'package:crypto/crypto.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:learning_core/learning_core.dart';
import 'package:material_core/material_core.dart';

import 'client_narration_controller_test.dart' as fixture;

Future<fixture.Harness> completed() async {
  final h = await fixture.Harness.open(configured: true);
  final view = await h.controller.openCandidate(h.id);
  await view.prepareSavedNarration();
  await h.controller.drain();
  await h.learning.drainNarrationOperations();
  view.disposeView();
  expect(h.worker.calls, 1); // In-process synthetic tone worker, never Speech.
  return h;
}

void main() {
  test('owner close preserves completed audio for new-owner read and explicit confirmation', () async {
    final h = await completed();
    final owner = h.materials.trustedOwnerId;
    await h.close();
    final materials = await FileMaterialStore.open(
      root: Directory('${h.root.path}/materials'),
      trustedOwnerId: owner,
    );
    final learning = await FileLearningStore.open(
      root: Directory('${h.root.path}/learning'),
      materials: materials,
    );
    final p = await learning.readCandidateNarration(h.id);
    expect(p.operation!.state, NarrationOperationState.stale);
    expect(p.operation!.reasonCode, 'owner_retired');
    expect(p.operation!.currentlyApplicable, isFalse);
    expect(p.operation!.activeConsent, isFalse);
    expect(p.completedResultReady, isTrue);
    final permit = await learning.prepareNarrationPreview(
      candidateId: h.id,
      expectedRevision: p.candidate.revision,
      resultDigest: p.resultDigest!,
    );
    expect((await learning.readNarrationPreview(permit)).wavBytes, isNotEmpty);
    expect(await learning.listVersions(), isEmpty);
    final confirmed = await learning.confirmNarrationCandidate(
      candidateId: h.id,
      expectedRevision: p.candidate.revision,
      resultDigest: p.resultDigest!,
      confirmationRequestId: 'explicit-after-reopen',
    );
    expect(
      (await learning.listVersions()).single.binding.learningVersionId,
      confirmed.binding.learningVersionId,
    );
    expect(h.worker.calls, 1);
    await learning.close();
    await materials.close();
    final nextMaterials = await FileMaterialStore.open(
      root: Directory('${h.root.path}/materials'),
      trustedOwnerId: owner,
    );
    final next = await FileLearningStore.open(
      root: Directory('${h.root.path}/learning'),
      materials: nextMaterials,
    );
    expect(
      (await next.readCandidateNarration(h.id)).confirmationKind,
      NarrationConfirmationKind.ready,
    );
    expect(
      (await next.listVersions()).single.binding.learningVersionId,
      confirmed.binding.learningVersionId,
    );
    await next.close();
    await nextMaterials.close();
  });

  test(
    'new-owner completed-result permit is invalid after an English edit',
    () async {
      final h = await completed();
      final owner = h.materials.trustedOwnerId;
      await h.close();
      final materials = await FileMaterialStore.open(
        root: Directory('${h.root.path}/materials'),
        trustedOwnerId: owner,
      );
      final learning = await FileLearningStore.open(
        root: Directory('${h.root.path}/learning'),
        materials: materials,
      );
      final p = await learning.readCandidateNarration(h.id);
      final permit = await learning.prepareNarrationPreview(
        candidateId: h.id,
        expectedRevision: p.candidate.revision,
        resultDigest: p.resultDigest!,
      );
      final edited = await learning.reviseCandidate(
        candidateId: h.id,
        expectedRevision: p.candidate.revision,
        sentences: const [
          LearningSentenceInput(
            english: 'We changed the sentence.',
            translation: 'Synthetic edit',
          ),
        ],
      );
      expect(await learning.isNarrationPreviewCurrent(permit), isFalse);
      expect(
        (await learning.readCandidateNarration(h.id)).completedResultReady,
        isFalse,
      );
      await expectLater(
        learning.confirmNarrationCandidate(
          candidateId: h.id,
          expectedRevision: edited.revision,
          resultDigest: p.resultDigest!,
          confirmationRequestId: 'declined-after-edit',
        ),
        throwsA(isA<LearningStoreException>()),
      );
      expect(h.worker.calls, 1);
      expect(await learning.listVersions(), isEmpty);
      await learning.close();
      await materials.close();
    },
  );
  test('retired result without registered snapshot cannot gain read or confirmation qualification', () async {
    final h = await completed();
    final owner = h.materials.trustedOwnerId;
    final p = await h.learning.readCandidateNarration(h.id);
    final operationId = p.operation!.operationId;
    await h.close();
    final ownerKey = sha256
        .convert(utf8.encode('learning-owner:$owner'))
        .toString();
    final directory = Directory('${h.root.path}/learning/$ownerKey');
    final currentSnapshot = await File('${directory.path}/learning.json')
        .readAsString();
    for (final name in ['learning.json', 'learning.bak']) {
      final file = File('${directory.path}/$name');
      final envelope = jsonDecode(currentSnapshot) as Map;
      final payload = envelope['payload'] as Map;
      final op = payload['narrationOperations'][operationId] as Map;
      op['snapshotReady'] = false;
      op.remove('snapshotRef');
      final snapshot = payload['narrationSnapshotIntents'][operationId] as Map;
      snapshot['phase'] = 'prepared';
      snapshot.remove('artifactRef');
      envelope['sha256'] = sha256
          .convert(utf8.encode(jsonEncode(payload)))
          .toString();
      await file.writeAsString(jsonEncode(envelope), flush: true);
    }
    final materials = await FileMaterialStore.open(
      root: Directory('${h.root.path}/materials'),
      trustedOwnerId: owner,
    );
    final learning = await FileLearningStore.open(
      root: Directory('${h.root.path}/learning'),
      materials: materials,
    );
    final retired = await learning.readCandidateNarration(h.id);
    expect(retired.completedResultReady, isFalse);
    expect(retired.operation!.currentlyApplicable, isFalse);
    await expectLater(
      learning.prepareNarrationPreview(
        candidateId: h.id,
        expectedRevision: retired.candidate.revision,
        resultDigest: retired.resultDigest!,
      ),
      throwsA(isA<LearningStoreException>()),
    );
    await expectLater(
      learning.confirmNarrationCandidate(
        candidateId: h.id,
        expectedRevision: retired.candidate.revision,
        resultDigest: retired.resultDigest!,
        confirmationRequestId: 'declined-missing-snapshot',
      ),
      throwsA(isA<LearningStoreException>()),
    );
    expect(h.worker.calls, 1);
    expect(await learning.listVersions(), isEmpty);
    await learning.close();
    await materials.close();
  });
}
