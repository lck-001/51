import 'dart:async';

import 'package:learning_core/learning_core.dart';
import 'package:playback_core/playback_core.dart';

import '../learning_playback.dart';

final class _CheckpointWriteWork {
  _CheckpointWriteWork(this.store, this.generation, this.session, this.token);
  final LearningStore store;
  final int generation;
  final LearningPlaybackSession session;
  final PlaybackToken token;
  Future<ProgressCheckpoint>? future;
  ProgressCheckpoint? checkpoint;
  AsyncError? failure;
}

final class _ClosingCheckpointCapture {
  _ClosingCheckpointCapture({required this.store, required this.generation,
    required this.session, required this.token, required this.sentenceId,
    required this.position, required this.knownRevision});
  final LearningStore store;
  final int generation;
  final LearningPlaybackSession session;
  final PlaybackToken token;
  final String sentenceId;
  final Duration position;
  final int knownRevision;
}

final class LearningPlaybackCoordinator {
  LearningPlaybackCoordinator({
    required LearningStore learning,
    required Playback playback,
    required FilePlayableCache mediaCache,
    this.readinessTimeout = const Duration(seconds: 5),
  }) : _learning = learning,
       _playback = playback,
       _cache = mediaCache {
    if (learning.trustedOwnerId != mediaCache.trustedOwnerId ||
        readinessTimeout <= Duration.zero) {
      throw const LearningPlaybackException(
        LearningPlaybackErrorCode.invalidInput,
      );
    }
    _subscription = _playback.snapshots.listen(
      _onSnapshot,
      onError: (Object _) {
        _saveBlocked = true;
        _error = 'playback_stream_failed';
        _emit();
      },
    );
  }
  final LearningStore _learning;
  final Playback _playback;
  final FilePlayableCache _cache;
  final Duration readinessTimeout;
  final _changes = StreamController<LearningPlaybackSnapshot>.broadcast(
    sync: true,
  );
  final _wake = StreamController<void>.broadcast(sync: true);
  late StreamSubscription<PlaybackSnapshot> _subscription;
  LearningPlaybackSession? _session;
  LearningVersion? _version;
  PlaybackToken? _token;
  LearningPlaybackPhase _phase = LearningPlaybackPhase.idle;
  String? _error;
  int _generation = 0, _manual = 0, _revision = 0, _lastEpoch = 0;
  bool _closed = false,
      _saving = false,
      _restored = false,
      _saveBlocked = false;
  bool _protectCheckpoint = false;
  PlaybackToken? _manualSeekToken;
  int? _savedMs;
  String? _savedSentence;
  Future<void> _saveTail = Future<void>.value();
  _CheckpointWriteWork? _checkpointWrite, _closingWrite;
  // Successful completed work is discarded. Every owned physical write
  // failure remains sticky for final close, including superseded sessions.
  final _checkpointWriteFailures = <_CheckpointWriteWork>[];
  List<AsyncError>? _closeErrors;
  Future<void>? _closeFuture;
  /// Immutable snapshot of the original close failures, retaining their
  /// original objects/stacks. An empty list is not close-success authority;
  /// callers still await the exact original close future.
  List<AsyncError> get closeFailures =>
      List<AsyncError>.unmodifiable(_closeErrors ?? const <AsyncError>[]);
  LearningPlaybackSnapshot get current => LearningPlaybackSnapshot(
    phase: _phase,
    checkpointRevision: _revision,
    checkpointRestored: _restored,
    binding: _session?.binding,
    token: _token,
    error: _error,
  );
  Stream<LearningPlaybackSnapshot> get snapshots => _changes.stream;
  bool _own(int generation) => !_closed && _generation == generation;
  void _emit() {
    if (!_changes.isClosed) _changes.add(current);
  }

  void _signal() {
    if (!_wake.isClosed) _wake.add(null);
  }

  bool _matches(PlaybackSnapshot s) {
    final session = _session, token = _token, item = s.item;
    return session != null &&
        token != null &&
        item != null &&
        s.token.sameSession(token) &&
        item.ownerId == session.binding.ownerId &&
        item.itemId == session.item.itemId &&
        item.itemRevision == session.item.itemRevision &&
        item.kind == MediaKind.audio;
  }

  bool _loaded(PlaybackSnapshot s) {
    final duration = _version?.media?.durationMs;
    return _matches(s) &&
        s.engineAvailable &&
        s.error == null &&
        s.duration != null &&
        s.duration! > Duration.zero &&
        duration != null &&
        (s.duration!.inMilliseconds - duration).abs() <= 250 &&
        (s.actual == PlaybackActual.paused ||
            s.actual == PlaybackActual.playing ||
            s.actual == PlaybackActual.ended);
  }

  Future<bool> _wait(
    int generation,
    bool Function(PlaybackSnapshot) test, {
    bool Function()? abort,
    bool allowStopRecovery = false,
  }) async {
    final done = Completer<bool>();
    void check() {
      if (done.isCompleted) return;
      final s = _playback.current;
      if (!_own(generation) ||
          (abort?.call() ?? false) ||
          (_token != null && !s.token.sameSession(_token!)) ||
          (!allowStopRecovery &&
              (s.actual == PlaybackActual.failed || !s.engineAvailable))) {
        done.complete(false);
      } else if (test(s)) {
        done.complete(true);
      }
    }

    final snapshots = _playback.snapshots.listen(
      (_) => check(),
      onError: (Object _) {
        if (!done.isCompleted) done.complete(false);
      },
    );
    final wakes = _wake.stream.listen((_) => check());
    final timer = Timer(readinessTimeout, () {
      if (!done.isCompleted) done.complete(false);
    });
    check();
    try {
      return await done.future;
    } finally {
      timer.cancel();
      await snapshots.cancel();
      await wakes.cancel();
    }
  }

  LearningOpenResult _superseded() => const LearningOpenResult(
    LearningOpenStatus.superseded,
    reason: 'superseded',
  );
  Future<LearningOpenResult> open(
    String learningVersionId, {
    bool restorePosition = true,
  }) async {
    if (_closed)
      return const LearningOpenResult(
        LearningOpenStatus.rejected,
        reason: 'closed',
      );
    final generation = ++_generation, manual = _manual;
    _session = null;
    _version = null;
    _token = null;
    _revision = 0;
    _lastEpoch = 0;
    _saving = false;
    _restored = false;
    _saveBlocked = false;
    _protectCheckpoint = false;
    _savedMs = null;
    _savedSentence = null;
    _manualSeekToken = null;
    _error = null;
    _phase = LearningPlaybackPhase.preparing;
    _emit();
    _signal();
    try {
      final version = await _learning.readVersion(learningVersionId);
      if (!_own(generation)) return _superseded();
      if (version.state != LearningState.ready) {
        throw const LearningPlaybackException(
          LearningPlaybackErrorCode.notReady,
        );
      }
      final session = await _learning.openPlayback(learningVersionId);
      if (!_own(generation)) return _superseded();
      final prepared = await _cache.prepare(session.item);
      if (!_own(generation)) return _superseded();
      if (!prepared.binding.sameAs(session.binding)) {
        throw const LearningPlaybackException(
          LearningPlaybackErrorCode.bindingMismatch,
        );
      }
      final checkpoint = await _learning.restoreProgress(learningVersionId);
      if (!_own(generation)) return _superseded();
      if (checkpoint != null && !checkpoint.binding.sameAs(session.binding)) {
        throw const LearningPlaybackException(
          LearningPlaybackErrorCode.bindingMismatch,
        );
      }
      _session = session;
      _version = version;
      _revision = session.progressRevision;
      _savedMs = checkpoint?.position.inMilliseconds;
      _savedSentence = checkpoint?.sentenceId;
      _phase = LearningPlaybackPhase.opening;
      _emit();
      final accepted = await _playback.dispatch(Open(session.item));
      if (!_own(generation)) return _superseded();
      if (!accepted.accepted ||
          !_playback.current.token.sameSession(accepted.token)) {
        _phase = LearningPlaybackPhase.failed;
        _error = 'open_rejected';
        _emit();
        return LearningOpenResult(
          LearningOpenStatus.rejected,
          session: session,
          reason: _error,
        );
      }
      _token = accepted.token;
      _phase = LearningPlaybackPhase.awaitingLoad;
      _emit();
      final loaded = await _wait(generation, _loaded);
      if (!_own(generation)) return _superseded();
      if (!loaded) {
        _error = 'load_unconfirmed';
        _emit();
        return LearningOpenResult(
          LearningOpenStatus.pending,
          session: session,
          reason: _error,
        );
      }
      final canRestore =
          restorePosition &&
          checkpoint != null &&
          _manual == manual &&
          _playback.current.token.commandEpoch == accepted.token.commandEpoch;
      if (canRestore) {
        _phase = LearningPlaybackPhase.restoring;
        _emit();
        final seek = await _playback.dispatch(Seek(checkpoint.position));
        if (!_own(generation)) return _superseded();
        if (!seek.accepted) {
          _error = 'restore_rejected';
          _emit();
          return LearningOpenResult(
            LearningOpenStatus.pending,
            session: session,
            reason: _error,
          );
        }
        final settled = await _wait(
          generation,
          (s) =>
              _loaded(s) &&
              s.token == seek.token &&
              s.pendingSeek == null &&
              s.seekPositionApplied &&
              (s.position - checkpoint.position).abs() <=
                  const Duration(milliseconds: 250),
          abort: () =>
              _manual != manual ||
              _playback.current.token.commandEpoch != seek.token.commandEpoch,
        );
        if (!_own(generation)) return _superseded();
        if (settled) {
          _restored = true;
        } else if (_manual == manual &&
            _playback.current.token.commandEpoch == seek.token.commandEpoch) {
          _error = 'restore_unconfirmed';
          _emit();
          return LearningOpenResult(
            LearningOpenStatus.pending,
            session: session,
            reason: _error,
          );
        }
      }
      if (!_loaded(_playback.current)) {
        _error = 'load_unconfirmed';
        _emit();
        return LearningOpenResult(
          LearningOpenStatus.pending,
          session: session,
          reason: _error,
        );
      }
      _protectCheckpoint = checkpoint != null && !_restored;
      _saving = !_protectCheckpoint;
      _phase = LearningPlaybackPhase.ready;
      _error = null;
      _emit();
      _onSnapshot(_playback.current);
      return LearningOpenResult(
        LearningOpenStatus.ready,
        session: session,
        checkpointRestored: _restored,
      );
    } catch (_) {
      if (!_own(generation)) return _superseded();
      _saving = false;
      _phase = LearningPlaybackPhase.failed;
      _error = 'source_or_cache_unavailable';
      _emit();
      return LearningOpenResult(
        LearningOpenStatus.rejected,
        session: _session,
        reason: _error,
      );
    }
  }

  /// Invalidate old open/restore work before selecting read-only content.
  /// True is observed stopped/idle, never just an accepted Stop command.
  /// A failed attempt keeps the old binding available for an explicit retry.
  Future<bool> suspendForReadOnly({bool preserveProgress = false}) async {
    if (_closed) return false;
    final initial = _playback.current;
    if (initial.item != null &&
        initial.item!.ownerId != _learning.trustedOwnerId) {
      throw const LearningPlaybackException(
        LearningPlaybackErrorCode.ownerMismatch,
      );
    }
    if (preserveProgress) {
      if ({
            LearningPlaybackPhase.preparing,
            LearningPlaybackPhase.opening,
            LearningPlaybackPhase.awaitingLoad,
            LearningPlaybackPhase.restoring,
          }.contains(_phase) ||
          _playback.current.pendingSeek != null) {
        throw const LearningPlaybackException(
          LearningPlaybackErrorCode.notReady,
        );
      }
      if (_saveBlocked) {
        throw const LearningPlaybackException(
          LearningPlaybackErrorCode.checkpointFailed,
        );
      }
      if (_session != null &&
          _phase == LearningPlaybackPhase.ready &&
          _saving &&
          !_protectCheckpoint) {
        final originalGeneration = _generation;
        var stableToken = _playback.current.token;
        var observed =
            _loaded(_playback.current) &&
            {
              PlaybackActual.paused,
              PlaybackActual.ended,
            }.contains(_playback.current.actual);
        if (!observed) {
          final paused = await dispatch(const Pause());
          stableToken = paused.token;
          observed =
              paused.accepted &&
              await _wait(
                originalGeneration,
                (s) =>
                    _loaded(s) &&
                    s.token == paused.token &&
                    s.actual == PlaybackActual.paused &&
                    s.pendingSeek == null,
              );
        }
        if (!observed || !_own(originalGeneration)) return false;
        if (_playback.current.token != stableToken) return false;
        // Persist the last observed position before changing the generation or
        // disabling saving; queued writes must not skip the final checkpoint.
        _queueCheckpoint(_playback.current);
        await _saveTail;
        if (!_own(originalGeneration)) return false;
        if (_playback.current.token != stableToken) return false;
        if (_saveBlocked) {
          throw const LearningPlaybackException(
            LearningPlaybackErrorCode.checkpointFailed,
          );
        }
      }
    }
    final generation = ++_generation;
    _manual++;
    _saving = false;
    _protectCheckpoint = true;
    _manualSeekToken = null;
    _restored = false;
    _phase = LearningPlaybackPhase.stopping;
    _error = null;
    _signal();
    _emit();
    var stopped =
        initial.engineAvailable &&
        initial.actual == PlaybackActual.idle &&
        (initial.item == null || initial.intent == PlaybackIntent.stopped);
    if (!stopped) {
      try {
        final result = await _playback.dispatch(const Stop());
        if (!_own(generation)) return false;
        if (result.accepted) {
          _token = _playback.current.token;
          stopped = await _wait(
            generation,
            (s) =>
                s.token.sameSession(result.token) &&
                s.token.commandEpoch >= result.token.commandEpoch &&
                s.engineAvailable &&
                s.intent == PlaybackIntent.stopped &&
                s.actual == PlaybackActual.idle,
            allowStopRecovery: true,
          );
        }
      } catch (_) {
        stopped = false;
      }
    }
    if (!_own(generation)) return false;
    if (!stopped) {
      _phase = LearningPlaybackPhase.failed;
      _error = 'read_only_stop_unconfirmed';
      _emit();
      return false;
    }
    _session = null;
    _version = null;
    _token = null;
    _savedMs = null;
    _savedSentence = null;
    _revision = 0;
    _phase = LearningPlaybackPhase.idle;
    _error = null;
    _emit();
    return true;
  }

  void _onSnapshot(PlaybackSnapshot s) {
    if (_closed || !_matches(s) || s.token.commandEpoch < _lastEpoch) return;
    _lastEpoch = s.token.commandEpoch;
    _token = s.token;
    if (_phase != LearningPlaybackPhase.ready) return;
    if (!s.engineAvailable ||
        s.actual == PlaybackActual.failed ||
        s.error != null) {
      _saving = false;
      _phase = LearningPlaybackPhase.failed;
      _error = !s.engineAvailable
          ? 'engine_unavailable'
          : s.pendingSeek != null
          ? 'seek_unconfirmed'
          : 'playback_unconfirmed';
      _emit();
      return;
    }
    if (_protectCheckpoint) {
      final manualSeek = _manualSeekToken;
      if ((s.intent == PlaybackIntent.playing &&
              s.actual == PlaybackActual.playing) ||
          (manualSeek != null &&
              s.token == manualSeek &&
              s.pendingSeek == null &&
              s.seekPositionApplied)) {
        _protectCheckpoint = false;
        _saving = true;
        _manualSeekToken = null;
      }
    }
    if (!_saving || _saveBlocked || !_loaded(s) || s.pendingSeek != null)
      return;
    _queueCheckpoint(s);
  }

  void _queueCheckpoint(PlaybackSnapshot s) {
    final session = _session, version = _version;
    if (session == null || version == null || s.position < Duration.zero)
      return;
    final sentence = _checkpointSentence(version, s);
    if (sentence == null) return;
    final generation = _generation;
    _saveTail = _saveTail.then((_) async {
      if (!_own(generation) ||
          _session?.sessionId != session.sessionId ||
          _saveBlocked ||
          !_saving ||
          !_matches(s) ||
          s.token.commandEpoch != _playback.current.token.commandEpoch ||
          _playback.current.pendingSeek != null ||
          !_loaded(_playback.current))
        return;
      if (_savedMs == s.position.inMilliseconds && _savedSentence == sentence)
        return;
      try {
        final checkpoint = await _writeCheckpoint(
          generation: generation, session: session, token: s.token,
          expectedRevision: _revision, sentenceId: sentence,
          position: s.position);
        if (!_own(generation) || _session?.sessionId != session.sessionId)
          return;
        _revision = checkpoint.revision;
        _savedMs = checkpoint.position.inMilliseconds;
        _savedSentence = checkpoint.sentenceId;
        _emit();
      } catch (_) {
        if (!_own(generation) || _session?.sessionId != session.sessionId)
          return;
        _saveBlocked = true;
        _error = 'checkpoint_failed';
        _emit();
      }
    });
  }

  String? _checkpointSentence(LearningVersion version, PlaybackSnapshot s) {
    final anchors = version.sentences.where(
      (a) =>
          a.startMs != null &&
          a.endMs != null &&
          s.position.inMilliseconds >= a.startMs! &&
          (s.position.inMilliseconds < a.endMs! ||
              (s.position.inMilliseconds == version.media!.durationMs &&
                  s.position.inMilliseconds == a.endMs!)),
    );
    return anchors.isEmpty ? null : anchors.first.sentenceId;
  }

  Future<ProgressCheckpoint> _writeCheckpoint({required int generation,
    required LearningPlaybackSession session, required PlaybackToken token,
    required int expectedRevision, required String sentenceId,
    required Duration position}) async {
    if (_checkpointWrite != null) {
      throw StateError('checkpoint_writer_overlap');
    }
    // Retain the work before the Store invocation, including synchronous
    // throws and reentrant close callbacks. The same FIFO admits one at a time.
    final work = _CheckpointWriteWork(_learning, generation, session, token);
    _checkpointWrite = work;
    try {
      work.future = _learning.saveProgress(session: session,
        expectedRevision: expectedRevision, sentenceId: sentenceId,
        position: position);
      final checkpoint = await work.future!;
      work.checkpoint = checkpoint;
      if (!checkpoint.binding.sameAs(session.binding)) {
        throw const LearningPlaybackException(
          LearningPlaybackErrorCode.bindingMismatch);
      }
      return checkpoint;
    } catch (error, stack) {
      final failure = AsyncError(error, stack);
      work.failure = failure;
      _checkpointWriteFailures.add(work);
      _closeErrors?.add(failure);
      Error.throwWithStackTrace(error, stack);
    } finally {
      if (identical(_checkpointWrite, work)) _checkpointWrite = null;
    }
  }

  /// Open must use open(); explicit user playback commands share the Playback Interface.
  Future<CommandResult> dispatch(PlaybackCommand command) async {
    CommandResult rejected(String reason) => CommandResult(
      CommandStatus.rejected,
      token: _playback.current.token,
      reason: reason,
    );
    if (_closed) return rejected('closed');
    if (command is Open) return rejected('use_learning_open');
    if (command is Play || command is Seek) {
      final observed = _playback.current;
      // Native Stop unloads its source and reports idle. Fresh explicit Play is
      // allowed to reload that same verified session; Seek still requires load.
      // This is only admission, never evidence of actual playing or progress.
      final stoppedReplay =
          command is Play &&
          _matches(observed) &&
          observed.engineAvailable &&
          observed.error == null &&
          observed.pendingSeek == null &&
          observed.intent == PlaybackIntent.stopped &&
          observed.actual == PlaybackActual.idle;
      if (_phase != LearningPlaybackPhase.ready ||
          (!_loaded(observed) && !stoppedReplay))
        return rejected('not_ready');
    }
    _manual++;
    _manualSeekToken = null;
    _signal();
    if (command is Stop) {
      if (_saving && _loaded(_playback.current))
        _queueCheckpoint(_playback.current);
      // Retain the last valid checkpoint across the stop/reset observation.
      // A subsequent confirmed manual seek or actual fresh playing can resume
      // saving; the Stop acknowledgement or its zero position cannot do so.
      _protectCheckpoint = true;
      _saving = false;
    }
    final result = await _playback.dispatch(command);
    if (_closed) return result;
    if (command is Seek && result.accepted) {
      _manualSeekToken = result.token;
      _onSnapshot(_playback.current);
    }
    return result;
  }

  Future<void> flushProgress() async {
    if (_closed)
      throw const LearningPlaybackException(LearningPlaybackErrorCode.closed);
    if (_phase != LearningPlaybackPhase.ready ||
        !_saving ||
        !_loaded(_playback.current) ||
        _playback.current.pendingSeek != null) {
      throw const LearningPlaybackException(LearningPlaybackErrorCode.notReady);
    }
    await _saveTail;
    if (_saveBlocked)
      throw const LearningPlaybackException(
        LearningPlaybackErrorCode.checkpointFailed,
      );
  }

  Future<void> close() {
    final original = _closeFuture;
    if (original != null) return original;
    // This original future exists before closed emit can reenter close().
    final done = Completer<void>();
    _closeFuture = done.future;
    done.future.ignore();
    _closeErrors = [
      for (final work in _checkpointWriteFailures) work.failure!,
    ];
    _closeOnce().then<void>((_) => done.complete(),
      onError: (Object error, StackTrace stack) => done.completeError(error, stack));
    return done.future;
  }

  _ClosingCheckpointCapture? _captureClosingCheckpoint() {
    if (_phase != LearningPlaybackPhase.ready || !_saving ||
        _saveBlocked || _protectCheckpoint) return null;
    final session = _session, version = _version, token = _token;
    if (session == null || version == null || token == null) return null;
    final snapshot = _playback.current;
    if (!_loaded(snapshot) || snapshot.pendingSeek != null ||
        snapshot.token != token || snapshot.position < Duration.zero) return null;
    if (!version.binding.sameAs(session.binding)) {
      throw const LearningPlaybackException(
        LearningPlaybackErrorCode.bindingMismatch);
    }
    final sentence = _checkpointSentence(version, snapshot);
    if (sentence == null) return null;
    return _ClosingCheckpointCapture(store: _learning, generation: _generation,
      session: session, token: snapshot.token, sentenceId: sentence,
      position: snapshot.position, knownRevision: _revision);
  }

  Future<void> _saveClosingCheckpoint(_ClosingCheckpointCapture captured) async {
    if (!identical(captured.store, _learning)) {
      throw const LearningPlaybackException(
        LearningPlaybackErrorCode.bindingMismatch);
    }
    // The original Store/session remain authoritative. No new open, session,
    // revision guess or retry; a later safety Stop cannot replace this point.
    final committed = await _learning.restoreProgress(
      captured.session.binding.learningVersionId);
    if (committed != null &&
        !committed.binding.sameAs(captured.session.binding)) {
      throw const LearningPlaybackException(
        LearningPlaybackErrorCode.bindingMismatch);
    }
    if ((committed == null && captured.knownRevision != 0) ||
        (committed != null && (committed.revision < 1 ||
          committed.revision < captured.knownRevision))) {
      throw const LearningPlaybackException(
        LearningPlaybackErrorCode.checkpointFailed);
    }
    if (committed != null && committed.sentenceId == captured.sentenceId &&
        committed.position.inMilliseconds == captured.position.inMilliseconds) return;
    final expected = committed?.revision ?? 0;
    final saved = await _writeCheckpoint(generation: captured.generation,
      session: captured.session, token: captured.token,
      expectedRevision: expected, sentenceId: captured.sentenceId,
      position: captured.position);
    if (saved.revision != expected + 1 || saved.sentenceId != captured.sentenceId ||
        saved.position.inMilliseconds != captured.position.inMilliseconds) {
      throw const LearningPlaybackException(
        LearningPlaybackErrorCode.checkpointFailed);
    }
    // Closed formal state stays closed. Never invent a post-close revision
    // event; the independently read Store checkpoint is the committed truth.
  }

  Future<void> _closeOnce() async {
    final errors = _closeErrors!;
    final acceptedTail = _saveTail;
    _closingWrite = _checkpointWrite;
    _ClosingCheckpointCapture? captured;
    if (_saveBlocked && errors.isEmpty) {
      errors.add(AsyncError(const LearningPlaybackException(
        LearningPlaybackErrorCode.checkpointFailed), StackTrace.current));
    }
    try { captured = _captureClosingCheckpoint(); }
    catch (error, stack) { errors.add(AsyncError(error, stack)); }
    _closed = true;
    _generation++;
    _saving = false;
    _session = null;
    _phase = LearningPlaybackPhase.closed;
    try { _emit(); } catch (error, stack) { errors.add(AsyncError(error, stack)); }
    try { _signal(); } catch (error, stack) { errors.add(AsyncError(error, stack)); }
    Future<void> settle(FutureOr<void> Function() action) async {
      try { await Future<void>.sync(action); }
      catch (error, stack) { errors.add(AsyncError(error, stack)); }
    }
    await settle(_subscription.cancel);
    await settle(() => acceptedTail);
    final originalWrite = _closingWrite;
    if (_checkpointWrite != null || (originalWrite != null &&
        originalWrite.checkpoint == null && originalWrite.failure == null)) {
      errors.add(AsyncError(StateError('checkpoint_write_outcome_unknown'), StackTrace.current));
    }
    if (errors.isEmpty && captured != null) {
      final previousFailures = _checkpointWriteFailures.length;
      try { await _saveClosingCheckpoint(captured); }
      catch (error, stack) {
        // Physical write errors were already retained at their exact outcome.
        // Read/CAS-protocol errors still need their own original error/stack.
        if (!_checkpointWriteFailures.skip(previousFailures).any(
            (work) => identical(work.failure?.error, error))) {
          errors.add(AsyncError(error, stack));
        }
      }
    }
    await settle(_changes.close);
    await settle(_wake.close);
    // Playback, native resources and caller-owned stores remain the app's responsibility.
    if (errors.isNotEmpty) {
      Error.throwWithStackTrace(errors.first.error, errors.first.stackTrace);
    }
  }
}
