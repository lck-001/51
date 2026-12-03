part of 'windows_private_app_root.dart';

/// Must come from the current trusted Root integration, never a JSON boolean.
/// No public/default implementation or environment fallback is supplied here.
abstract interface class WindowsNarrationRecoveryInstallation {
  String get ownerBindingSha256;
  String get trustedOwnerId;
  String get expectedOwnerSid;
  String get sourceManifestSha256;
  List<int> get expectedDataRootIdentity; // volume / index high / index low
  Future<void> verifyForHeldLease(WindowsPrivateAppRootLease lease);
}

extension WindowsNarrationRecoveryFactory on WindowsPrivateAppRootLease {
  /// Captured original identity only. This is not an installation review or
  /// live permission; scratch may bind a newly-created empty root to itself.
  List<int> currentDataRootIdentityForOwner() {
    if (_closed || _closing != null || !rootLock.isHeld) _unsafe();
    return List<int>.unmodifiable([
      _root.identity.volume,
      _root.identity.high,
      _root.identity.low,
    ]);
  }

  Future<NarrationRestrictedRecoveryAuthority>
  attachNarrationRecoveryAuthority({
    required WindowsNarrationRecoveryInstallation installation,
  }) async {
    if (_closed ||
        _closing != null ||
        !rootLock.isHeld ||
        !RegExp(r'^[a-f0-9]{64}$').hasMatch(installation.ownerBindingSha256) ||
        !RegExp(r'^[a-f0-9]{64}$')
            .hasMatch(installation.sourceManifestSha256) ||
        !RegExp(r'^S-1-[0-9]+(?:-[0-9]+)+$')
            .hasMatch(installation.expectedOwnerSid) ||
        installation.expectedOwnerSid == 'S-1-5-18' ||
        installation.trustedOwnerId.isEmpty)
      _unsafe();
    final ids = List<int>.unmodifiable(installation.expectedDataRootIdentity);
    if (ids.length != 3 || ids.any((v) => v < 0 || v > 0xffffffff)) _unsafe();
    // The only production factory hard-wires this private native port. No
    // callable accepts a mock port, platform selector or synthetic authority.
    final port = _LeaseRecoveryNativePort(this, installation, ids);
    final machine = recovery.NarrationPhysicalAuthorityMachine(
      port: port,
      ownerBindingSha256: installation.ownerBindingSha256,
    );
    _recoveryAuthorities.add(
      machine,
    ); // Retain before first installation/native work.
    await installation.verifyForHeldLease(this);
    port.installationVerified = true;
    return machine;
  }
}

final class _RecoveryNativeHandle {
  _RecoveryNativeHandle(this.raw);
  final Pointer<Void> raw;
  bool closeEntered = false, closed = false;
}

final class _RecoveryNativeObservation {
  _RecoveryNativeObservation(this.api);
  final String api;
  bool entered = false, returned = false, success = false;
  Object? error;
  StackTrace? stack;
}

final class _LeaseRecoveryNativePort
    implements recovery.RecoveryPhysicalNativePort {
  _LeaseRecoveryNativePort(this.lease, this.review, this.expectedRootId);
  final WindowsPrivateAppRootLease lease;
  final WindowsNarrationRecoveryInstallation review;
  final List<int> expectedRootId;
  final List<_RecoveryNativeHandle> _handles = [];
  final List<Arena> _retainedArenas = [];
  final List<Pointer<Void>> _retainedLocalAllocations = [];
  final List<_RecoveryNativeObservation> observations = [];
  _RecoveryNativeHandle? _partition;
  bool _unknown = false, installationVerified = false, _auxCloseEntered = false;
  @override
  bool get hasUnknownNativeState =>
      _unknown ||
      _retainedArenas.isNotEmpty ||
      _retainedLocalAllocations.isNotEmpty;
  @override
  String get trustedOwnerId => review.trustedOwnerId;
  @override
  String get expectedOwnerSid => review.expectedOwnerSid;
  @override
  String get learningRoot => lease._pins['learning']!.path;
  String get _partitionPath => _join(
    learningRoot,
    recovery_hashes.sha256
        .convert(utf8.encode('learning-owner:$trustedOwnerId'))
        .toString(),
  );
  @override
  String get holdPath => _join(_partitionPath, 'learning.recovery.hold');

  // Lazy lookups: importing/compiling this bridge never loads a DLL.
  late final _read = _win.kernel
      .lookupFunction<
        Int32 Function(
          Pointer<Void>,
          Pointer<Void>,
          Uint32,
          Pointer<Uint32>,
          Pointer<Void>,
        ),
        int Function(
          Pointer<Void>,
          Pointer<Void>,
          int,
          Pointer<Uint32>,
          Pointer<Void>,
        )
      >('ReadFile');
  late final _write = _win.kernel
      .lookupFunction<
        Int32 Function(
          Pointer<Void>,
          Pointer<Void>,
          Uint32,
          Pointer<Uint32>,
          Pointer<Void>,
        ),
        int Function(
          Pointer<Void>,
          Pointer<Void>,
          int,
          Pointer<Uint32>,
          Pointer<Void>,
        )
      >('WriteFile');
  late final _flush = _win.kernel
      .lookupFunction<
        Int32 Function(Pointer<Void>),
        int Function(Pointer<Void>)
      >('FlushFileBuffers');
  late final _seek = _win.kernel
      .lookupFunction<
        Int32 Function(Pointer<Void>, Int64, Pointer<Int64>, Uint32),
        int Function(Pointer<Void>, int, Pointer<Int64>, int)
      >('SetFilePointerEx');
  late final _setInfo = _win.kernel
      .lookupFunction<
        Int32 Function(Pointer<Void>, Int32, Pointer<Void>, Uint32),
        int Function(Pointer<Void>, int, Pointer<Void>, int)
      >('SetFileInformationByHandle');
  late final _securityByHandle = _win.adv
      .lookupFunction<
        Uint32 Function(
          Pointer<Void>,
          Int32,
          Uint32,
          Pointer<Pointer<Void>>,
          Pointer<Pointer<Void>>,
          Pointer<Pointer<Void>>,
          Pointer<Pointer<Void>>,
          Pointer<Pointer<Void>>,
        ),
        int Function(
          Pointer<Void>,
          int,
          int,
          Pointer<Pointer<Void>>,
          Pointer<Pointer<Void>>,
          Pointer<Pointer<Void>>,
          Pointer<Pointer<Void>>,
          Pointer<Pointer<Void>>,
        )
      >('GetSecurityInfo');
  late final _sidText = _win.adv
      .lookupFunction<
        Int32 Function(Pointer<Void>, Pointer<Pointer<Utf16>>),
        int Function(Pointer<Void>, Pointer<Pointer<Utf16>>)
      >('ConvertSidToStringSidW');

  T _native<T>(String name, T Function() call, {bool Function(T)? succeeds}) {
    final o = _RecoveryNativeObservation(name);
    observations.add(o);
    try {
      o.entered = true;
      final value = call();
      o.returned = true;
      o.success = succeeds == null || succeeds(value);
      if (!o.success) throw StateError('owned-native-call-refused:$name');
      return value;
    } catch (e, s) {
      _unknown = true;
      o.error = e;
      o.stack = s;
      rethrow;
    }
  }

  T _buffers<T>(T Function(Arena) body) {
    final arena = Arena();
    try {
      final result = body(arena);
      arena.releaseAll();
      return result;
    } catch (_) {
      _unknown = true;
      _retainedArenas.add(arena);
      rethrow;
    }
  }

  void _localFree(Pointer<Void> pointer) {
    if (pointer == nullptr) return;
    _native<Pointer<Void>>(
      'LocalFree',
      () => _win.free(pointer),
      succeeds: (v) => v == nullptr,
    );
    _retainedLocalAllocations.remove(pointer);
  }

  _RecoveryNativeHandle _h(Object handle) {
    if (handle is! _RecoveryNativeHandle ||
        !_handles.contains(handle) ||
        handle.closed ||
        handle.closeEntered)
      _unsafe();
    return handle as _RecoveryNativeHandle;
  }

  Map<String, Object> _info(Pointer<Void> h) => _buffers((a) {
    final d = a<Uint32>(13);
    _native<int>(
      'GetFileInformationByHandle',
      () => _win.info(h, d),
      succeeds: (v) => v != 0,
    );
    final path = a<Uint16>(32768).cast<Utf16>();
    final n = _native<int>(
      'GetFinalPathNameByHandleW',
      () => _win.finalPath(h, path, 32768, 0),
      succeeds: (v) => v > 0 && v < 32768,
    );
    var canonical = path.toDartString(length: n);
    if (canonical.startsWith('\\\\?\\')) canonical = canonical.substring(4);
    if (!RegExp(r'^[A-Za-z]:\\').hasMatch(canonical)) _unsafe();
    return {
      'id': recovery.RecoveryPhysicalIdentity(d[7], d[11], d[12]),
      'path': canonical,
      'attributes': d[0],
      'links': d[10],
      'length': (d[8] << 32) | d[9],
    };
  });
  (String, String) _acl(Pointer<Void> h) => _buffers((a) {
    final owner = a<Pointer<Void>>(),
        dacl = a<Pointer<Void>>(),
        sd = a<Pointer<Void>>();
    _native<int>(
      'GetSecurityInfo',
      () => _securityByHandle(h, 1, 5, owner, nullptr, dacl, nullptr, sd),
      succeeds: (v) => v == 0,
    );
    if (sd.value == nullptr || owner.value == nullptr || dacl.value == nullptr)
      _unsafe();
    _retainedLocalAllocations.add(sd.value);
    final sid = a<Pointer<Utf16>>();
    _native<int>(
      'ConvertSidToStringSidW',
      () => _sidText(owner.value, sid),
      succeeds: (v) => v != 0,
    );
    if (sid.value == nullptr) _unsafe();
    _retainedLocalAllocations.add(sid.value.cast<Void>());
    final ownerText = sid.value.toDartString();
    final text = a<Pointer<Utf16>>();
    _native<int>(
      'ConvertSecurityDescriptorToStringSecurityDescriptorW',
      () => _win.toSddl(sd.value, 1, 4, text, nullptr),
      succeeds: (v) => v != 0,
    );
    if (text.value == nullptr) _unsafe();
    _retainedLocalAllocations.add(text.value.cast<Void>());
    final encoded = text.value.toDartString();
    _localFree(text.value.cast<Void>());
    _localFree(sid.value.cast<Void>());
    _localFree(sd.value);
    return (ownerText, encoded);
  });
  void _checkDirectory(
    Pointer<Void> h,
    _Identity expected,
    String path, {
    required bool protected,
  }) {
    final info = _info(h), id = info['id'] as recovery.RecoveryPhysicalIdentity;
    if (id.volume != expected.volume ||
        id.high != expected.high ||
        id.low != expected.low ||
        _key(info['path'] as String) != _key(path) ||
        (info['attributes'] as int) & (0x10 | 0x400) != 0x10)
      _unsafe();
    final acl = _acl(h);
    recovery.verifyRecoveryAcl(
      acl.$1,
      acl.$2,
      expectedOwnerSid,
      directory: true,
      protected: protected,
    );
  }

  @override
  Future<void> verifyRoot(String binding) async {
    if (!installationVerified ||
        _unknown ||
        lease._closed ||
        lease._closing != null ||
        !lease.rootLock.isHeld ||
        binding != review.ownerBindingSha256)
      _unsafe();
    await review.verifyForHeldLease(lease);
    final root = lease._root;
    if (root.closed ||
        lease._parent.closed ||
        lease._pins['learning']!.closed ||
        root.identity.volume != expectedRootId[0] ||
        root.identity.high != expectedRootId[1] ||
        root.identity.low != expectedRootId[2])
      _unsafe();
    // Existing original handles, not path reopen probes, anchor this lease.
    final parent = _info(lease._parent.handle),
        pid = parent['id'] as recovery.RecoveryPhysicalIdentity;
    if (pid.volume != lease._parent.identity.volume ||
        pid.high != lease._parent.identity.high ||
        pid.low != lease._parent.identity.low ||
        _key(parent['path'] as String) != _key(lease._parent.path))
      _unsafe();
    _checkDirectory(root.handle, root.identity, root.path, protected: true);
    final learning = lease._pins['learning']!;
    _checkDirectory(
      learning.handle,
      learning.identity,
      learning.path,
      protected: true,
    );
    if (_partition == null) {
      _buffers((a) {
        final handle = _native<Pointer<Void>>(
          'CreateFileW-partition-pin',
          () => _win.create(
            _partitionPath.toNativeUtf16(allocator: a),
            0x20081,
            3,
            nullptr,
            3,
            0x02200000,
            nullptr,
          ),
          succeeds: (v) => !_win.invalid(v),
        );
        final p = _RecoveryNativeHandle(handle);
        _handles.add(p);
        _partition = p;
      });
    }
    final info = _info(_partition!.raw);
    if (_key(info['path'] as String) != _key(_partitionPath) ||
        (info['attributes'] as int) & (0x10 | 0x400) != 0x10)
      _unsafe();
    final acl = _acl(_partition!.raw);
    recovery.verifyRecoveryAcl(
      acl.$1,
      acl.$2,
      expectedOwnerSid,
      directory: true,
      protected: false,
    );
  }

  @override
  Object createNew() => _buffers((a) {
    final sd = a<Pointer<Void>>();
    _native<int>(
      'ConvertStringSecurityDescriptorToSecurityDescriptorW',
      () => _win.fromSddl(
        'O:${expectedOwnerSid}D:P(A;OICI;FA;;;${expectedOwnerSid})(A;OICI;FA;;;SY)'
            .toNativeUtf16(allocator: a),
        1,
        sd,
        nullptr,
      ),
      succeeds: (v) => v != 0,
    );
    if (sd.value == nullptr) _unsafe();
    _retainedLocalAllocations.add(sd.value);
    final sa = a<_SecurityAttributes>();
    sa.ref.length = sizeOf<_SecurityAttributes>();
    sa.ref.descriptor = sd.value;
    sa.ref.inheritHandle = 0;
    final raw = _native<Pointer<Void>>(
      'CreateFileW-CREATE_NEW',
      () => _win.create(
        holdPath.toNativeUtf16(allocator: a),
        recovery.RecoveryNativeContract.createAccess,
        recovery.RecoveryNativeContract.share,
        sa,
        recovery.RecoveryNativeContract.createNew,
        recovery.RecoveryNativeContract.openFlags,
        nullptr,
      ),
      succeeds: (v) => !_win.invalid(v),
    );
    final h = _RecoveryNativeHandle(raw);
    _handles.add(h); // Before free or next API.
    _localFree(sd.value);
    return h;
  });
  @override
  recovery.RecoveryPhysicalFacts facts(Object handle) {
    final h = _h(handle), i = _info(h.raw), a = _acl(h.raw);
    return recovery.RecoveryPhysicalFacts(
      id: i['id'] as recovery.RecoveryPhysicalIdentity,
      path: i['path'] as String,
      attributes: i['attributes'] as int,
      links: i['links'] as int,
      length: i['length'] as int,
      ownerSid: a.$1,
      dacl: a.$2,
    );
  }

  @override
  int write(Object handle, Uint8List bytes) => _buffers((a) {
    final h = _h(handle);
    if (bytes.isEmpty || bytes.length > 256) _unsafe();
    final data = a<Uint8>(bytes.length), n = a<Uint32>();
    data.asTypedList(bytes.length).setAll(0, bytes);
    _native<int>(
      'WriteFile',
      () => _write(h.raw, data.cast<Void>(), bytes.length, n, nullptr),
      succeeds: (v) => v != 0,
    );
    return n.value;
  });
  @override
  void flush(Object handle) {
    final h = _h(handle);
    _native<int>(
      'FlushFileBuffers',
      () => _flush(h.raw),
      succeeds: (v) => v != 0,
    );
  }

  @override
  Uint8List read(Object handle, int bound) => _buffers((a) {
    final h = _h(handle);
    if (bound != 257) _unsafe();
    _native<int>(
      'SetFilePointerEx',
      () => _seek(h.raw, 0, nullptr, 0),
      succeeds: (v) => v != 0,
    );
    final data = a<Uint8>(bound), n = a<Uint32>();
    _native<int>(
      'ReadFile',
      () => _read(h.raw, data.cast<Void>(), bound, n, nullptr),
      succeeds: (v) => v != 0,
    );
    if (n.value > bound) _unsafe();
    return Uint8List.fromList(data.asTypedList(n.value));
  });
  @override
  void posixDelete(Object handle) => _buffers((a) {
    final h = _h(handle), flags = a<Uint32>();
    flags.value = recovery
        .RecoveryNativeContract
        .dispositionFlags; // DELETE | POSIX_SEMANTICS, no ON_CLOSE fallback.
    _native<int>(
      'SetFileInformationByHandle-FileDispositionInfoEx',
      () => _setInfo(
        h.raw,
        recovery.RecoveryNativeContract.dispositionClass,
        flags.cast<Void>(),
        recovery.RecoveryNativeContract.dispositionBytes,
      ),
      succeeds: (v) => v != 0,
    );
  });
  @override
  void close(Object handle) {
    final h = _h(handle);
    h.closeEntered = true;
    _native<int>(
      'CloseHandle-original',
      () => _win.close(h.raw),
      succeeds: (v) => v != 0,
    );
    h.closed = true;
  }

  @override
  void retireAuxiliaryPins() {
    if (_auxCloseEntered) _unsafe();
    _auxCloseEntered = true;
    if (_partition != null && !_partition!.closed) close(_partition!);
    if (hasUnknownNativeState) _unsafe();
  }

  @override
  bool acceptsCoreClose(
    NarrationRestrictedRecovery recovery,
    NarrationRestrictedRecoveryClose receipt,
  ) => FileLearningStore.isRestrictedRecoveryCloseCurrent(recovery, receipt);
}
