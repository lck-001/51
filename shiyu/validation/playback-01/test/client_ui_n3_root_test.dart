import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:shiyu_playback_probe/client_ui_validation_root.dart';
import 'package:shiyu_playback_probe/client_ui_wire.dart';

import 'client_ui_wire_root_test.dart'
    show FixtureUiSource, fixtureArgs, vector;

/// Pure shared-wire fixture, not a real profile or an OS identity assertion.
Map<String, Object?> proofFor(String leaf, {String? baseOverride}) {
  final proof = vector('nativeReadonlyProof');
  final base = baseOverride ?? '${proof['workspacePath']}\\$leaf';
  proof['basePath'] = base;
  proof['runPath'] = '$base\\${fixtureArgs().runId}';
  proof['profilePath'] = "${proof['runPath']}\\profile";
  final anchor = Map<String, Object?>.from(
    uiDecode(uiBase64(proof['anchorRawBase64'], 2048), limit: 2048, lf: true)
        as Map,
  );
  anchor['basePath'] = base;
  final anchorBytes = uiBytes(anchor, lf: true);
  final intent = Map<String, Object?>.from(
    uiDecode(uiBase64(proof['intentRawBase64'], 8192), limit: 8192, lf: true)
        as Map,
  );
  intent['anchorSha256'] = uiSha(anchorBytes);
  final intentBytes = uiBytes(intent, lf: true);
  final context = Map<String, Object?>.from(proof['c0'] as Map);
  context['rootScope'] = uiSha(
    uiBytes([
      'ordinary-empty-scope:1',
      proof['ownerSid'],
      proof['workspaceIdentity'],
      proof['baseIdentity'],
      proof['runIdentity'],
      proof['profilePath'],
      fixtureArgs().attempt,
    ]),
  );
  proof['c0'] = context;
  final raw = uiBase64(proof['nativeGateLineRawBase64'], 4096);
  final phase = Map<String, Object?>.from(
    uiDecode(
      raw.sublist(ascii.encode(uiPhasePrefix).length),
      limit: 4096,
      lf: true,
    ) as Map,
  );
  phase['context'] = context;
  final gate = Map<String, Object?>.from(phase['proof'] as Map);
  gate['intentSha256'] = uiSha(intentBytes);
  phase['proof'] = gate;
  proof['anchorRawBase64'] = base64Encode(anchorBytes);
  proof['intentRawBase64'] = base64Encode(intentBytes);
  proof['nativeGateLineRawBase64'] = base64Encode([
    ...ascii.encode(uiPhasePrefix),
    ...uiBytes(phase, lf: true),
  ]);
  return proof;
}

void main() {
  test(
    'old and new fixed validation bases pass the same complete guard',
    () async {
      for (final leaf in [
        '.ui-runs',
        '.ui-runs-n3',
        '.ui-runs-n3b',
        '.ui-runs-n3c',
        '.ui-runs-n3d',
        '.ui-runs-n3e',
        '.ui-runs-n3f',
        '.ui-runs-n3g',
        '.ui-runs-n3h',
      ]) {
        final source = FixtureUiSource(proofFor(leaf));
        final plan = await ClientUiRootPlan.guard(
          fixtureArgs(),
          source,
          ownPid: vector('c0')['appPid'] as int,
        );
        expect(plan.basePath, endsWith('\\$leaf'));
        expect(source.proofCalls, 2);
        expect(plan.profilePath, endsWith('\\${fixtureArgs().runId}\\profile'));
      }
    },
  );
  test(
    'similar names and wrong parent reject despite internally coherent hashes',
    () async {
      for (final proof in [
        proofFor('.ui-runs-x'),
        proofFor('.ui-runs-n30'),
        proofFor('.ui-runs-n3-extra'),
        proofFor('.ui-runs-n3b-extra'),
        proofFor('.ui-runs-n3c-extra'),
        proofFor('.ui-runs-n3d-extra'),
        proofFor('.ui-runs-n3e-extra'),
        proofFor('.ui-runs-n3f-extra'),
        proofFor('.ui-runs-n3g-extra'),
        proofFor('.ui-runs-n3h-extra'),
        proofFor('.ui-runs-n3i'),
        proofFor(
          '.ui-runs-n3',
          baseOverride: r'C:\other-workspace\.ui-runs-n3',
        ),
      ]) {
        var resources = 0;
        await expectLater(
          ClientUiRootPlan.guard(
            fixtureArgs(),
            FixtureUiSource(proof),
            ownPid: vector('c0')['appPid'] as int,
          ).then((_) => resources++),
          throwsFormatException,
        );
        expect(resources, 0);
      }
    },
  );
  test(
    'new fixed base does not permit profile reentry cwd or privacy mismatch',
    () async {
      for (final kind in ['profile', 'cwd', 'privacy', 'owner', 'anchor']) {
        final proof = proofFor('.ui-runs-n3');
        if (kind == 'privacy') {
          proof['private'] = false;
        }
        if (kind == 'owner') {
          proof['ownerSid'] = 'S-1-5-21-9-9-9-1001';
        }
        if (kind == 'anchor') {
          proof['anchorRawBase64'] = base64Encode(
            uiBytes(vector('anchor'), lf: true),
          );
        }
        final source = FixtureUiSource(proof);
        if (kind == 'profile') {
          source.fresh = false;
        }
        if (kind == 'cwd') {
          source.same = false;
        }
        var resources = 0;
        await expectLater(
          ClientUiRootPlan.guard(
            fixtureArgs(),
            source,
            ownPid: vector('c0')['appPid'] as int,
          ).then((_) => resources++),
          throwsFormatException,
        );
        expect(resources, 0);
      }
    },
  );
  test(
    'new fixed base still requires the actual non-input private Desktop proof',
    () async {
      final proof = proofFor('.ui-runs-n3');
      final raw = uiBase64(proof['nativeGateLineRawBase64'], 4096);
      final phase = Map<String, Object?>.from(
        uiDecode(
          raw.sublist(ascii.encode(uiPhasePrefix).length),
          limit: 4096,
          lf: true,
        ) as Map,
      );
      final gate = Map<String, Object?>.from(phase['proof'] as Map);
      gate['desktopName'] = 'Default';
      phase['proof'] = gate;
      proof['nativeGateLineRawBase64'] = base64Encode([
        ...ascii.encode(uiPhasePrefix),
        ...uiBytes(phase, lf: true),
      ]);
      await expectLater(
        ClientUiRootPlan.guard(
          fixtureArgs(),
          FixtureUiSource(proof),
          ownPid: vector('c0')['appPid'] as int,
        ),
        throwsFormatException,
      );
    },
  );
}
