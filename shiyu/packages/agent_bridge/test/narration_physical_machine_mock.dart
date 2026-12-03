// Memory-only port. No Directory/File/FFI/DLL/process/platform APIs are called.
import 'dart:typed_data';

import 'package:learning_core/learning_core.dart';
import 'package:agent_bridge/src/narration_physical_authority_machine.dart';

void check(bool ok, String why) {
  if (!ok) throw StateError(why);
}

int negatives = 0;
Future<void> denied(Future<void> action) async {
  var bad = false;
  try {
    await action;
  } catch (_) {
    bad = true;
  }
  check(bad, 'negative refused');
  negatives++;
}

final class Handle {
  Uint8List data = Uint8List(0);
  bool closed = false, marked = false;
}

final class Scope implements NarrationRestrictedRecovery {
  @override
  bool operator ==(Object other) => other is Scope;
  @override
  int get hashCode => 0;
  @override
  dynamic noSuchMethod(Invocation i) =>
      throw StateError('no fake Core execution');
}

final class Port implements RecoveryPhysicalNativePort {
  @override
  String learningRoot = r'C:\scratch-only\learning';
  @override
  String holdPath =
      r'C:\scratch-only\learning\partition\learning.recovery.hold';
  @override
  String trustedOwnerId = 'synthetic-owner';
  @override
  String expectedOwnerSid = 'S-1-5-21-100-200-300-1001';
  @override
  bool hasUnknownNativeState = false;
  String? fault;
  bool present = false, rootHeld = true, shortWrite = false;
  int closes = 0, dispositions = 0, auxCloses = 0;
  RecoveryPhysicalIdentity id = const RecoveryPhysicalIdentity(1, 2, 3);
  String? wrongPath, wrongOwner, wrongAcl;
  int links = 1, attributes = 0x80;
  final events = <String>[];
  final Map<Object, Object> accepted = Map<Object, Object>.identity();
  final handle = Handle();
  void call(String name) {
    events.add(name);
    if (fault == name) {
      hasUnknownNativeState = true;
      throw StateError('synthetic unknown $name');
    }
  }

  @override
  Future<void> verifyRoot(String binding) async {
    call('root');
    check(rootHeld && binding == 'a' * 64, 'root/context');
  }

  @override
  Object createNew() {
    call('create');
    check(!present, 'CREATE_NEW no overwrite');
    present = true;
    return handle;
  }

  @override
  RecoveryPhysicalFacts facts(Object h) {
    call('facts');
    check(identical(h, handle) && !handle.closed, 'original handle');
    return RecoveryPhysicalFacts(
      id: id,
      path: wrongPath ?? holdPath,
      attributes: attributes,
      links: links,
      length: handle.data.length,
      ownerSid: wrongOwner ?? expectedOwnerSid,
      dacl: wrongAcl ?? 'D:P(A;;FA;;;$expectedOwnerSid)(A;;FA;;;SY)',
    );
  }

  @override
  int write(Object h, Uint8List bytes) {
    call('write');
    handle.data = Uint8List.fromList(bytes);
    return shortWrite ? bytes.length - 1 : bytes.length;
  }

  @override
  void flush(Object h) => call('flush');
  @override
  Uint8List read(Object h, int bound) {
    call('read');
    check(identical(h, handle) && bound == 257, 'same-handle bounded read');
    return Uint8List.fromList(handle.data);
  }

  @override
  void posixDelete(Object h) {
    call('disposition');
    check(identical(h, handle), 'delete original');
    handle.marked = true;
    dispositions++;
  }

  @override
  void close(Object h) {
    call('close');
    check(identical(h, handle) && !handle.closed, 'close original once');
    handle.closed = true;
    closes++;
    if (handle.marked) present = false;
  }

  @override
  void retireAuxiliaryPins() {
    call('aux');
    auxCloses++;
  }

  @override
  bool acceptsCoreClose(
    NarrationRestrictedRecovery s,
    NarrationRestrictedRecoveryClose receipt,
  ) => identical(accepted[s], receipt);
}

Uint8List get payload => Uint8List.fromList(
  '{"schema":1,"reason":"authority_unavailable"}'.codeUnits,
);
NarrationPhysicalAuthorityMachine machine(Port p) =>
    NarrationPhysicalAuthorityMachine(port: p, ownerBindingSha256: 'a' * 64);
Future<void> main() async {
  check(
    RecoveryNativeContract.createAccess == 0xC0030000 &&
        RecoveryNativeContract.share == 0 &&
        RecoveryNativeContract.createNew == 1 &&
        RecoveryNativeContract.dispositionClass == 21 &&
        RecoveryNativeContract.dispositionFlags == 3,
    'fixed production Win32 contract',
  );
  final p = Port(),
      a = machine(Port()); // Explicitly memory only, not a Windows factory.
  final actual = machine(p), s1 = Scope(), s2 = Scope();
  actual.retainRecovery(s1);
  actual.retainRecovery(s2);
  var blocked = false;
  try {
    actual.prepareRootRelease();
  } catch (_) {
    blocked = true;
  }
  check(blocked && p.rootHeld, 'registered scope blocks G1 before native work');
  final c1 = NarrationRestrictedRecoveryClose(
        holdReleaseConfirmed: true,
        durableCommit: true,
      ),
      c2 = NarrationRestrictedRecoveryClose(
        holdReleaseConfirmed: true,
        durableCommit: true,
      );
  check(
    !FileLearningStore.isRestrictedRecoveryCloseCurrent(s1, c1),
    'production Core rejects public/fake close receipt',
  );
  p.accepted[s1] = c1;
  actual.acknowledgeClosed(s1, c1);
  check(
    !actual.rootReleaseReady,
    'equal but distinct scopes cannot borrow one acknowledgement',
  );
  p.accepted[s2] = c2;
  actual.acknowledgeClosed(s2, c2);
  final hold = await actual.createDerivedHold(path: p.holdPath, bytes: payload);
  await hold.verifyOriginal(expectedSha256: recoveryHash(payload));
  check(!actual.rootReleaseReady, 'open pin keeps G1');
  await hold.removeOriginal();
  await hold.closeKnown();
  check(
    !p.present && p.dispositions == 1 && p.closes == 1,
    'handle disposition + original known close unlink exactly once',
  );
  actual.prepareRootRelease();
  check(
    p.auxCloses == 1 && actual.rootReleaseReady,
    'aux pin closes before root may release',
  );
  p.rootHeld = false;
  for (final phase in [
    'create',
    'facts',
    'write',
    'flush',
    'read',
    'disposition',
    'close',
    'aux',
  ]) {
    final x = Port(), m = machine(Port());
    final owner = machine(x);
    NarrationOwnedRecoveryHold? h;
    if (['disposition', 'close', 'aux'].contains(phase))
      h = await owner.createDerivedHold(path: x.holdPath, bytes: payload);
    x.fault = phase;
    if (phase == 'aux') {
      await h!.removeOriginal();
      await denied(Future.sync(owner.prepareRootRelease));
    } else if (phase == 'disposition') {
      await denied(h!.removeOriginal());
    } else if (phase == 'close') {
      await denied(h!.removeOriginal());
      check(
        x.dispositions == 1,
        'close unknown does not negate prior disposition',
      );
    } else {
      await denied(
        owner.createDerivedHold(path: x.holdPath, bytes: payload).then((_) {}),
      );
    }
    check(
      !owner.rootReleaseReady && x.rootHeld,
      'unknown $phase keeps original owner/G1',
    );
    final before = x.events.length;
    if (h != null && phase != 'aux') await denied(h.closeKnown());
    check(x.events.length == before, 'unknown is not retried');
  }
  for (final mutation in [
    'identity',
    'path',
    'owner',
    'acl',
    'links',
    'reparse',
    'directory',
    'short-write',
    'changed-bytes',
  ]) {
    final x = Port();
    if (mutation == 'path') x.wrongPath = r'C:\foreign\hold';
    if (mutation == 'owner') x.wrongOwner = 'S-1-5-21-9';
    if (mutation == 'acl') x.wrongAcl = 'D:P(A;;FA;;;WD)';
    if (mutation == 'links') x.links = 2;
    if (mutation == 'reparse') x.attributes = 0x480;
    if (mutation == 'directory') x.attributes = 0x10;
    if (mutation == 'short-write') x.shortWrite = true;
    final owner = machine(x);
    if (mutation == 'identity' || mutation == 'changed-bytes') {
      final h = await owner.createDerivedHold(path: x.holdPath, bytes: payload);
      if (mutation == 'identity')
        x.id = const RecoveryPhysicalIdentity(1, 2, 9);
      else {
        x.handle.data = Uint8List.fromList([1]);
      }
      await denied(h.verifyOriginal(expectedSha256: recoveryHash(payload)));
    } else {
      await denied(
        owner.createDerivedHold(path: x.holdPath, bytes: payload).then((_) {}),
      );
    }
    check(
      !owner.rootReleaseReady && x.dispositions == 0 && x.rootHeld,
      'mutation never authorizes unlink/release',
    );
  }
  for (final bad in [
    'D:PAI(A;OI;FA;;;S-1-5-21-100-200-300-1001)(A;OICI;FA;;;SY)',
    'D:P(D;;FA;;;SY)(A;;FA;;;S-1-5-21-100-200-300-1001)',
    'D:P(A;;FR;;;S-1-5-21-100-200-300-1001)(A;;FA;;;SY)',
  ]) {
    await denied(
      Future.sync(
        () => verifyRecoveryAcl(
          'S-1-5-21-100-200-300-1001',
          bad,
          'S-1-5-21-100-200-300-1001',
          directory: true,
          protected: true,
        ),
      ),
    );
  }
  final order = <String>[];
  await closeRecoveryRootPinsBeforeG1(
    [() => order.add('pin1'), () => order.add('pin2')],
    () async {
      order.add('G1');
    },
  );
  check(order.join(',') == 'pin1,pin2,G1', 'production root close order');
  await denied(
    closeRecoveryRootPinsBeforeG1(
      [
        () {
          order.add('unknown');
          throw StateError('close unknown');
        },
      ],
      () async {
        order.add('BAD-G1');
      },
    ),
  );
  check(
    !order.contains('BAD-G1'),
    'unknown original root pin never unlocks G1',
  );
  final unused = machine(Port()), scope = Object();
  unused.retainRecovery(scope);
  unused.withdrawUnenteredRecovery(scope);
  unused.prepareRootRelease();
  final activated = machine(Port()), scope2 = Object();
  activated.retainRecovery(scope2);
  await activated.verifyExclusiveG1(
    learningRoot: r'C:\scratch-only\learning',
    ownerId: 'synthetic-owner',
  );
  await denied(Future.sync(() => activated.withdrawUnenteredRecovery(scope2)));
  print(
    'PASS $negatives memory-only physical-machine refusal checks; same production implementation; zero OS/FFI calls',
  );
}
