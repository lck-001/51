import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

import '../lib/learning_core.dart';
import 'narration_operation_regression.dart' as n1;
import 'narration_result_regression.dart' as n2;

Future<void> main() async {
  for (final variant in [
    'missing-ready-ack',
    'foreign-binding-digest',
    'terminal-incomplete',
    'extra-intent-key',
    'receipt-revision',
    'foreign-local-voice',
  ]) {
    await n2.withWorker(
      'strict schema5 rejects $variant and preserves original damaged bytes',
      (lab, worker, queued) async {
        await n2.start(lab, queued);
        await lab.learning.drainNarrationOperations();
        final c = await lab.learning.readCandidate(lab.candidateId),
            p = await lab.persisted(),
            binding =
                p['candidates'][lab.candidateId]['narrationBinding'] as Map;
        await lab.learning.confirmNarrationCandidate(
          candidateId: lab.candidateId,
          expectedRevision: c.revision,
          resultDigest: binding['resultDigest'] as String,
          confirmationRequestId: 'integrity-ready',
        );
        await lab.learning.close();
        final authority = await lab.persisted(),
            candidate = authority['candidates'][lab.candidateId] as Map;
        final opId = (candidate['narrationBinding'] as Map)['operationId'];
        switch (variant) {
          case 'missing-ready-ack':
            (authority['narrationReadyConfirmations'] as Map).clear();
          case 'foreign-binding-digest':
            candidate['narrationBinding']['resultDigest'] = 'f' * 64;
          case 'terminal-incomplete':
            authority['narrationOperations'][opId]['terminalEvidence']['writersSettled'] =
                false;
          case 'extra-intent-key':
            authority['narrationResultIntents'][opId]['unapproved'] = 'extra';
          case 'receipt-revision':
            authority['narrationResultReceipts'][opId]['attachedRevision'] = 1;
          case 'foreign-local-voice':
            (authority['versions'] as Map)
                    .values
                    .single['media']['provenance']['localNarration']['actualVoiceId'] =
                'foreign';
        }
        final raw = jsonEncode({
          'schema': 5,
          'payload': authority,
          'sha256': sha256
              .convert(utf8.encode(jsonEncode(authority)))
              .toString(),
        });
        final partition =
            '${lab.learningRoot.path}/${sha256.convert(utf8.encode('learning-owner:${lab.materials.trustedOwnerId}'))}';
        final primary = File('$partition/learning.json'),
            backup = File('$partition/learning.bak');
        await primary.writeAsString(raw, flush: true);
        await backup.writeAsString(raw, flush: true);
        var refused = false;
        try {
          final reopened = await FileLearningStore.open(
            root: lab.learningRoot,
            materials: lab.materials,
          );
          try {
            reopened.narrationScopeId;
          } on LearningStoreException catch (e) {
            refused = e.code == LearningErrorCode.recoveryHold;
          }
          await reopened.close();
        } on LearningStoreException catch (e) {
          refused =
              e.code == LearningErrorCode.corruptStore ||
              e.code == LearningErrorCode.recoveryHold;
        }
        n1.check(
          refused &&
              await primary.readAsString() == raw &&
              await backup.readAsString() == raw,
          'no downgrade, silent partial, or repair overwrite',
        );
      },
    );
  }
}
