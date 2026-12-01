/// Finite public Windows experiment. No process, IO, manifest or UI authority.
library;

import 'dart:convert';

import 'package:agent_bridge/agent_bridge.dart' show decodeAgentBridgeJson;
import 'package:crypto/crypto.dart';
import 'package:learning_core/learning_core.dart';

const n3PublicChinese = '我们只处理新增分区。';
const n3PublicEnglish = 'We process only new partitions.';
const n3PublicHelperSha =
    'af081e613c1cae8ff820d5d1f679d0f70867c06f32074874a52b4cc7a89c70b7';
const n3PublicRuntimeSha =
    '619d03358e8f2eda660a3d48eab0556a9b77708ede3aa09f9af06999ab976e8e';

final class N3PublicNarrationException implements Exception {
  const N3PublicNarrationException();
  @override
  String toString() => 'n3_public_narration_rejected';
}

void _need(bool value) {
  if (!value) throw const N3PublicNarrationException();
}

Map<String, dynamic> _object(Object? value, Set<String> keys) {
  _need(value is Map<String, dynamic>);
  final map = value as Map<String, dynamic>;
  _need(map.length == keys.length && map.keys.every(keys.contains));
  return map;
}

final class N3PublicNarrationSlot {
  N3PublicNarrationSlot._(this.endpoint, this.capability);
  final Uri endpoint;
  final String capability;
  @override
  String toString() => 'N3PublicNarrationSlot(redacted)';
}

final class N3PublicNarrationScope {
  N3PublicNarrationScope._(this.runId, this.attempt, this.slots);
  final String runId, attempt;
  final List<N3PublicNarrationSlot> slots;

  /// Only call after the existing native/root plan has been validated. No new
  /// root argument is accepted, and ordinary builds do not inspect config.
  static N3PublicNarrationScope? guard({
    required bool enabled,
    required bool debug,
    required bool windows,
    required bool validatedPlan,
    required String plannedScope,
    required String runId,
    required String attempt,
    required String? configuration,
  }) {
    if (!enabled) return null;
    try {
      _need(debug && windows && validatedPlan);
      _need(RegExp(r'^ui-[0-9a-f]{8}$').hasMatch(runId));
      _need(plannedScope == runId);
      _need(RegExp(r'^[0-9a-f]{32}$').hasMatch(attempt));
      _need(configuration != null && utf8.encode(configuration).length <= 8192);
      final config = _object(
        decodeAgentBridgeJson(utf8.encode(configuration!), maxBytes: 8192),
        {'schema', 'scope', 'attempt', 'slots'},
      );
      _need(config['schema'] == 'shiyu.n3.public-narration-owner.v1');
      _need(config['scope'] == runId && config['attempt'] == attempt);
      _need(config['slots'] is List && (config['slots'] as List).length == 2);
      final slots = <N3PublicNarrationSlot>[];
      for (final raw in config['slots'] as List) {
        final slot = _object(raw, {'endpoint', 'capability'});
        _need(slot['endpoint'] is String && slot['capability'] is String);
        final endpoint = Uri.parse(slot['endpoint'] as String);
        _need(endpoint.scheme == 'http' && endpoint.host == '127.0.0.1');
        _need(endpoint.hasPort && endpoint.port > 0 && endpoint.port <= 65535);
        _need(endpoint.path == '/run' && endpoint.userInfo.isEmpty);
        _need(!endpoint.hasQuery && !endpoint.hasFragment);
        _need(endpoint.toString() == slot['endpoint']);
        _need(RegExp(r'^[0-9a-f]{64}$').hasMatch(slot['capability'] as String));
        slots.add(
          N3PublicNarrationSlot._(endpoint, slot['capability'] as String),
        );
      }
      _need(slots[0].endpoint.port != slots[1].endpoint.port);
      _need(slots[0].capability != slots[1].capability);
      return N3PublicNarrationScope._(runId, attempt, List.unmodifiable(slots));
    } catch (_) {
      // Never leak malformed JSON, credentials or URI parser diagnostics.
      throw const N3PublicNarrationException();
    }
  }
}

NarrationVoiceConfig n3PublicVoice() => NarrationVoiceConfig(
  engineFamily: 'System.Speech',
  runtimeIdentity: 'system-speech-mvid:2f63ffdd-ea88-4c6d-b583-3e646fdeb5c4;reviewed-inproc-catalog',
  runtimeEvidenceSha256: n3PublicRuntimeSha,
  voiceId: 'TTS_MS_EN-US_ZIRA_11.0',
  voiceName: 'Microsoft Zira Desktop',
  helperBuildSha256: n3PublicHelperSha,
);

NarrationProcessingChoice n3PublicProcessing() => NarrationProcessingChoice(
  usePurpose: NarrationUsePurpose.originalSyntheticPrivateTest,
  networkPolicy: NarrationNetworkPolicy.unknownEnginePublicSampleOnly,
  rightsEvidence: 'Original fixed public synthetic literal; Windows host System.Speech file-only synthesis; engine network behavior Unknown; no private material.',
  disclosureId: 'n3-windows-public-unknown-network-v1',
);

/// Binds only immutable snapshots supplied by Core, never reconstructed epochs.
/// Broker independently enforces persistent one-shot admission across restarts.
final class N3PublicNarrationGate implements NarrationResourceGate {
  N3PublicNarrationGate(this.scope);
  final N3PublicNarrationScope scope;
  final List<NarrationSnapshot> _snapshots = [];
  final Set<int> _started = {};

  @override
  Future<void> requireAvailable({
    required NarrationSnapshot snapshot,
    required NarrationVoiceConfig voiceConfig,
    required NarrationProcessingChoice processingChoice,
  }) async {
    _need(snapshot.scope.ownerId == 'local-device-only');
    _need(
      snapshot.sourceTextSha256 ==
          sha256.convert(utf8.encode(n3PublicChinese)).toString(),
    );
    _need(snapshot.sentences.length == 1);
    _need(snapshot.sentences.single.english == n3PublicEnglish);
    _need(snapshot.sentences.single.translation == n3PublicChinese);
    _need(voiceConfig.voiceConfigSha256 == n3PublicVoice().voiceConfigSha256);
    _need(
      NarrationCodec.sha256Of(processingChoice) ==
          NarrationCodec.sha256Of(n3PublicProcessing()),
    );
    final existing = _snapshots.indexWhere(
      (s) => s.candidateId == snapshot.candidateId,
    );
    if (existing >= 0) {
      _need(!_started.contains(existing));
      _need(_snapshots[existing].snapshotSha256 == snapshot.snapshotSha256);
      return;
    }
    _need(_snapshots.length < 2);
    if (_snapshots.isNotEmpty) {
      _need(_snapshots.first.scope.scopeId == snapshot.scope.scopeId);
    }
    _snapshots.add(snapshot);
  }

  /// Synchronous one-shot barrier before any worker/network invocation.
  int claimRun(NarrationWorkerInput input) {
    final index = _snapshots.indexWhere(
      (s) => s.candidateId == input.candidateId,
    );
    _need(index >= 0 && !_started.contains(index));
    final expected = _snapshots[index];
    _need(
      input.scope.ownerId == expected.scope.ownerId &&
          input.scope.scopeId == expected.scope.scopeId,
    );
    _need(
      input.materialId == expected.materialId &&
          input.sourceVersionId == expected.sourceVersionId,
    );
    _need(input.sourceTextSha256 == expected.sourceTextSha256);
    _need(
      input.snapshotSha256 == expected.snapshotSha256 &&
          input.englishSha256 == expected.englishSha256,
    );
    _need(
      input.inputRevision == expected.inputRevision &&
          input.englishEpoch == expected.englishEpoch,
    );
    _need(
      input.englishSentences.length == 1 &&
          input.englishSentences.single == n3PublicEnglish,
    );
    _need(
      input.voiceConfig.voiceConfigSha256 == n3PublicVoice().voiceConfigSha256,
    );
    _need(
      NarrationCodec.sha256Of(input.processingChoice) ==
          NarrationCodec.sha256Of(n3PublicProcessing()),
    );
    _started.add(index);
    return index;
  }
}
