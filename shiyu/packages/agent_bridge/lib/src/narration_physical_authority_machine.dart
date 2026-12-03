/// Production state machine. This internal module has no OS/file API; the
/// public Windows lease factory supplies its private native port. Mock ports
/// are test-only and are not exported or selectable by that factory/config.
import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:learning_core/learning_core.dart';

String recoveryHash(List<int> bytes) => sha256.convert(bytes).toString();
String recoveryPathKey(String path) =>
    path.replaceAll('/', '\\').replaceAll(RegExp(r'\\+$'), '').toLowerCase();

abstract final class RecoveryNativeContract {
  static const createAccess = 0xC0030000,
      share = 0,
      createNew = 1,
      openFlags = 0x00200080;
  static const dispositionClass = 21,
      dispositionFlags = 3,
      dispositionBytes = 4;
}

final class RecoveryPhysicalIdentity {
  const RecoveryPhysicalIdentity(this.volume, this.high, this.low);
  final int volume, high, low;
  bool same(RecoveryPhysicalIdentity other) =>
      volume == other.volume && high == other.high && low == other.low;
}

final class RecoveryPhysicalFacts {
  const RecoveryPhysicalFacts({
    required this.id,
    required this.path,
    required this.attributes,
    required this.links,
    required this.length,
    required this.ownerSid,
    required this.dacl,
  });
  final RecoveryPhysicalIdentity id;
  final String path, ownerSid, dacl;
  final int attributes, links, length;
}

abstract interface class RecoveryPhysicalNativePort {
  String get learningRoot;
  String get holdPath;
  String get trustedOwnerId;
  String get expectedOwnerSid;
  bool get hasUnknownNativeState;
  Future<void> verifyRoot(String ownerBindingSha256);
  Object createNew(); // Exact CREATE_NEW + original READ/WRITE/DELETE handle.
  RecoveryPhysicalFacts facts(Object handle);
  int write(Object handle, Uint8List bytes);
  void flush(Object handle);
  Uint8List read(Object handle, int bound);
  void posixDelete(Object handle); // FileDispositionInfoEx DELETE|POSIX.
  void close(Object handle);
  void retireAuxiliaryPins();
  bool acceptsCoreClose(
    NarrationRestrictedRecovery recovery,
    NarrationRestrictedRecoveryClose receipt,
  );
}

void verifyRecoveryAcl(
  String owner,
  String dacl,
  String expected, {
  required bool directory,
  required bool protected,
}) {
  if (owner != expected || !dacl.startsWith('D:'))
    throw StateError('recovery-owner-acl');
  final acl = dacl.substring(2), first = acl.indexOf('(');
  if (first < 0) throw StateError('recovery-private-dacl');
  final control = acl.substring(0, first);
  if (control
          .replaceAll('P', '')
          .replaceAll('AI', '')
          .replaceAll('AR', '')
          .isNotEmpty ||
      (protected && !control.contains('P')))
    throw StateError('recovery-dacl-control');
  final aces = RegExp(r'\(([^()]*)\)').allMatches(acl).toList();
  if (aces.isEmpty ||
      aces.map((m) => m.group(0)).join() != acl.substring(first))
    throw StateError('recovery-dacl-shape');
  final trustees = <String>{};
  for (final ace in aces) {
    final f = ace.group(1)!.split(';');
    if (f.length != 6 ||
        f[0] != 'A' ||
        f[3].isNotEmpty ||
        f[4].isNotEmpty ||
        !{'FA', 'GA', '0x1f01ff'}.contains(f[2]))
      throw StateError('recovery-dacl-ace');
    final sid = f[5] == 'SY' ? 'S-1-5-18' : f[5];
    if (sid != expected && sid != 'S-1-5-18')
      throw StateError('recovery-dacl-foreign-principal');
    final flags = <String>{};
    if (f[1].length.isOdd) throw StateError('recovery-dacl-flags');
    for (var i = 0; i < f[1].length; i += 2) {
      final token = f[1].substring(i, i + 2);
      if (!{'OI', 'CI', 'ID'}.contains(token) || !flags.add(token))
        throw StateError('recovery-dacl-flags');
    }
    if (directory && (!flags.contains('OI') || !flags.contains('CI')))
      throw StateError('recovery-dacl-propagation');
    trustees.add(sid);
  }
  if (!trustees.contains(expected) || !trustees.contains('S-1-5-18'))
    throw StateError('recovery-dacl-incomplete');
}

final class NarrationPhysicalAuthorityMachine
    implements
        NarrationRestrictedRecoveryAuthority,
        NarrationRecoveryCloseObserver {
  NarrationPhysicalAuthorityMachine({
    required RecoveryPhysicalNativePort port,
    required this.ownerBindingSha256,
  }) : _port = port {
    if (!RegExp(r'^[a-f0-9]{64}$').hasMatch(ownerBindingSha256))
      throw ArgumentError('binding');
  }
  final RecoveryPhysicalNativePort _port;
  @override
  final String ownerBindingSha256;
  final Set<Object> _scopes = Set<Object>.identity();
  final Set<Object> _closedScopes = Set<Object>.identity();
  final List<_PhysicalHold> _holds = [];
  final List<AsyncError> _errors = [];
  bool _faulted = false,
      _retireEntered = false,
      _retired = false,
      _activated = false;
  @override
  void retainRecovery(Object scope) {
    if (_retireEntered) throw StateError('authority-retired');
    _scopes.add(scope);
  }

  @override
  void acknowledgeClosed(
    NarrationRestrictedRecovery recovery,
    NarrationRestrictedRecoveryClose receipt,
  ) {
    if (!_scopes.contains(recovery) ||
        !_port.acceptsCoreClose(recovery, receipt))
      throw StateError('wrong-core-close-receipt');
    _closedScopes.add(recovery);
  }

  /// Cancel a reservation only BEFORE this authority entered ANY verification
  /// or native work. It can never erase an active/unknown recovery scope.
  void withdrawUnenteredRecovery(Object scope) {
    if (_activated ||
        _retireEntered ||
        _holds.isNotEmpty ||
        !_scopes.remove(scope))
      throw StateError('only-unentered-scope-withdrawal');
  }

  @override
  Future<void> verifyExclusiveG1({
    required String learningRoot,
    required String ownerId,
  }) async {
    if (_faulted ||
        _retireEntered ||
        _port.hasUnknownNativeState ||
        recoveryPathKey(learningRoot) != recoveryPathKey(_port.learningRoot) ||
        ownerId != _port.trustedOwnerId)
      throw StateError('recovery-current-root');
    _activated = true;
    try {
      await _port.verifyRoot(ownerBindingSha256);
    } catch (e, s) {
      _faulted = true;
      _errors.add(AsyncError(e, s));
      rethrow;
    }
  }

  @override
  Future<NarrationOwnedRecoveryHold> createDerivedHold({
    required String path,
    required Uint8List bytes,
  }) async {
    await verifyExclusiveG1(
      learningRoot: _port.learningRoot,
      ownerId: _port.trustedOwnerId,
    );
    if (recoveryPathKey(path) != recoveryPathKey(_port.holdPath) ||
        utf8.decode(bytes) != '{"schema":1,"reason":"authority_unavailable"}')
      throw StateError('closed-derived-hold-create');
    Object handle;
    try {
      handle = _port.createNew();
    } catch (e, s) {
      _faulted = true;
      _errors.add(AsyncError(e, s));
      rethrow;
    }
    final held = _PhysicalHold(this, handle, Uint8List.fromList(bytes));
    _holds.add(held); // Before next native work.
    try {
      final initial = _port.facts(handle);
      held._id = initial.id;
      held._checkFacts(initial, expectedLength: 0);
      if (_port.write(handle, bytes) != bytes.length)
        throw StateError('partial-original-write');
      _port.flush(handle);
      await held.verifyOriginal(expectedSha256: recoveryHash(bytes));
      return held;
    } catch (e, s) {
      held._unknown = true;
      _errors.add(AsyncError(e, s));
      rethrow;
    }
  }

  bool get rootReleaseReady =>
      !_faulted &&
      !_port.hasUnknownNativeState &&
      _holds.every((h) => h._closed && !h._unknown) &&
      _scopes.every(_closedScopes.contains);
  void prepareRootRelease() {
    if (_retired) return;
    if (!rootReleaseReady || _retireEntered)
      throw StateError('recovery-pin-or-scope-unknown-keeps-G1');
    _retireEntered = true;
    try {
      _port.retireAuxiliaryPins();
      _retired = true;
    } catch (e, s) {
      _faulted = true;
      _errors.add(AsyncError(e, s));
      rethrow;
    }
  }
}

final class _PhysicalHold implements NarrationOwnedRecoveryHold {
  _PhysicalHold(this._owner, this._handle, this._bytes);
  final NarrationPhysicalAuthorityMachine _owner;
  final Object _handle;
  final Uint8List _bytes;
  RecoveryPhysicalIdentity? _id;
  bool _busy = false,
      _unknown = false,
      _deleteEntered = false,
      _closeEntered = false,
      _closed = false,
      _unlinkKnown = false;
  void _checkFacts(RecoveryPhysicalFacts f, {required int expectedLength}) {
    if (_id == null ||
        !_id!.same(f.id) ||
        recoveryPathKey(f.path) != recoveryPathKey(_owner._port.holdPath) ||
        f.attributes & (0x400 | 0x10) != 0 ||
        f.links != 1 ||
        f.length != expectedLength)
      throw StateError('original-file-identity-kind-link-size');
    verifyRecoveryAcl(
      f.ownerSid,
      f.dacl,
      _owner._port.expectedOwnerSid,
      directory: false,
      protected: true,
    );
  }

  Future<void> _verify(String sha) async {
    if (_unknown || _closed || _deleteEntered || sha != recoveryHash(_bytes))
      throw StateError('original-pin-not-readable');
    await _owner.verifyExclusiveG1(
      learningRoot: _owner._port.learningRoot,
      ownerId: _owner._port.trustedOwnerId,
    );
    _checkFacts(_owner._port.facts(_handle), expectedLength: _bytes.length);
    if (recoveryHash(_owner._port.read(_handle, 257)) != sha)
      throw StateError('original-handle-bytes-mismatch');
  }

  Future<void> _exclusive(Future<void> Function() body) async {
    if (_busy || _unknown) throw StateError('original-pin-busy-or-unknown');
    _busy = true;
    try {
      await body();
    } catch (e, s) {
      _unknown = true;
      _owner._errors.add(AsyncError(e, s));
      rethrow;
    } finally {
      _busy = false;
    }
  }

  @override
  Future<void> verifyOriginal({required String expectedSha256}) =>
      _exclusive(() => _verify(expectedSha256));
  @override
  Future<void> removeOriginal() => _exclusive(() async {
    await _verify(recoveryHash(_bytes));
    _deleteEntered = true;
    _owner._port.posixDelete(_handle); // No path-based delete or exists probe.
    _closeEntered = true;
    _owner._port.close(_handle);
    _closed = true;
    // POSIX disposition + successful close of THIS delete handle is unlink
    // proof. Unsupported filesystems/errors never fall back to path deletion.
    _unlinkKnown = true;
  });
  @override
  Future<void> closeKnown() async {
    if (_closed && !_unknown)
      return; // Original successful acknowledgement, no second close.
    await _exclusive(() async {
      if (_closeEntered || _deleteEntered)
        throw StateError('uncertain-close-never-retried');
      _closeEntered = true;
      _owner._port.close(_handle);
      _closed = true;
    });
  }
}

/// Same implementation used by WindowsPrivateAppRootLease.close and mock tests.
Future<void> closeRecoveryRootPinsBeforeG1(
  Iterable<void Function()> closes,
  Future<void> Function() releaseG1,
) async {
  Object? first;
  StackTrace? firstStack;
  for (final close in closes) {
    try {
      close();
    } catch (e, s) {
      first ??= e;
      firstStack ??= s;
    }
  }
  if (first != null) Error.throwWithStackTrace(first, firstStack!);
  await releaseG1();
}
