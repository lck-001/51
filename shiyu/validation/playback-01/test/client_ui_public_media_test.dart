import 'package:flutter_test/flutter_test.dart';
import 'package:client_shell/client_shell.dart';
import 'package:learning_playback/learning_playback.dart';
import 'package:playback_core/playback_core.dart';
import 'package:learning_core/learning_core.dart';
import 'package:shiyu_playback_probe/client_ui_public_media.dart';
import 'package:shiyu_playback_probe/client_ui_validation_root.dart';
import 'package:shiyu_playback_probe/client_ui_validation_session.dart';
import 'package:shiyu_playback_probe/client_ui_wire.dart';

import 'dart:convert';

import 'client_ui_n3_root_test.dart' show proofFor;
import 'client_ui_wire_root_test.dart' show fixtureArgs, FixtureUiSource;
import 'client_ui_validation_session_test.dart' show Owner, frame;

class MediaOwner extends Owner {
  MediaOwner(super.root);
  Map<String, Object?>? media;
  bool selected = false;
  @override
  Future<Map<String, Object?>> uiActualFacts() async => {
    ...await super.uiActualFacts(),
    'hasSelection': selected,
    if (media != null) 'publicMedia': media,
  };
}

Future<(ClientUiValidationSession, MediaOwner)> publicSession({
  bool public = true,
  bool initiallySelected = false,
}) async {
  final p = proofFor('.ui-runs-n3h');
  final old = fixtureArgs();
  final run = public ? 'ui-73b9a610' : old.runId;
  p['runPath'] = (p['runPath'] as String).replaceAll(old.runId, run);
  p['profilePath'] = (p['profilePath'] as String).replaceAll(old.runId, run);
  final intent = Map<String, Object?>.from(
    uiDecode(uiBase64(p['intentRawBase64'], 8192), limit: 8192, lf: true)
        as Map,
  );
  intent['runId'] = run;
  final intentRaw = uiBytes(intent, lf: true);
  final c = Map<String, Object?>.from(p['c0'] as Map)..['runId'] = run;
  c['rootScope'] = uiSha(
    uiBytes([
      'ordinary-empty-scope:1',
      p['ownerSid'],
      p['workspaceIdentity'],
      p['baseIdentity'],
      p['runIdentity'],
      p['profilePath'],
      old.attempt,
    ]),
  );
  final raw = uiBase64(p['nativeGateLineRawBase64'], 4096);
  final gate = Map<String, Object?>.from(
    uiDecode(
      raw.sublist(ascii.encode(uiPhasePrefix).length),
      limit: 4096,
      lf: true,
    ) as Map,
  );
  gate['context'] = c;
  gate['proof'] = {
    ...Map<String, Object?>.from(gate['proof'] as Map),
    'intentSha256': uiSha(intentRaw),
  };
  p['c0'] = c;
  p['intentRawBase64'] = base64Encode(intentRaw);
  p['nativeGateLineRawBase64'] = base64Encode([
    ...ascii.encode(uiPhasePrefix),
    ...uiBytes(gate, lf: true),
  ]);
  final source = FixtureUiSource(p);
  final plan = ClientUiRootPlan.decode(
    uiCanonical(p),
    ClientUiArguments(run, old.attempt, old.desktopNonce),
    c['appPid'] as int,
  );
  final owner = MediaOwner(plan.profilePath)..selected = initiallySelected;
  final session = ClientUiValidationSession(
    plan,
    source,
    'isolates/main',
    phaseWriter: (_) async {},
  );
  await session.attachOwner(owner);
  await session.frame(frame, shellMounted: true, loading: false);
  return (session, owner);
}

PlaybackSnapshot observed({
  String item = 'narration-preview:fixture',
  int epoch = 4,
}) {
  final token = PlaybackToken(
    ownerId: 'local-device-only',
    itemId: item,
    itemRevision: 'revision',
    generation: 3,
    commandEpoch: epoch,
  );
  return PlaybackSnapshot(
    item: PlaybackItem(
      ownerId: token.ownerId,
      itemId: item,
      itemRevision: token.itemRevision,
      kind: MediaKind.audio,
    ),
    token: token,
    intent: PlaybackIntent.paused,
    actual: PlaybackActual.paused,
    pauseCauses: {},
    resources: {},
    requiresFreshPlay: false,
    foreground: true,
    position: const Duration(milliseconds: 650),
    duration: const Duration(milliseconds: 2755),
    rate: 1,
    capabilities: const PlaybackCapabilities(),
    pendingSeek: null,
    error: null,
    hostReady: true,
    captureEpoch: 0,
    seekPositionApplied: true,
    seekFrameReady: true,
  );
}

const idleFormal = LearningPlaybackSnapshot(
  phase: LearningPlaybackPhase.idle,
  checkpointRevision: 0,
  checkpointRestored: false,
);

void main() {
  test('preview evidence reports observed position without claiming a formal version', () {
    final s = observed();
    final facts = publicMediaSnapshot(
      playback: s,
      preview: NarrationPreviewView(
        phase: NarrationPreviewPhase.ready,
        candidateId: 'a' * 32,
        snapshot: s,
      ),
      formal: idleFormal,
      reported: const ClientPlaybackView(),
      hasNativeSource: true,
    );
    expect(facts['schema'], 'shiyu.n3.public-media.v1');
    expect(facts['activeKind'], 'preview');
    expect(facts['positionMs'], 650);
    expect(facts['durationMs'], 2755);
    expect(facts['intent'], 'paused');
    expect(facts['actual'], 'paused');
    expect(facts['formalVersionId'], isNull);
    expect(facts['reportedLearningVersionId'], isNull);
    expect(facts['activePreviewCandidateId'], 'a' * 32);
    expect((facts['token'] as Map)['commandEpoch'], 4);
    expect(() => validatePublicMedia(facts), returnsNormally);
  });
  test(
    'public scoped status includes closed media without granting mutation',
    () async {
      final (session, owner) = await publicSession();
      final s = observed();
      final media = publicMediaSnapshot(
        playback: s,
        preview: NarrationPreviewView(
          phase: NarrationPreviewPhase.ready,
          candidateId: 'a' * 32,
          snapshot: s,
        ),
        formal: idleFormal,
        reported: const ClientPlaybackView(),
        hasNativeSource: true,
      );
      owner.media = media;
      final result = await session.handle('ext.shiyu.validation.status', {
        'contextHash': session.contextHash!,
        'seq': '1',
        'phase': 'observe',
      });
      expect(
        (result['facts'] as Map)['publicMedia'],
        const bool.fromEnvironment('SHIYU_N3_PUBLIC_NARRATION_ONLY')
            ? media
            : isNull,
      );
      expect(owner.closes, 0);
    },
  );
  test('formal and reported version are bound to current media rather than preview', () {
    final version = 'b' * 32;
    final s = observed(item: version);
    final formal = LearningPlaybackSnapshot(
      phase: LearningPlaybackPhase.ready,
      checkpointRevision: 1,
      checkpointRestored: true,
      token: s.token,
      binding: LearningBinding(
        ownerId: s.ownerId,
        materialId: 'c' * 32,
        materialVersionId: 'd' * 32,
        learningVersionId: version,
        mediaVersionId: s.itemRevision,
      ),
    );
    final facts = publicMediaSnapshot(
      playback: s,
      preview: const NarrationPreviewView(),
      formal: formal,
      reported: ClientPlaybackView(learningVersionId: version, snapshot: s),
      hasNativeSource: true,
    );
    expect(facts['activeKind'], 'formal');
    expect(facts['formalVersionId'], version);
    expect(facts['reportedLearningVersionId'], version);
    expect(facts['activePreviewCandidateId'], isNull);
    expect(facts['actual'], 'paused');
  });
  test('stale preview and reported tokens cannot identify a new source', () {
    final old = observed(), now = observed(item: 'narration-preview:next');
    final facts = publicMediaSnapshot(
      playback: now,
      preview: NarrationPreviewView(
        phase: NarrationPreviewPhase.ready,
        candidateId: 'a' * 32,
        snapshot: old,
      ),
      formal: idleFormal,
      reported: ClientPlaybackView(learningVersionId: 'b' * 32, snapshot: old),
      hasNativeSource: true,
    );
    expect(facts['activeKind'], 'unknown');
    expect(facts['activePreviewCandidateId'], isNull);
    expect(facts['reportedLearningVersionId'], isNull);
  });
  test(
    'closed media wire rejects extra fields raw paths and invalid observations',
    () {
      final facts = publicMediaSnapshot(
        playback: observed(),
        preview: const NarrationPreviewView(),
        formal: idleFormal,
        reported: const ClientPlaybackView(),
        hasNativeSource: false,
      );
      expect(facts['activeKind'], 'none');
      for (final bad in [
        {...facts, 'path': r'C:\private\clip.wav'},
        {...facts, 'durationMs': -1},
        {...facts, 'positionMs': 0.5},
        {...facts, 'actual': 'acknowledged'},
        {...facts, 'pendingSeek': 'false'},
        {
          ...facts,
          'token': {...facts['token'] as Map, 'path': 'secret'},
        },
        {
          ...facts,
          'token': {...facts['token'] as Map, 'itemId': r'C:\private'},
        },
      ]) {
        expect(() => validatePublicMedia(bad), throwsA(isA<FormatException>()));
      }
    },
  );
  test('media scope is closed to exact debug Windows public run and base', () {
    bool allowed({
      bool enabled = true,
      bool debug = true,
      bool windows = true,
      String planned = 'ui-73b9a610',
      String run = 'ui-73b9a610',
      String base = r'C:\workspace\.ui-runs-n3h',
    }) => publicMediaScopeMatches(
      enabled: enabled,
      debug: debug,
      windows: windows,
      plannedScope: planned,
      runId: run,
      basePath: base,
    );
    expect(allowed(), true);
    expect(allowed(enabled: false), false);
    expect(allowed(debug: false), false);
    expect(allowed(windows: false), false);
    expect(allowed(planned: 'ui-00000000', run: 'ui-00000000'), false);
    expect(allowed(run: 'ui-00000000'), false);
    expect(allowed(base: r'C:\workspace\.ui-runs-n3g'), false);
    expect(allowed(base: r'C:\workspace\.ui-runs-n3h-extra'), false);
  });
  test(
    'legacy status stays unchanged even if owner offers media facts',
    () async {
      final (session, owner) = await publicSession(public: false);
      owner.media = {'unexpected': 'ignored outside public domain'};
      final r = await session.handle('ext.shiyu.validation.status', {
        'contextHash': session.contextHash!,
        'seq': '1',
        'phase': 'observe',
      });
      expect((r['facts'] as Map).containsKey('publicMedia'), false);
      expect(owner.closes, 0);
    },
  );
  test(
    'initial empty frame restriction remains even in public media scope',
    () async {
      await expectLater(
        publicSession(initiallySelected: true),
        throwsA(anything),
      );
    },
  );
  test('public status cannot accept a playback mutation parameter', () async {
    final (session, owner) = await publicSession();
    await expectLater(
      session.handle('ext.shiyu.validation.status', {
        'contextHash': session.contextHash!,
        'seq': '1',
        'phase': 'observe',
        'play': 'true',
      }),
      throwsA(anything),
    );
    expect(session.phase, 'failed');
    expect(owner.closes, 0);
  });
}
