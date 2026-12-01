// Pure owner-boundary tests. No process, HTTP, native player or old root.
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:learning_core/learning_core.dart';

import 'package:shiyu_playback_probe/client_n3_public_narration_scope.dart';

void check(bool value) {
  if (!value) throw StateError('assertion_failed');
}

Future<void> denied(Future<void> Function() action) async {
  try {
    await action();
  } on N3PublicNarrationException catch (error) {
    check(error.toString() == 'n3_public_narration_rejected');
    return;
  }
  throw StateError('expected_rejection');
}

Map<String, Object?> config() => {
  'schema': 'shiyu.n3.public-narration-owner.v1',
  'scope': 'ui-73b9a610',
  'attempt': 'a' * 32,
  'slots': [
    {'endpoint': 'http://127.0.0.1:30101/run', 'capability': 'b' * 64},
    {'endpoint': 'http://127.0.0.1:30102/run', 'capability': 'c' * 64},
  ],
};

N3PublicNarrationScope? guard({
  bool enabled = true,
  bool debug = true,
  bool windows = true,
  bool plan = true,
  String scope = 'ui-73b9a610',
  String? raw,
}) => N3PublicNarrationScope.guard(
  enabled: enabled,
  debug: debug,
  windows: windows,
  validatedPlan: plan,
  plannedScope: scope,
  runId: 'ui-73b9a610',
  attempt: 'a' * 32,
  configuration: raw ?? jsonEncode(config()),
);

String id(String value) =>
    sha256.convert(utf8.encode(value)).toString().substring(0, 32);

NarrationSnapshot snapshot(
  String candidate, {
  String english = n3PublicEnglish,
  String chinese = n3PublicChinese,
  String owner = 'local-device-only',
  String scope = 'learning-scope',
  int revision = 1,
  int epoch = 0,
}) => NarrationSnapshot(
  scope: NarrationScope(scopeId: id(scope), ownerId: owner),
  materialId: id('material-$candidate'),
  sourceVersionId: id('source-$candidate'),
  sourceTextSha256: sha256.convert(utf8.encode(chinese)).toString(),
  candidateId: id(candidate),
  inputRevision: revision,
  englishEpoch: epoch,
  sentences: [LearningSentenceInput(english: english, translation: chinese)],
);

NarrationWorkerInput input(NarrationSnapshot s) => NarrationWorkerInput(
  scope: s.scope,
  operationId: 'a' * 32,
  operationRevision: 1,
  attemptId: 'b' * 32,
  fence: 1,
  consentId: 'c' * 32,
  consentEpoch: 0,
  runId: 'd' * 32,
  materialId: s.materialId,
  sourceVersionId: s.sourceVersionId,
  sourceTextSha256: s.sourceTextSha256,
  candidateId: s.candidateId,
  inputRevision: s.inputRevision,
  englishEpoch: s.englishEpoch,
  snapshotSha256: s.snapshotSha256,
  englishSha256: s.englishSha256,
  englishSentences: s.sentences.map((v) => v.english),
  voiceConfig: n3PublicVoice(),
  processingChoice: n3PublicProcessing(),
);

Future<void> main() async {
  check(
    guard(
          enabled: false,
          debug: false,
          windows: false,
          plan: false,
          raw: 'secret',
        ) ==
        null,
  );
  for (final action in <N3PublicNarrationScope? Function()>[
    () => guard(debug: false),
    () => guard(windows: false),
    () => guard(plan: false),
    () => guard(scope: 'ui-00000000'),
    () => guard(raw: 'secret ${'b' * 64}'),
    () => guard(raw: ' ' * 8193),
  ]) {
    await denied(() async {
      action();
    });
  }
  for (final change in <void Function(Map<String, Object?>)>[
    (c) => c['scope'] = 'ui-00000000',
    (c) => c['attempt'] = 'd' * 32,
    (c) => c['root'] = 'arbitrary',
    (c) => c['slots'] = [],
    (c) => (c['slots'] as List)[1] = (c['slots'] as List)[0],
    (c) => ((c['slots'] as List)[0] as Map)['endpoint'] =
        'http://localhost:30101/run',
    (c) => ((c['slots'] as List)[0] as Map)['endpoint'] =
        'http://127.0.0.1:30101/run?q=secret',
    (c) => ((c['slots'] as List)[0] as Map)['capability'] = 'bad-secret',
  ]) {
    final c = config();
    change(c);
    await denied(() async {
      guard(raw: jsonEncode(c));
    });
  }
  final scope = guard()!;
  check(!scope.slots.first.toString().contains('b' * 64));
  final gate = N3PublicNarrationGate(scope);
  Future<void> admit(NarrationSnapshot s) => gate.requireAvailable(
    snapshot: s,
    voiceConfig: n3PublicVoice(),
    processingChoice: n3PublicProcessing(),
  );
  for (final s in [
    snapshot('bad1', english: 'We only process new partitions.'),
    snapshot('bad2', chinese: 'private'),
    snapshot('bad3', owner: 'other'),
  ]) {
    await denied(() => admit(s));
  }
  await denied(
    () => gate.requireAvailable(
      snapshot: snapshot('a'),
      voiceConfig: n3PublicVoice(),
      processingChoice: NarrationProcessingChoice(
        usePurpose: NarrationUsePurpose.originalSyntheticPrivateTest,
        rightsEvidence: 'wrong policy',
        disclosureId: 'wrong',
      ),
    ),
  );
  final a = snapshot('a'), b = snapshot('b');
  await admit(a);
  await admit(a);
  await denied(() => admit(snapshot('a', revision: 2)));
  await denied(() => admit(snapshot('b', scope: 'other-scope')));
  await admit(b);
  await denied(() => admit(snapshot('third')));
  await denied(() async {
    gate.claimRun(input(snapshot('a', epoch: 1)));
  });
  check(gate.claimRun(input(a)) == 0);
  await denied(() => admit(a));
  await denied(() async {
    gate.claimRun(input(a));
  });
  check(gate.claimRun(input(b)) == 1);
  await denied(() => admit(b));
  await denied(() async {
    gate.claimRun(input(b));
  });
  stdout.writeln(
    'PASS public owner guard, exact snapshots, two one-shot slots; no native execution',
  );
}
