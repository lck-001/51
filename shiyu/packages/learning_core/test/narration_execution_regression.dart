import 'dart:typed_data';

import '../lib/learning_core.dart';

void check(bool value, String reason) {
  if (!value) throw StateError(reason);
}

void rejected(void Function() action) {
  try {
    action();
  } on NarrationException catch (error) {
    check(
      {
        NarrationErrorCode.invalidInput,
        NarrationErrorCode.invalidEncoding,
      }.contains(error.code),
      'typed invalid input required',
    );
    return;
  }
  throw StateError('invalid execution value accepted');
}

NarrationWorkerTerminalEvidence terminal({bool closed = true}) =>
    NarrationWorkerTerminalEvidence(
      runId: '1' * 32,
      workerBuildSha256: 'a' * 64,
      processExitCode: 0,
      processExited: true,
      stdoutEof: true,
      stderrEof: true,
      outputClosed: closed,
      writersSettled: true,
    );
NarrationWorkerInput input(
  List<String> english, {
  String? hash,
  String? sourceId,
}) => NarrationWorkerInput(
  scope: NarrationScope(
    scopeId: '1' * 32,
    ownerId: 'synthetic-execution-owner',
  ),
  operationId: '2' * 32,
  operationRevision: 3,
  attemptId: '3' * 32,
  fence: 1,
  consentId: '4' * 32,
  consentEpoch: 0,
  runId: '5' * 32,
  materialId: '6' * 32,
  sourceVersionId: sourceId ?? '7' * 32,
  sourceTextSha256: 'a' * 64,
  candidateId: '8' * 32,
  inputRevision: 1,
  englishEpoch: 0,
  snapshotSha256: 'b' * 64,
  englishSha256: hash ?? NarrationCodec.sha256Of(NarrationEnglishText(english)),
  englishSentences: english,
  voiceConfig: NarrationVoiceConfig(
    engineFamily: 'System.Speech',
    runtimeIdentity: 'synthetic-not-executed',
    runtimeEvidenceSha256: 'c' * 64,
    voiceId: 'synthetic-id',
    voiceName: 'Synthetic',
    helperBuildSha256: 'd' * 64,
  ),
  processingChoice: NarrationProcessingChoice(
    usePurpose: NarrationUsePurpose.originalSyntheticPrivateTest,
    rightsEvidence: 'Synthetic type validation only.',
    disclosureId: 'synthetic-v1',
  ),
);

void main() {
  final sentences = ['We process only new partitions.'];
  final bound = input(sentences);
  sentences[0] = 'Changed after construction.';
  check(
    bound.englishSentences.single == 'We process only new partitions.',
    'input must own immutable English',
  );
  var immutable = false;
  try {
    bound.englishSentences.add('Another.');
  } on UnsupportedError {
    immutable = true;
  }
  check(immutable, 'caller cannot mutate worker sentences');
  rejected(() => input(['Another sentence.'], hash: bound.englishSha256));
  rejected(() => input(['A sentence.'], sourceId: 'not-a-source-id'));
  rejected(() => input([String.fromCharCode(0xd800)]));
  final bytes = Uint8List(46)..[44] = 1;
  final output = NarrationWorkerOutput(
    wavBytes: bytes,
    actualEngineId: 'System.Speech',
    actualVoiceId: 'synthetic-id',
    actualVoiceName: 'Synthetic',
    actualCulture: 'en-US',
    terminalEvidence: terminal(),
  );
  bytes[44] = 9;
  final exposed = output.wavBytes;
  exposed[44] = 7;
  check(
    output.wavBytes[44] == 1,
    'output must own bytes and defend readback mutation',
  );
  check(
    terminal().isSuccessfulTerminal &&
        !terminal(closed: false).isSuccessfulTerminal,
    'exit/EOF without output-close is not successful terminal',
  );
  check(terminal().toRecord().length == 8, 'terminal shape must stay exact');
  NarrationMediaEvidence media(int attached) => NarrationMediaEvidence(
    scope: bound.scope,
    operationId: bound.operationId,
    attemptId: bound.attemptId,
    fence: bound.fence,
    runId: bound.runId,
    resultDigest: 'e' * 64,
    inputRevision: bound.inputRevision,
    attachedRevision: attached,
    englishEpoch: bound.englishEpoch,
    englishSha256: bound.englishSha256,
    snapshotSha256: bound.snapshotSha256,
    voiceConfigSha256: bound.voiceConfig.voiceConfigSha256,
    sourceTextSha256: bound.sourceTextSha256,
    actualEngineId: 'System.Speech',
    actualVoiceId: 'synthetic-id',
    actualVoiceName: 'Synthetic',
    actualCulture: 'en-US',
  );
  final provenance = ContentProvenance(
    origin: ContentOrigin.localOsTts,
    reference: 'narration:synthetic',
    localNarration: media(2),
  );
  check(
    provenance.external == null &&
        provenance.localNarration!.toRecord().length == 18 &&
        provenance.localNarration!.runId == bound.runId,
    'typed local evidence retains closed identity',
  );
  rejected(() => media(1));
  stdoutMessage();
}

void stdoutMessage() => print(
  'PASS execution immutable inputs/outputs, hash/ID/Unicode rejection, terminal and typed provenance (10 checks)',
);
