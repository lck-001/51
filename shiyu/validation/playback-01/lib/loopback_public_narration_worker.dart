import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:learning_core/learning_core.dart';

/// Owner-injected connection to an already reviewed, task-owned local broker.
/// Does not start a process or install a default provider in the ordinary App.
/// Its ephemeral capability is never persisted or exposed to AgentBridge.
final class LoopbackPublicNarrationWorker implements NarrationWorker {
  LoopbackPublicNarrationWorker({
    required this.endpoint,
    required String capability,
    this.notStartedEvidenceFactory,
  }) : _capability = capability {
    if (endpoint.scheme != 'http' ||
        endpoint.host != '127.0.0.1' ||
        endpoint.port <= 0 ||
        endpoint.path != '/run' ||
        endpoint.hasQuery ||
        endpoint.hasFragment ||
        endpoint.userInfo.isNotEmpty ||
        !RegExp(r'^[a-f0-9]{64}$').hasMatch(capability)) {
      throw ArgumentError('exact_loopback_runtime_endpoint_required');
    }
  }
  final NarrationNotStartedEvidenceFactory? notStartedEvidenceFactory;
  final Uri endpoint;
  final String _capability;
  bool _busy = false;
  final List<_UnknownBrokerRun> _unknownRuns = [];

  @override
  Future<NarrationWorkerOutput> run(
    NarrationWorkerInput input, {
    required Future<void> stopRequested,
  }) async {
    if (_busy) throw StateError('narration_worker_busy');
    _busy = true;
    var stopped = false,
        sent = false,
        terminal = false,
        clientCloseEntered = false,
        clientClosed = false;
    stopRequested.then((_) => stopped = true).ignore();
    final client = HttpClient()..findProxy = (_) => 'DIRECT';
    HttpClientRequest? request;
    HttpClientResponse? response;
    try {
      if (input.englishSentences.length != 1 ||
          input.englishSentences.single != 'We process only new partitions.' ||
          input.processingChoice.networkPolicy !=
              NarrationNetworkPolicy.unknownEnginePublicSampleOnly ||
          input.processingChoice.usePurpose !=
              NarrationUsePurpose.originalSyntheticPrivateTest ||
          input.voiceConfig.engineFamily != 'System.Speech' ||
          input.voiceConfig.voiceName != 'Microsoft Zira Desktop' ||
          input.voiceConfig.rate != 0 ||
          input.voiceConfig.volume != 100) {
        throw const NarrationException(NarrationErrorCode.resourceUnavailable);
      }
      final descriptor = <String, Object?>{
        'schema': 'shiyu.fixed-public-worker.request.v1',
        'runId': input.runId,
        'scopeId': input.scope.scopeId,
        'ownerId': input.scope.ownerId,
        'operationId': input.operationId,
        'operationRevision': input.operationRevision,
        'attemptId': input.attemptId,
        'fence': input.fence,
        'consentId': input.consentId,
        'consentEpoch': input.consentEpoch,
        'materialId': input.materialId,
        'sourceVersionId': input.sourceVersionId,
        'candidateId': input.candidateId,
        'inputRevision': input.inputRevision,
        'englishEpoch': input.englishEpoch,
        'sourceTextSha256': input.sourceTextSha256,
        'snapshotSha256': input.snapshotSha256,
        'englishSha256': input.englishSha256,
        'english': input.englishSentences,
        'voiceConfigSha256': input.voiceConfig.voiceConfigSha256,
        'helperBuildSha256': input.voiceConfig.helperBuildSha256,
        'voiceId': input.voiceConfig.voiceId,
        'voiceName': input.voiceConfig.voiceName,
        'rate': input.voiceConfig.rate,
        'volume': input.voiceConfig.volume,
      };
      final bytes = utf8.encode(jsonEncode(descriptor));
      if (bytes.length > 16 * 1024) {
        throw StateError('narration_request_bounds');
      }
      final requestHash = sha256.convert(bytes).toString();
      if (stopped) throw StateError('narration_stopped_before_start');
      request = await client.postUrl(endpoint);
      request.followRedirects = false;
      request.maxRedirects = 0;
      request.headers.set(
        HttpHeaders.authorizationHeader,
        'Bearer $_capability',
      );
      request.headers.contentType = ContentType.json;
      request.contentLength = bytes.length;
      if (stopped) throw StateError('narration_stopped_before_start');
      // Once sent, disconnection or malformed evidence cannot complete this
      // lifetime: the original broker may still own a real native writer.
      sent = true;
      request.add(bytes);
      response = await request.close();
      final captured = BytesBuilder(copy: true);
      var overflow = false;
      await for (final chunk in response) {
        const limit = 3 * 1024 * 1024;
        final room = limit - captured.length;
        if (chunk.length > room) overflow = true;
        if (room > 0) captured.add(chunk.take(room).toList());
        // Continue draining even after the retention budget has been reached.
      }
      if (overflow ||
          response.headers.contentType?.mimeType != 'application/json') {
        throw StateError('narration_broker_invalid_response');
      }
      final responseBytes = captured.takeBytes();
      final decoded = jsonDecode(utf8.decode(responseBytes));
      if (decoded is! Map<String, dynamic> ||
          decoded['runId'] != input.runId ||
          decoded['requestSha256'] != requestHash) {
        throw StateError('narration_broker_wrong_run');
      }
      // A trusted rejection is safe only when it proves this exact request
      // never started a native job and has no remaining admitted writer.
      if (decoded['schema'] == 'shiyu.fixed-public-worker.not-started.v1' &&
          decoded.length == 4 &&
          decoded['notStarted'] == true &&
          response.statusCode == HttpStatus.conflict) {
        terminal = true;
        final factory = notStartedEvidenceFactory;
        if (factory != null) {
          // The response is fully drained above. Close this original client
          // before asking an owner to attest transport settlement; never make
          // the factory wait on the finally block of its own pending Future.
          clientCloseEntered = true;
          client.close(force: false);
          clientClosed = true;
          final evidence = await factory.attest(
            input: input,
            requestSha256: requestHash,
            responseSha256: sha256.convert(responseBytes).toString(),
          );
          if (!identical(evidence.input, input) ||
              evidence.requestSha256 != requestHash) {
            throw StateError('not_started_factory_wrong_original_dispatch');
          }
          throw NarrationNotStarted(evidence);
        }
        throw StateError('narration_broker_rejected_before_start');
      }
      const keys = {
        'schema',
        'runId',
        'requestSha256',
        'helperRunId',
        'actualEngineId',
        'actualVoiceId',
        'actualVoiceName',
        'actualCulture',
        'workerBuildSha256',
        'processExitCode',
        'processExited',
        'stdoutEof',
        'stderrEof',
        'outputClosed',
        'writersSettled',
        'wavBase64',
      };
      if (decoded.length != keys.length ||
          decoded.keys.any((key) => !keys.contains(key)) ||
          decoded['schema'] != 'shiyu.fixed-public-worker.result.v1' ||
          decoded['workerBuildSha256'] != input.voiceConfig.helperBuildSha256 ||
          decoded['actualEngineId'] != input.voiceConfig.engineFamily ||
          decoded['actualVoiceId'] != input.voiceConfig.voiceId ||
          decoded['actualVoiceName'] != input.voiceConfig.voiceName ||
          decoded['actualCulture'] != 'en-US' ||
          decoded['helperRunId'] is! String ||
          !RegExp(r'^tts-file-[a-f0-9]{8}$')
              .hasMatch(decoded['helperRunId'] as String) ||
          decoded['processExitCode'] is! int ||
          [
            'processExited',
            'stdoutEof',
            'stderrEof',
            'outputClosed',
            'writersSettled',
          ].any((key) => decoded[key] != true)) {
        throw StateError('narration_broker_missing_inner_terminal_proof');
      }
      terminal = true;
      if (response.statusCode != HttpStatus.ok ||
          decoded['processExitCode'] != 0) {
        throw StateError('narration_inner_failed_after_terminal');
      }
      final audio = base64Decode(decoded['wavBase64'] as String);
      if (audio.length < 46 ||
          audio.length > NarrationContractLimits.maxAudioBytes) {
        throw StateError('narration_broker_audio_bounds');
      }
      return NarrationWorkerOutput(
        wavBytes: audio,
        actualEngineId: decoded['actualEngineId'] as String,
        actualVoiceId: decoded['actualVoiceId'] as String,
        actualVoiceName: decoded['actualVoiceName'] as String,
        actualCulture: decoded['actualCulture'] as String,
        terminalEvidence: NarrationWorkerTerminalEvidence(
          runId: input.runId,
          workerBuildSha256: decoded['workerBuildSha256'] as String,
          processExitCode: 0,
          processExited: true,
          stdoutEof: true,
          stderrEof: true,
          outputClosed: true,
          writersSettled: true,
        ),
      );
    } catch (error, stack) {
      if (sent && (!terminal || (clientCloseEntered && !clientClosed))) {
        final unknown = _UnknownBrokerRun(
          client,
          request,
          response,
          error,
          stack,
          input,
        );
        _unknownRuns.add(unknown);
        await unknown.pending.future;
      }
      Error.throwWithStackTrace(error, stack);
    } finally {
      // Unknown work never reaches cleanup and never releases its admission.
      if (!sent && request != null) {
        request.done.ignore();
        request.abort();
      }
      if (!clientCloseEntered) {
        clientCloseEntered = true;
        client.close(force: false);
        clientClosed = true;
      }
      _busy = false;
    }
  }
}

final class _UnknownBrokerRun {
  _UnknownBrokerRun(
    this.client,
    this.request,
    this.response,
    this.error,
    this.stack,
    this.input,
  ) : keepAlive = Timer.periodic(const Duration(seconds: 30), (_) {});
  final HttpClient client;
  final HttpClientRequest? request;
  final HttpClientResponse? response;
  final Object error;
  final StackTrace stack;
  final NarrationWorkerInput input;
  final Timer keepAlive;
  final Completer<void> pending = Completer<void>();
}
