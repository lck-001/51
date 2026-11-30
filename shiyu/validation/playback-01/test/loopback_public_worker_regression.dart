import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:learning_core/learning_core.dart';

import 'package:shiyu_playback_probe/loopback_public_narration_worker.dart';

import '../../../packages/learning_core/test/support.dart';

NarrationWorkerInput input() => NarrationWorkerInput(
  scope: NarrationScope(scopeId: '1' * 32, ownerId: 'synthetic-runtime-owner'),
  operationId: '2' * 32,
  operationRevision: 3,
  attemptId: '3' * 32,
  fence: 1,
  consentId: '4' * 32,
  consentEpoch: 0,
  runId: '5' * 32,
  materialId: '6' * 32,
  sourceVersionId: '7' * 32,
  sourceTextSha256: 'a' * 64,
  candidateId: '8' * 32,
  inputRevision: 1,
  englishEpoch: 0,
  snapshotSha256: 'b' * 64,
  englishSha256: NarrationCodec.sha256Of(
    NarrationEnglishText(['We process only new partitions.']),
  ),
  englishSentences: ['We process only new partitions.'],
  voiceConfig: NarrationVoiceConfig(
    engineFamily: 'System.Speech',
    runtimeIdentity: 'synthetic-not-executed',
    runtimeEvidenceSha256: 'c' * 64,
    voiceId: 'synthetic-not-actual-Zira',
    voiceName: 'Microsoft Zira Desktop',
    helperBuildSha256: 'd' * 64,
  ),
  processingChoice: NarrationProcessingChoice(
    usePurpose: NarrationUsePurpose.originalSyntheticPrivateTest,
    networkPolicy: NarrationNetworkPolicy.unknownEnginePublicSampleOnly,
    rightsEvidence: 'Original synthetic protocol test; no speech engine.',
    disclosureId: 'synthetic-runtime-v1',
  ),
);

Map<String, Object?> result(List<int> request, {int exitCode = 0}) => {
  'schema': 'shiyu.fixed-public-worker.result.v1',
  'runId': input().runId,
  'requestSha256': sha256.convert(request).toString(),
  'helperRunId': 'tts-file-0123abcd',
  'actualEngineId': 'System.Speech',
  'actualVoiceId': input().voiceConfig.voiceId,
  'actualVoiceName': input().voiceConfig.voiceName,
  'actualCulture': 'en-US',
  'workerBuildSha256': input().voiceConfig.helperBuildSha256,
  'processExitCode': exitCode,
  'processExited': true,
  'stdoutEof': true,
  'stderrEof': true,
  'outputClosed': true,
  'writersSettled': true,
  'wavBase64': base64Encode(Uint8List(46)..[44] = 1),
};

Future<void> rejected(Future<dynamic> future) async {
  var denied = false;
  try {
    await future;
  } catch (_) {
    denied = true;
  }
  expectThat(denied, 'expected typed/provider refusal');
}

Future<void> withBroker(
  Future<void> Function(HttpServer, LoopbackPublicNarrationWorker) body,
) async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  final worker = LoopbackPublicNarrationWorker(
    endpoint: Uri.parse('http://127.0.0.1:${server.port}/run'),
    capability: 'e' * 64,
  );
  try {
    await body(server, worker);
  } finally {
    await server.close(force: true);
  }
}

Future<void> main(List<String> args) async {
  if (args.contains('--unknown-child')) {
    await withBroker((server, worker) async {
      server.listen((request) async {
        await request.drain<void>();
        request.response.headers.contentType = ContentType.json;
        request.response.write('{}');
        await request.response.close();
      });
      var completed = false;
      worker
          .run(input(), stopRequested: Completer<void>().future)
          .then(
            (_) => completed = true,
            onError: (Object _) {
              completed = true;
            },
          );
      await Future<void>.delayed(const Duration(milliseconds: 150));
      expectThat(!completed, 'malformed proof cannot finish admitted worker');
      await rejected(
        worker.run(input(), stopRequested: Completer<void>().future),
      );
      stdout.writeln(
        'PASS simulated unknown retains admission and blocks a second run',
      );
    });
    // This process has only a fake loopback server: no native task was created.
    // The explicit test-program exit does not implement production recovery.
    exit(0);
  }
  final cases = Cases();
  await cases.run(
    'endpoint requires exact loopback path without redirect credentials',
    () async {
      for (final address in [
        'http://localhost:1/run',
        'http://127.0.0.1:1/run?x=1',
        'https://127.0.0.1:1/run',
        'http://127.0.0.1:1/result',
      ]) {
        var denied = false;
        try {
          LoopbackPublicNarrationWorker(
            endpoint: Uri.parse(address),
            capability: 'e' * 64,
          );
        } on ArgumentError {
          denied = true;
        }
        expectThat(denied, 'unsupported runtime endpoint');
      }
    },
  );
  await cases.run(
    'trusted notStarted completes failure only for the exact request binding',
    () async {
      await withBroker((server, worker) async {
        server.listen((request) async {
          final bytes = await request.fold<List<int>>(
            [],
            (all, chunk) => all..addAll(chunk),
          );
          request.response.statusCode = HttpStatus.conflict;
          request.response.headers.contentType = ContentType.json;
          request.response.write(
            jsonEncode({
              'schema': 'shiyu.fixed-public-worker.not-started.v1',
              'runId': input().runId,
              'requestSha256': sha256.convert(bytes).toString(),
              'notStarted': true,
            }),
          );
          await request.response.close();
        });
        await rejected(
          worker.run(input(), stopRequested: Completer<void>().future),
        );
      });
    },
  );
  await cases.run('successful protocol retains exact tuple and returns independent copied bytes', () async {
    await withBroker((server, worker) async {
      server.listen((request) async {
        expectThat(
          request.method == 'POST' &&
              request.uri.path == '/run' &&
              request.headers.value(HttpHeaders.authorizationHeader) ==
                  'Bearer ${'e' * 64}',
          'private fixed method/path/capability',
        );
        final bytes = await request.fold<List<int>>(
          [],
          (all, chunk) => all..addAll(chunk),
        );
        final descriptor = jsonDecode(utf8.decode(bytes)) as Map;
        expectThat(
          descriptor['scopeId'] == input().scope.scopeId &&
              descriptor['sourceVersionId'] == input().sourceVersionId &&
              descriptor['consentId'] == input().consentId &&
              descriptor['fence'] == input().fence &&
              descriptor['operationRevision'] == 3 &&
              (descriptor['english'] as List).single ==
                  input().englishSentences.single &&
              !descriptor.containsKey('snapshot') &&
              !descriptor.containsKey('translation'),
          'no bilingual mutable snapshot or missing authorization tuple',
        );
        request.response.headers.contentType = ContentType.json;
        request.response.write(jsonEncode(result(bytes)));
        await request.response.close();
      });
      final output = await worker.run(
        input(),
        stopRequested: Completer<void>().future,
      );
      final bytes = output.wavBytes;
      bytes[44] = 9;
      expectThat(
        output.wavBytes[44] == 1 &&
            output.terminalEvidence.isSuccessfulTerminal,
        'transport contract only; not real speech or PCM validation proof',
      );
    });
  });
  await cases.run(
    'known inner failure completes only after full terminal evidence',
    () async {
      await withBroker((server, worker) async {
        server.listen((request) async {
          final bytes = await request.fold<List<int>>(
            [],
            (all, chunk) => all..addAll(chunk),
          );
          request.response.headers.contentType = ContentType.json;
          request.response.statusCode = 422;
          request.response.write(jsonEncode(result(bytes, exitCode: 64)));
          await request.response.close();
        });
        await rejected(
          worker.run(input(), stopRequested: Completer<void>().future),
        );
      });
    },
  );
  await cases.run('stop before dispatch starts no local request', () async {
    await withBroker((server, worker) async {
      var calls = 0;
      server.listen((request) {
        calls++;
        request.response.close();
      });
      final stopped = Completer<void>()..complete();
      await rejected(worker.run(input(), stopRequested: stopped.future));
      expectThat(calls == 0, 'no request after pre-dispatch stop');
    });
  });
  await cases.run('missing terminal proof stays pending in an isolated no-native test process', () async {
    final packages = await Isolate.packageConfig;
    final process = await Process.start(Platform.resolvedExecutable, [
      if (packages != null) '--packages=${packages.toFilePath()}',
      Platform.script.toFilePath(),
      '--unknown-child',
    ]);
    final out = process.stdout.transform(utf8.decoder).join();
    final err = process.stderr.transform(utf8.decoder).join();
    final code = await process.exitCode;
    final text = await out;
    final errors = await err;
    expectThat(
      code == 0 &&
          errors.isEmpty &&
          text.contains('PASS simulated unknown retains admission'),
      'original fake-only child must exit naturally after asserting no completion',
    );
  });
  cases.finish();
}
