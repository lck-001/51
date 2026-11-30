import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

import '../lib/learning_core.dart';
import 'narration_operation_regression.dart' as fixture;
import 'narration_recovery_regression.dart' show envelope, same;

Future<void> main() async {
  var passed = 0, failed = 0;
  for (final variant in [
    'missing-ack',
    'cross-candidate',
    'cross-scope',
    'bad-digest',
    'missing-local-choice',
  ]) {
    final lab = await fixture.Lab.open();
    FileLearningStore? reopened;
    try {
      final initial = await lab.learning.prepare(lab.request());
      await lab.learning.drainNarrationOperations();
      final op = await lab.learning.read(initial.operationId);
      await lab.learning.cancel(
        operationId: op.operationId,
        expectedOperationRevision: op.revision,
      );
      final version = await lab.learning.confirmTextOnlyCandidate(
        candidateId: lab.candidateId,
        expectedRevision: 1,
        confirmationRequestId: 'synthetic-ack-recovery',
      );
      fixture.check(
        version.state == LearningState.partial && version.media == null,
        'actual partial ACK baseline',
      );
      await lab.learning.close();
      final partition = Directory(
        '${lab.learningRoot.path}/${sha256.convert(utf8.encode('learning-owner:${lab.materials.trustedOwnerId}'))}',
      );
      File file(String name) => File('${partition.path}/$name');
      final original =
          jsonDecode(await file('learning.json').readAsString()) as Map;
      final p = original['payload'] as Map<String, dynamic>;
      final c = (p['candidates'] as Map)[lab.candidateId] as Map;
      final acks = p['narrationTextOnlyConfirmations'] as Map;
      final ack = acks[c['narrationTextOnlyConfirmationRef']] as Map;
      switch (variant) {
        case 'missing-ack':
          acks.clear();
        case 'cross-candidate':
          ack['candidateId'] = '9' * 32;
        case 'cross-scope':
          ack['scopeId'] = '9' * 32;
        case 'bad-digest':
          ack['payloadDigest'] = '9' * 64;
        case 'missing-local-choice':
          c.remove('narrationChoice');
      }
      // Both peers carry identical, valid-checksum malformed content. This
      // isolates journal validation from sequence/conflicting-peer checks.
      final bytes = envelope(original['schema'] as int, p);
      await file('learning.json').writeAsBytes(bytes, flush: true);
      await file('learning.bak').writeAsBytes(bytes, flush: true);
      final marker = await file('store.marker').readAsBytes();
      try {
        reopened = await FileLearningStore.open(
          root: lab.learningRoot,
          materials: lab.materials,
        );
      } on LearningStoreException catch (error) {
        fixture.check(
          {
            LearningErrorCode.recoveryHold,
            LearningErrorCode.corruptStore,
          }.contains(error.code),
          'typed corruption required',
        );
      }
      if (reopened != null) {
        fixture.check(
          reopened.recoveryReport.issues.any(
            (s) => s.startsWith('recovery_hold:'),
          ),
          'bad ACK became trusted clean authority',
        );
        var denied = false;
        try {
          reopened.narrationScopeId;
        } on LearningStoreException catch (error) {
          denied = error.code == LearningErrorCode.recoveryHold;
        }
        fixture.check(denied, 'bad ACK must not grant a narration scope');
        await reopened.close();
        reopened = null;
      }
      fixture.check(
        same(bytes, await file('learning.json').readAsBytes()) &&
            same(bytes, await file('learning.bak').readAsBytes()) &&
            same(marker, await file('store.marker').readAsBytes()),
        'corrupt authority was rewritten',
      );
      passed++;
      stdout.writeln('PASS $variant actual ACK mutation denied byte-for-byte');
    } catch (error) {
      failed++;
      stderr.writeln('FAIL $variant: $error');
    } finally {
      if (reopened != null) await reopened.close();
      await lab.close();
    }
  }
  stdout.writeln(
    'RESULT passed=$passed failed=$failed total=${passed + failed}',
  );
  if (failed > 0) exitCode = 1;
}
