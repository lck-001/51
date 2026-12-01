import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart' as hashes;
import 'package:learning_core/learning_core.dart';
import 'package:playback_core/playback_core.dart';

import '../learning_playback.dart'
    show LearningPlaybackErrorCode, LearningPlaybackException;
import 'file_playable_cache.dart' show PlayableCachePathGuard;

/// A private preview identity, never a LearningVersion or formal checkpoint.
final class PreparedNarrationPreview {
  PreparedNarrationPreview({
    required this.item,
    required this.permit,
    required this.audioSha256,
    required this.frameCount,
    required Iterable<NarrationFrameRange> timings,
  }) : timings = List<NarrationFrameRange>.unmodifiable(timings);
  final PlaybackItem item;
  final NarrationPreviewPermit permit;
  final String audioSha256;
  final int frameCount;
  final List<NarrationFrameRange> timings;
}

final class _PreviewEntry {
  _PreviewEntry(this.prepared, this.file, this.byteLength);
  final PreparedNarrationPreview prepared;
  final File file;
  final int byteLength;
  bool revoked = false;
}

/// Owner-only cache for Store-minted preview permits. No player or business
/// records are created here. Retire before the final drain; files are retained
/// because an already-open player may still own their read handles.
final class NarrationPreviewCache {
  NarrationPreviewCache({
    required Directory root,
    required FileLearningStore learning,
    this.pathGuard,
  }) : _root = root.absolute,
       _learning = learning;

  static const _prefix = 'narration-preview:';
  static const maxActivePreviews = 64;
  final Directory _root;
  final FileLearningStore _learning;
  final PlayableCachePathGuard? pathGuard;
  final Random _random = Random.secure();
  final Map<String, _PreviewEntry> _registry = {};
  Future<void> _tail = Future<void>.value();
  AsyncError? _failure;
  bool _retired = false;

  /// Claim the entire namespace, including malformed/unknown IDs. Routers must
  /// never fall back to formal learning media when a preview lookup is rejected.
  static bool isPreviewItem(PlaybackItem item) =>
      item.itemId.startsWith(_prefix);

  bool _same(PlaybackItem a, PlaybackItem b) =>
      a.ownerId == b.ownerId &&
      a.itemId == b.itemId &&
      a.itemRevision == b.itemRevision &&
      a.kind == b.kind;

  void _check([_PreviewEntry? entry]) {
    if (_retired || entry?.revoked == true) {
      throw const LearningPlaybackException(LearningPlaybackErrorCode.closed);
    }
  }

  bool _controlError(Object error) =>
      error is LearningPlaybackException &&
          {
            LearningPlaybackErrorCode.closed,
            LearningPlaybackErrorCode.bindingMismatch,
            LearningPlaybackErrorCode.notReady,
          }.contains(error.code) ||
      error is LearningStoreException &&
          {
            LearningErrorCode.closed,
            LearningErrorCode.revisionConflict,
            LearningErrorCode.invalidState,
          }.contains(error.code);

  Future<T> _run<T>(Future<T> Function() body, {_PreviewEntry? entry}) {
    if (_retired)
      return Future.error(
        const LearningPlaybackException(LearningPlaybackErrorCode.closed),
      );
    final result = Completer<T>();
    // Register the writer/resolver synchronously, before its first await.
    _tail = _tail.then((_) async {
      try {
        _check(entry);
        final value = await body();
        _check(entry);
        result.complete(value);
      } catch (error, stack) {
        if (!_controlError(error)) _failure ??= AsyncError(error, stack);
        result.completeError(error, stack);
      }
    });
    return result.future;
  }

  Future<void> _guard(FileSystemEntity path, [_PreviewEntry? entry]) async {
    _check(entry);
    await pathGuard?.call(path);
    _check(entry);
    // A Windows 8.3 alias can legitimately resolve to another spelling. Reject
    // actual link components instead of treating spelling inequality as proof
    // of redirection. The owning lease guard supplies its stronger native check.
    FileSystemEntity component = path.absolute;
    while (true) {
      final type = await FileSystemEntity.type(
        component.path,
        followLinks: false,
      );
      _check(entry);
      if (type == FileSystemEntityType.link ||
          type == FileSystemEntityType.notFound) {
        throw const LearningPlaybackException(
          LearningPlaybackErrorCode.cacheCorrupt,
        );
      }
      final parent = component.parent;
      if (parent.path == component.path) break;
      component = parent;
    }
  }

  Future<void> _directory(Directory dir) async {
    _check();
    final type = await FileSystemEntity.type(dir.path, followLinks: false);
    _check();
    if (type == FileSystemEntityType.notFound) {
      final parent = dir.parent;
      if (await FileSystemEntity.type(parent.path, followLinks: false) !=
          FileSystemEntityType.directory) {
        throw const LearningPlaybackException(
          LearningPlaybackErrorCode.cacheCorrupt,
        );
      }
      await _guard(parent);
      _check();
      await dir.create();
      _check();
    } else if (type != FileSystemEntityType.directory) {
      throw const LearningPlaybackException(
        LearningPlaybackErrorCode.cacheCorrupt,
      );
    }
    await _guard(dir);
  }

  Future<void> _current(
    NarrationPreviewPermit permit, [
    _PreviewEntry? entry,
  ]) async {
    _check(entry);
    final current = await _learning.isNarrationPreviewCurrent(permit);
    _check(entry);
    if (!current)
      throw const LearningPlaybackException(
        LearningPlaybackErrorCode.bindingMismatch,
      );
  }

  Future<void> _readback(
    File file,
    int length,
    String digest, [
    _PreviewEntry? entry,
  ]) async {
    _check(entry);
    if (await FileSystemEntity.type(file.path, followLinks: false) !=
        FileSystemEntityType.file) {
      throw const LearningPlaybackException(
        LearningPlaybackErrorCode.cacheCorrupt,
      );
    }
    await _guard(file, entry);
    final actualLength = await file.length();
    _check(entry);
    if (actualLength != length ||
        actualLength > NarrationContractLimits.maxAudioBytes) {
      throw const LearningPlaybackException(
        LearningPlaybackErrorCode.cacheCorrupt,
      );
    }
    final actual = await file.readAsBytes();
    _check(entry);
    if (actual.length != length ||
        hashes.sha256.convert(actual).toString() != digest) {
      throw const LearningPlaybackException(
        LearningPlaybackErrorCode.cacheCorrupt,
      );
    }
    await _guard(file, entry);
  }

  String _id() => List.generate(
    16,
    (_) => _random.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ).join();

  Future<PreparedNarrationPreview> prepare(
    NarrationPreviewPermit permit,
  ) => _run(() async {
    if (_registry.length >= maxActivePreviews) {
      throw const LearningPlaybackException(LearningPlaybackErrorCode.notReady);
    }
    final audio = await _learning.readNarrationPreview(permit);
    _check();
    await _current(permit);
    await _directory(_root);
    // Content-addressed private bytes may be reused only after current Core
    // permission and actual source readback. This is never generation evidence.
    final file = File('${_root.path}/${audio.audioSha256}.wav');
    final type = await FileSystemEntity.type(file.path, followLinks: false);
    _check();
    if (type == FileSystemEntityType.notFound) {
      await _guard(_root);
      _check();
      await file.create(exclusive: true);
      _check();
      await _guard(file);
      _check();
      await file.writeAsBytes(audio.wavBytes, flush: true);
      _check();
    } else if (type != FileSystemEntityType.file) {
      throw const LearningPlaybackException(
        LearningPlaybackErrorCode.cacheCorrupt,
      );
    }
    await _readback(file, audio.wavBytes.length, audio.audioSha256);
    await _current(permit);
    var id = _prefix + _id();
    while (_registry.containsKey(id)) {
      id = _prefix + _id();
    }
    final item = PlaybackItem(
      ownerId: _learning.trustedOwnerId,
      itemId: id,
      itemRevision: permit.resultDigest,
      kind: MediaKind.audio,
    );
    final prepared = PreparedNarrationPreview(
      item: item,
      permit: permit,
      audioSha256: audio.audioSha256,
      frameCount: audio.frameCount,
      timings: audio.timings,
    );
    _registry[id] = _PreviewEntry(prepared, file, audio.wavBytes.length);
    return prepared;
  });

  _PreviewEntry _lookup(PlaybackItem item) {
    if (item.ownerId != _learning.trustedOwnerId) {
      throw const LearningPlaybackException(
        LearningPlaybackErrorCode.ownerMismatch,
      );
    }
    final entry = _registry[item.itemId];
    if (!RegExp(r'^narration-preview:[0-9a-f]{32}$').hasMatch(item.itemId) ||
        !RegExp(r'^[0-9a-f]{64}$').hasMatch(item.itemRevision) ||
        item.kind != MediaKind.audio ||
        entry == null ||
        !_same(item, entry.prepared.item)) {
      throw const LearningPlaybackException(
        LearningPlaybackErrorCode.bindingMismatch,
      );
    }
    return entry;
  }

  Future<Uri> resolveForEngine(PlaybackItem item) {
    _check();
    final entry = _lookup(item);
    return _run(() async {
      _check(entry);
      await _current(entry.prepared.permit, entry);
      final audio = await _learning.readNarrationPreview(entry.prepared.permit);
      _check(entry);
      if (audio.audioSha256 != entry.prepared.audioSha256 ||
          audio.wavBytes.length != entry.byteLength) {
        throw const LearningPlaybackException(
          LearningPlaybackErrorCode.cacheCorrupt,
        );
      }
      await _readback(
        entry.file,
        entry.byteLength,
        entry.prepared.audioSha256,
        entry,
      );
      await _current(entry.prepared.permit, entry);
      return entry.file.uri;
    }, entry: entry);
  }

  void revoke(PlaybackItem item) {
    final entry = _registry[item.itemId];
    if (entry != null && _same(item, entry.prepared.item)) {
      entry.revoked = true;
      _registry.remove(item.itemId);
    }
  }

  void retire() {
    _retired = true;
    for (final entry in _registry.values) {
      entry.revoked = true;
    }
  }

  Future<void> drain() async {
    Future<void> observed;
    do {
      observed = _tail;
      await observed;
    } while (!identical(observed, _tail));
    final error = _failure;
    if (error != null) Error.throwWithStackTrace(error.error, error.stackTrace);
  }
}
