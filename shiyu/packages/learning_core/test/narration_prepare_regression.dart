import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:material_core/material_core.dart';

import '../lib/learning_core.dart';

void check(bool condition, String message) {
  if (!condition) throw StateError(message);
}

Future<void> main() async {
  final root = await Directory.systemTemp.createTemp('shiyu-narration-qa-');
  const owner = 'narration-prepare-synthetic-owner';
  final materials = await FileMaterialStore.open(
    root: Directory('${root.path}/materials'),
    trustedOwnerId: owner,
  );
  final learningRoot = Directory('${root.path}/learning');
  final learning = await FileLearningStore.open(
    root: learningRoot,
    materials: materials,
  );
  try {
    final draft = await materials.createDraft(
      title: 'Synthetic source',
      text: '这是原创合成材料。',
    );
    final source = await materials.confirmVersion(
      materialId: draft.materialId,
      expectedRevision: draft.revision,
    );
    final received = await learning.receiveCandidate(
      sender: const CandidateSender(
        integrationId: 'synthetic-only',
        transport: CandidateTransport.controlledTest,
      ),
      input: LearningCandidateInput(
        materialId: source.materialId,
        materialVersionId: source.versionId,
        sourceTextSha256: sha256.convert(utf8.encode(source.text)).toString(),
        deliveryId: 'synthetic-narration-no-provider',
        sentences: const [
          LearningSentenceInput(
            english: 'An original sample.',
            translation: '原创样本。',
          ),
        ],
        declaration: const SourceDeclaration(
          preparation: 'Synthetic structure only; no model or TTS execution.',
        ),
      ),
    );
    final manifest = File(
      '${learningRoot.path}/${sha256.convert(utf8.encode('learning-owner:$owner'))}/learning.json',
    );
    final before = await manifest.readAsBytes();
    var denied = false;
    try {
      await (learning as dynamic).prepare(
        NarrationPrepareRequest(
          candidateId: received.candidateId,
          expectedRevision: 1,
          requestId: 'unavailable-must-not-record-operation',
          voiceConfig: NarrationVoiceConfig(
            engineFamily: 'System.Speech',
            runtimeIdentity: 'synthetic-no-engine',
            runtimeEvidenceSha256: 'a' * 64,
            voiceId: 'synthetic-no-voice',
            voiceName: 'Synthetic, not executed',
            helperBuildSha256: 'b' * 64,
          ),
          processingChoice: NarrationProcessingChoice(
            usePurpose: NarrationUsePurpose.ownerAuthorizedPrivateLearning,
            rightsEvidence: 'synthetic test only',
            disclosureId: 'synthetic-v1',
          ),
        ),
      );
    } on NarrationException catch (error) {
      check(
        error.code == NarrationErrorCode.resourceUnavailable,
        'typed Unavailable required',
      );
      denied = true;
    }
    check(denied, 'default provider must reject, not create a fake queued job');
    check(
      base64.encode(await manifest.readAsBytes()) == base64.encode(before),
      'Unavailable must not persist consent, snapshot intent or operation',
    );
    check(
      (await learning.readCandidate(received.candidateId)).revision == 1 &&
          (await learning.listVersions()).isEmpty,
      'candidate and formal learning stay unchanged',
    );
    stdout.writeln(
      'PASS unavailable resource leaves candidate and authority byte-identical',
    );
  } catch (error) {
    exitCode = 1;
    stderr.writeln('FAIL unavailable prepare: ${error.runtimeType}');
  } finally {
    await learning.close();
    await materials.close();
  }
}
