import 'dart:convert';
import 'dart:io';

import 'package:learning_core/learning_core.dart' show LearningSentenceInput;
import 'package:learning_core/narration_contracts.dart';

import 'support.dart';

final Map<String, NarrationPayloadKind> purposes = {
  'shiyu.english-snapshot.v1': NarrationPayloadKind.snapshot,
  'shiyu.narration.voice-config.v1': NarrationPayloadKind.voiceConfig,
  'shiyu.narration.processing-choice.v1': NarrationPayloadKind.processingChoice,
  'shiyu.narration.prepare-payload.v1': NarrationPayloadKind.prepare,
  'shiyu.narration.result.v1': NarrationPayloadKind.result,
  'shiyu.narration.confirm.v1': NarrationPayloadKind.confirm,
  'shiyu.narration.snapshot.v1': NarrationPayloadKind.snapshotOperationKey,
  'shiyu.narration.audio.v1': NarrationPayloadKind.audioOperationKey,
  'shiyu.narration.confirm-text-only.v1':
      NarrationPayloadKind.textOnlyConfirmation,
};

String hex(List<int> bytes) =>
    bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
void rejects(void Function() body, String message) {
  try {
    body();
  } on NarrationException {
    return;
  }
  throw StateError(message);
}

List<Object?> copy(List<Object?> value) =>
    List<Object?>.of(jsonDecode(jsonEncode(value)) as List);
NarrationPayloadKind kindFor(List<Object?> value) =>
    purposes[value.first] ?? NarrationPayloadKind.english;

Future<void> main() async {
  final cases = Cases();
  final fixture = jsonDecode(
    await File.fromUri(
      Platform.script.resolve('fixtures/narration_codec_vectors.json'),
    ).readAsString(),
  ) as Map<String, dynamic>;
  final vectors = List<Map<String, dynamic>>.from(fixture['vectors'] as List);
  expectThat(vectors.length == 26, 'all original reviewed vectors retained');
  for (final vector in vectors) {
    await cases.run('reviewed vector ${vector['label']}', () async {
      final payload = List<Object?>.of(vector['payload'] as List);
      final kind = kindFor(payload);
      final typed = NarrationCodec.decode(kind, payload);
      final encoded = NarrationCodec.encode(typed);
      expectThat(
        utf8.decode(encoded) == vector['utf8Text'],
        'canonical UTF-8 text',
      );
      expectThat(hex(encoded) == vector['byteHex'], 'canonical bytes');
      expectThat(
        NarrationCodec.sha256Of(typed) == vector['sha256'],
        'reviewed SHA',
      );
      final strict = NarrationCodec.decodeBytes(kind, encoded);
      expectThat(
        NarrationCodec.sha256Of(strict) == vector['sha256'],
        'same public seam strict roundtrip',
      );
    });
  }
  final byLabel = {
    for (final vector in vectors) vector['label'] as String: vector,
  };
  final voice = List<Object?>.of(byLabel['voice-config']!['payload'] as List);
  final prepare = List<Object?>.of(byLabel['prepare']!['payload'] as List);
  await cases.run('negative integers only in fixed rate slot', () async {
    for (final raw in fixture['rejectedFieldCases'] as List) {
      final field = (raw as Map)['field'];
      final payload = copy(field == 'prepare.inputRevision' ? prepare : voice);
      final kind = field == 'prepare.inputRevision'
          ? NarrationPayloadKind.prepare
          : NarrationPayloadKind.voiceConfig;
      payload[field == 'voiceConfig.rate'
              ? 9
              : field == 'voiceConfig.volume'
              ? 10
              : 7] =
          raw['value'];
      rejects(
        () => NarrationCodec.decode(kind, payload),
        'rejected field $field',
      );
    }
    final muted = copy(voice)..[10] = 0;
    rejects(
      () => NarrationCodec.decode(NarrationPayloadKind.voiceConfig, muted),
      'zero-volume synthesis is not usable narration',
    );
    for (final field in [5, 8, 11, 12]) {
      final result = copy(
        List<Object?>.of(byLabel['result']!['payload'] as List),
      );
      result[field] = -1;
      rejects(
        () => NarrationCodec.decode(NarrationPayloadKind.result, result),
        'negative result field',
      );
    }
  });
  await cases.run(
    'reject noncanonical integer tokens without losing lexical data',
    () async {
      final text = byLabel['voice-config']!['utf8Text'] as String;
      const needle = '"plainText",0,100';
      expectThat(text.contains(needle), 'actual rate token seam');
      for (final token in fixture['rejectedIntegerTokens'] as List) {
        final raw = text.replaceFirst(needle, '"plainText",$token,100');
        rejects(
          () => NarrationCodec.decodeBytes(
            NarrationPayloadKind.voiceConfig,
            utf8.encode(raw),
          ),
          'noncanonical rate $token',
        );
      }
      for (final bad in [true, 1.0, '1', null]) {
        final a = copy(voice)..[9] = bad;
        rejects(
          () => NarrationCodec.decode(NarrationPayloadKind.voiceConfig, a),
          'no numeric coercion',
        );
      }
      final wrongType = copy(voice)..[12] = 16000.0;
      rejects(
        () =>
            NarrationCodec.decode(NarrationPayloadKind.voiceConfig, wrongType),
        'fixed format integers are strongly typed',
      );
    },
  );
  await cases.run('fixed purpose and closed shapes', () async {
    for (final bad in [
      null,
      {},
      [],
      ['unknown'],
      [...voice, 'extra'],
    ]) {
      rejects(
        () => NarrationCodec.decode(NarrationPayloadKind.voiceConfig, bad),
        'closed payload shape',
      );
    }
    final wrong = copy(voice)..[0] = 'shiyu.narration.voice-config.v2';
    rejects(
      () => NarrationCodec.decode(NarrationPayloadKind.voiceConfig, wrong),
      'purpose cannot be self-selected',
    );
    final ssml = copy(voice)..[8] = 'SSML';
    rejects(
      () => NarrationCodec.decode(NarrationPayloadKind.voiceConfig, ssml),
      'plain string only',
    );
    final durationGuess = copy(voice)..[17] = 'uniform-guessed-timings';
    rejects(
      () => NarrationCodec.decode(
        NarrationPayloadKind.voiceConfig,
        durationGuess,
      ),
      'fixed timing semantics',
    );
  });
  await cases.run(
    'canonical Unicode escapes and normalization remain distinct',
    () async {
      final text = '"\\\b\t\n\f\r\u0000中文😀';
      final value = NarrationEnglishText([text]);
      final encoded = NarrationCodec.encode(value);
      expectThat(
        utf8.decode(encoded) == '["\\\"\\\\\\b\\t\\n\\f\\r\\u0000中文😀"]',
        'exact escapes and UTF-8',
      );
      expectThat(
        (NarrationCodec.decodeBytes(
              NarrationPayloadKind.english,
              encoded,
            ) as NarrationEnglishText).english.single ==
            text,
        'Unicode no replacement',
      );
      expectThat(
        NarrationCodec.sha256Of(NarrationEnglishText(['é'])) !=
            NarrationCodec.sha256Of(NarrationEnglishText(['e\u0301'])),
        'no normalization',
      );
      for (final invalid in [
        String.fromCharCode(0xd800),
        String.fromCharCode(0xdc00),
        'a${String.fromCharCode(0xd800)}b',
      ]) {
        rejects(() => NarrationEnglishText([invalid]), 'unpaired UTF16');
      }
      for (final bytes in <List<int>>[
        [0xc0, 0xaf],
        [0xff],
        [0xed, 0xa0, 0x80],
        [0xef, 0xbb, 0xbf, ...utf8.encode('["Hello."]')],
      ]) {
        rejects(
          () => NarrationCodec.decodeBytes(NarrationPayloadKind.english, bytes),
          'invalid/noncanonical UTF8',
        );
      }
      for (final text in [
        ' ["Hello."]',
        '["\\u0048ello."]',
        '["\\ud800"]',
        '["\\udc00"]',
      ]) {
        rejects(
          () => NarrationCodec.decodeBytes(
            NarrationPayloadKind.english,
            utf8.encode(text),
          ),
          'noncanonical/unpaired escaped Unicode',
        );
      }
    },
  );
  await cases.run(
    'snapshots are immutable and English hash is derived',
    () async {
      final lines = [
        const LearningSentenceInput(english: 'Hello.', translation: '你好。'),
      ];
      final snapshot = NarrationSnapshot(
        scope: NarrationScope(scopeId: 'scope-test', ownerId: 'owner-test'),
        materialId: 'material-1',
        sourceVersionId: 'source-1',
        sourceTextSha256: fixture['evidence']['sourceSha256'] as String,
        candidateId: 'candidate-1',
        inputRevision: 3,
        englishEpoch: 1,
        sentences: lines,
      );
      final before = snapshot.snapshotSha256;
      lines.clear();
      expectThat(
        snapshot.sentences.length == 1 && snapshot.snapshotSha256 == before,
        'external mutation cannot alter snapshot',
      );
      var immutable = false;
      try {
        snapshot.sentences.clear();
      } on UnsupportedError {
        immutable = true;
      }
      expectThat(immutable, 'returned list immutable');
      final bad = copy(
        List<Object?>.of(byLabel['snapshot']!['payload'] as List),
      );
      bad[10] = '0' * 64;
      rejects(
        () => NarrationCodec.decode(NarrationPayloadKind.snapshot, bad),
        'English hash is not a declaration',
      );
    },
  );
  await cases.run(
    'result framing and anchors are actual contiguous frames',
    () async {
      final result = List<Object?>.of(byLabel['result']!['payload'] as List);
      for (final index in [11, 12]) {
        final a = copy(result);
        a[index] = (a[index] as int) + 1;
        rejects(
          () => NarrationCodec.decode(NarrationPayloadKind.result, a),
          'actual PCM/WAV frame relation',
        );
      }
      for (final timing in [
        [0, 1, 16000],
        [0, 0, 15999],
        [1, 0, 16000],
      ]) {
        final a = copy(result);
        a[14] = [timing];
        rejects(
          () => NarrationCodec.decode(NarrationPayloadKind.result, a),
          'no gaps guessed ends or index changes',
        );
      }
      final overflow = copy(result);
      overflow[11] = 42;
      overflow[12] = 0x7fffffffffffffff;
      overflow[14] = [
        [0, 0, 0x7fffffffffffffff],
      ];
      rejects(
        () => NarrationCodec.decode(NarrationPayloadKind.result, overflow),
        'frame quota checked before integer multiplication can wrap',
      );
      final range = NarrationFrameRange(index: 0, startFrame: 0, endFrame: 1);
      expectThat(
        range.startMsFloor == 0 && range.endMsFloor == 0,
        'frame floor no rounding',
      );
    },
  );
  final additional = jsonDecode(
    await File.fromUri(
      Platform.script.resolve('fixtures/narration_n1_additional_vectors.json'),
    ).readAsString(),
  ) as Map;
  for (final raw in additional['vectors'] as List) {
    final vector = raw as Map;
    await cases.run('N1 added ${vector['label']}', () async {
      final kind = NarrationPayloadKind.values.byName(vector['kind'] as String);
      final value = NarrationCodec.decode(kind, vector['payload']);
      expectThat(
        hex(NarrationCodec.encode(value)) == vector['byteHex'] &&
            NarrationCodec.sha256Of(value) == vector['sha256'],
        'independent N1 vector',
      );
    });
  }
  await cases.run(
    'Unknown-network is distinct declared policy, not offline permission',
    () async {
      final normal = NarrationCodec.decode(
        NarrationPayloadKind.prepare,
        prepare,
      ) as NarrationPreparePayload;
      final unknown = copy(prepare);
      (unknown[12] as List)[5] = 'engine-network-unknown-public-sample-only';
      final other = NarrationCodec.decode(
        NarrationPayloadKind.prepare,
        unknown,
      );
      expectThat(
        NarrationCodec.sha256Of(normal) != NarrationCodec.sha256Of(other),
        'same request index cannot reuse different processing choice payload',
      );
      (unknown[12] as List)[7] = 'owner-authorized-private-learning';
      rejects(
        () => NarrationCodec.decode(NarrationPayloadKind.prepare, unknown),
        'public disclosure cannot authorize private learning',
      );
    },
  );
  await cases.run('Unavailable is a typed pre-admission rejection', () async {
    final snapshot = NarrationCodec.decode(
      NarrationPayloadKind.snapshot,
      byLabel['snapshot']!['payload'],
    ) as NarrationSnapshot;
    final config = NarrationCodec.decode(
      NarrationPayloadKind.voiceConfig,
      voice,
    ) as NarrationVoiceConfig;
    final choice = NarrationCodec.decode(
      NarrationPayloadKind.processingChoice,
      byLabel['processing-choice']!['payload'],
    ) as NarrationProcessingChoice;
    var rejected = false;
    try {
      await const UnavailableNarrationResourceGate().requireAvailable(
        snapshot: snapshot,
        voiceConfig: config,
        processingChoice: choice,
      );
    } on NarrationException catch (error) {
      rejected = error.code == NarrationErrorCode.resourceUnavailable;
    }
    expectThat(
      rejected,
      'no fake operation/receipt from an unavailable adapter',
    );
    final view = NarrationOperationView(
      operationId: 'op-test',
      revision: 1,
      state: NarrationOperationState.preparing,
      currentlyApplicable: false,
      historicalReceipt: const NarrationReceipt(
        requestId: 'req-1',
        payloadDigest: 'declaration-only',
        accepted: true,
      ),
    );
    expectThat(
      !view.snapshotReady &&
          !view.activeConsent &&
          !view.currentlyApplicable &&
          view.historicalReceipt!.accepted,
      'intent ACK does not imply snapshot/consent/ready',
    );
  });
  cases.finish();
}
