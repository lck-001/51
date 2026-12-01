import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:client_shell/client_shell.dart';
import 'package:learning_core/learning_core.dart';

import 'client_narration_preview.dart';

/// Installed only by the application owner. Configured is not material consent.
final class NarrationOwnerConfiguration {
  const NarrationOwnerConfiguration({
    required this.voiceConfig,
    required this.processingChoice,
  });
  final NarrationVoiceConfig voiceConfig;
  final NarrationProcessingChoice processingChoice;
}

/// Page sessions cache atomic Store projections, never a second task authority.
final class ClientNarrationController implements NarrationReviewPort {
  ClientNarrationController({
    required this.learning,
    this.configuration,
    this.pollInterval = const Duration(seconds: 1),
    this.beforeMutation,
    this.previewOwner,
  }) : _scope = learning.narrationScope {
    if (pollInterval <= Duration.zero)
      throw ArgumentError.value(pollInterval, 'pollInterval');
    previewOwner?.view.addListener(_previewChanged);
  }
  final FileLearningStore learning;
  final NarrationOwnerConfiguration? configuration;
  final Duration pollInterval;
  final NarrationPreviewOwner? previewOwner;
  AsyncError? _previewRetireError;

  /// Calling the hook synchronously seals preview; its Future proves safe stop.
  final Future<void> Function(String candidateId)? beforeMutation;
  final NarrationScope _scope;
  final _entries = <String, _NarrationEntry>{};
  final _opening = <String, Future<_NarrationEntry>>{};
  final _owned = <Future<void>>{};
  final _driving = <String>{};
  final _random = Random.secure();
  bool _retired = false;
  int _generation = 0;

  String _requestId() =>
      'client-review-${List.generate(16, (_) => _random.nextInt(256).toRadixString(16).padLeft(2, '0')).join()}';
  bool _current(int generation) => !_retired && generation == _generation;
  void _check(CandidateNarrationProjection state, String id) {
    if (state.scope.scopeId != _scope.scopeId ||
        state.scope.ownerId != _scope.ownerId ||
        state.candidate.ownerId != _scope.ownerId ||
        state.candidate.candidateId != id ||
        learning.trustedOwnerId != _scope.ownerId)
      throw const LearningStoreException(LearningErrorCode.ownerMismatch);
  }

  Future<T> _admit<T>(Future<T> Function() action) {
    final done = Completer<void>();
    _owned.add(done.future);
    return () async {
      try {
        return await action();
      } finally {
        done.complete();
        _owned.remove(done.future);
      }
    }();
  }

  @override
  Future<NarrationReviewSession> openCandidate(String candidateId) async {
    if (_retired) throw const LearningStoreException(LearningErrorCode.closed);
    final generation = _generation;
    var entry = _entries[candidateId];
    if (entry == null) {
      final future = _opening.putIfAbsent(
        candidateId,
        () => _admit(() async {
          final state = await learning.readCandidateNarration(candidateId);
          _check(state, candidateId);
          if (!_current(generation))
            throw const LearningStoreException(LearningErrorCode.closed);
          return _entries.putIfAbsent(
            candidateId,
            () => _NarrationEntry(state),
          );
        }),
      );
      try {
        entry = await future;
      } finally {
        if (identical(_opening[candidateId], future))
          _opening.remove(candidateId);
      }
    } else {
      await _refresh(entry);
    }
    if (!_current(generation))
      throw const LearningStoreException(LearningErrorCode.closed);
    final session = _NarrationSession(this, entry, generation);
    entry.sessions.add(session);
    _observe(entry);
    return session;
  }

  NarrationReviewView _viewFor(_NarrationSession session) {
    final entry = session.entry, preview = previewOwner?.view.value;
    final matching =
        preview?.candidateId == entry.id && preview?.viewId == session.viewId;
    final state = entry.state, op = state.operation;
    return NarrationReviewView(
      readonlyState: state,
      commandBusy: entry.command != null,
      errorMessage: entry.error ?? session.previewError,
      availability: configuration == null
          ? NarrationServiceAvailability.unavailable
          : NarrationServiceAvailability.configured,
      previewEnabled:
          previewOwner != null &&
          !entry.readFailed &&
          !session.dirty &&
          op?.state == NarrationOperationState.attached &&
          op?.currentlyApplicable == true &&
          state.resultDigest != null,
      preview: matching ? preview! : const NarrationPreviewView(),
    );
  }

  void _previewChanged() {
    if (!_retired) {
      for (final entry in _entries.values) {
        _publish(entry);
      }
    }
  }

  void _publish(_NarrationEntry entry) {
    if (_retired) return;
    for (final session in entry.sessions.toList()) {
      if (session.active && _current(session.generation))
        session.notifier.value = _viewFor(session);
    }
  }

  Future<void> _refresh(_NarrationEntry entry) {
    final existing = entry.refreshing;
    if (existing != null) return existing;
    if (_retired) return Future.value();
    final generation = _generation;
    final future = _admit(() async {
      try {
        final state = await learning.readCandidateNarration(entry.id);
        _check(state, entry.id);
        if (_current(generation)) {
          final prior = entry.state;
          if (prior.candidate.revision != state.candidate.revision ||
              prior.operation?.operationId != state.operation?.operationId ||
              prior.resultDigest != state.resultDigest ||
              state.operation?.state != NarrationOperationState.attached ||
              state.operation?.currentlyApplicable != true) {
            _fenceObservedPreview(entry);
          }
          entry.state = state;
          entry.readFailed = false;
          _publish(entry);
        }
      } catch (error) {
        if (_current(generation)) {
          if (!entry.readFailed) _fenceObservedPreview(entry);
          entry.readFailed = true;
          entry.error = _message(error);
          _publish(entry);
        }
        rethrow;
      }
    });
    entry.refreshing = future;
    future.then(
      (_) {
        if (identical(entry.refreshing, future)) entry.refreshing = null;
      },
      onError: (Object _, StackTrace __) {
        if (identical(entry.refreshing, future)) entry.refreshing = null;
      },
    );
    return future;
  }

  bool _needsObservation(_NarrationEntry entry) =>
      entry.sessions.isNotEmpty &&
      !{
        null,
        NarrationOperationState.cancelled,
        NarrationOperationState.stale,
        NarrationOperationState.failed,
      }.contains(entry.state.operation?.state) &&
      entry.state.confirmedVersionId == null;
  void _observe(_NarrationEntry entry) {
    if (_retired || entry.timer != null || !_needsObservation(entry)) return;
    entry.timer = Timer.periodic(pollInterval, (_) {
      if (_retired || entry.sessions.isEmpty || !_needsObservation(entry)) {
        entry.timer?.cancel();
        entry.timer = null;
        return;
      }
      // A slow Store read is shared; ticks never enqueue concurrent refreshes.
      _refresh(entry).catchError((Object _) {});
    });
  }

  Future<void> _command(
    _NarrationSession session,
    String key,
    Future<void> Function(_NarrationEntry) body,
  ) {
    if (!session.active || !_current(session.generation)) return Future.value();
    final entry = session.entry, existing = session.entry.command;
    if (existing != null) {
      if (entry.commandKey == key) return existing;
      entry.error = '上一项操作尚未完成，请稍后再试。';
      _publish(entry);
      return Future.value();
    }
    entry.commandKey = key;
    entry.error = null;
    final done = Completer<void>();
    entry.command = done.future;
    _publish(entry);
    final future = _admit(() async {
      try {
        // The owner hook runs before any new mutation (including reject).
        await _beforeMutation(entry.id);
        if (!_current(session.generation)) return;
        await body(entry);
      } catch (error) {
        if (_current(session.generation)) {
          entry.error = _message(error);
        }
      } finally {
        if (_current(session.generation)) {
          try {
            await _refresh(entry);
          } catch (_) {}
        }
        entry.command = null;
        entry.commandKey = null;
        if (_current(session.generation)) {
          _publish(entry);
          _observe(entry);
        }
        done.complete();
      }
    });
    // Command errors are represented in the page view, not automatic fallbacks.
    future.then((_) {}, onError: (Object _, StackTrace __) {});
    return done.future;
  }

  Future<void> _prepare(
    _NarrationEntry entry,
    CandidateNarrationProjection intended, {
    bool Function()? currentInput,
  }) async {
    final config = configuration;
    if (config == null)
      throw const NarrationException(NarrationErrorCode.resourceUnavailable);
    await _refresh(entry);
    if (_retired) return;
    final state = entry.state, op = entry.state.operation;
    if (currentInput != null && !currentInput())
      throw const LearningStoreException(LearningErrorCode.revisionConflict);
    _sameIntent(state, intended);
    if (state.candidate.state != LearningCandidateState.pendingReview)
      throw const LearningStoreException(LearningErrorCode.invalidState);
    if (op != null &&
        {
          NarrationOperationState.preparing,
          NarrationOperationState.queued,
          NarrationOperationState.running,
          NarrationOperationState.resultPrepared,
          NarrationOperationState.attached,
          NarrationOperationState.unknown,
          NarrationOperationState.cancelRequested,
        }.contains(op.state)) {
      if (op.state == NarrationOperationState.preparing ||
          op.state == NarrationOperationState.queued)
        _scheduleRun(entry, op.operationId);
      return; // Observe/reuse current intent. Never timeout/restart an unknown run.
    }
    final key =
        '${state.candidate.revision}:${config.voiceConfig.voiceConfigSha256}:${NarrationCodec.sha256Of(config.processingChoice)}';
    if (entry.prepareKey != key ||
        (op != null && entry.preparedOperation == op.operationId)) {
      entry.prepareKey = key;
      entry.prepareRequestId = _requestId();
    }
    entry.prepareRequestId ??= _requestId();
    final ack = await learning.prepare(
      NarrationPrepareRequest(
        candidateId: entry.id,
        expectedRevision: state.candidate.revision,
        requestId: entry.prepareRequestId!,
        voiceConfig: config.voiceConfig,
        processingChoice: config.processingChoice,
      ),
    );
    entry.preparedOperation = ack.operationId;
    if (!_retired) _scheduleRun(entry, ack.operationId);
  }

  void _scheduleRun(_NarrationEntry entry, String operationId) {
    if (_retired || !_driving.add(operationId)) return;
    _admit(() async {
      try {
        while (!_retired) {
          await _refresh(entry);
          if (_retired) return;
          final op = entry.state.operation;
          if (op == null || op.operationId != operationId) return;
          if (op.state == NarrationOperationState.queued) {
            if (op.currentlyApplicable && !_retired) {
              await _beforeMutation(entry.id);
              if (!_retired)
                await learning.runNarration(
                  operationId: operationId,
                  expectedOperationRevision: op.revision,
                );
            }
            if (!_retired) await _refresh(entry);
            return;
          }
          if (op.state != NarrationOperationState.preparing) return;
          await Future<void>.delayed(pollInterval);
        }
      } catch (error) {
        if (!_retired) {
          entry.error = _message(error);
          _publish(entry);
        }
      }
    }).then((_) {}, onError: (Object _, StackTrace __) {});
  }

  String _confirmationRequest(
    _NarrationEntry entry,
    String kind,
    String payload,
  ) => entry.confirmationRequests.putIfAbsent('$kind:$payload', _requestId);
  void _sameIntent(
    CandidateNarrationProjection actual,
    CandidateNarrationProjection intended,
  ) {
    if (actual.candidate.revision != intended.candidate.revision ||
        actual.candidate.candidateId != intended.candidate.candidateId ||
        actual.selection != intended.selection ||
        actual.operation?.operationId != intended.operation?.operationId ||
        actual.resultDigest != intended.resultDigest)
      throw const LearningStoreException(LearningErrorCode.revisionConflict);
  }

  Future<void> _confirm(
    _NarrationEntry entry,
    String kind,
    CandidateNarrationProjection intended, {
    bool Function()? currentInput,
  }) async {
    await _refresh(entry);
    if (_retired) return;
    final state = entry.state, candidate = entry.state.candidate;
    if (currentInput != null && !currentInput())
      throw const LearningStoreException(LearningErrorCode.revisionConflict);
    if (candidate.state == LearningCandidateState.confirmed)
      return; // Atomic projection already identifies historical confirmation.
    _sameIntent(state, intended);
    if (candidate.state != LearningCandidateState.pendingReview)
      throw const LearningStoreException(LearningErrorCode.invalidState);
    if (kind == 'ready') {
      final digest = state.resultDigest, op = state.operation;
      if (digest == null ||
          op?.state != NarrationOperationState.attached ||
          op?.currentlyApplicable != true)
        throw const LearningStoreException(LearningErrorCode.invalidState);
      final request = _confirmationRequest(
        entry,
        kind,
        '${candidate.revision}:$digest',
      );
      await learning.confirmNarrationCandidate(
        candidateId: entry.id,
        expectedRevision: candidate.revision,
        resultDigest: digest,
        confirmationRequestId: request,
      );
    } else if (kind == 'text') {
      if (state.hasDurableLocalChoice) {
        await learning.confirmTextOnlyCandidate(
          candidateId: entry.id,
          expectedRevision: candidate.revision,
          confirmationRequestId: _confirmationRequest(
            entry,
            kind,
            '${candidate.revision}',
          ),
        );
      } else {
        if (candidate.mediaReview != null)
          throw const LearningStoreException(LearningErrorCode.invalidState);
        await learning.confirmCandidate(
          candidateId: entry.id,
          expectedRevision: candidate.revision,
        );
      }
    } else {
      if (state.hasDurableLocalChoice || candidate.mediaReview == null)
        throw const LearningStoreException(LearningErrorCode.invalidState);
      await learning.confirmCandidate(
        candidateId: entry.id,
        expectedRevision: candidate.revision,
      );
    }
  }

  void retire() {
    if (_retired) return;
    _retired = true;
    _generation++;
    previewOwner?.view.removeListener(_previewChanged);
    try {
      previewOwner?.retire();
    } catch (error, stack) {
      _previewRetireError = AsyncError(error, stack);
    }
    for (final entry in _entries.values) {
      entry.timer?.cancel();
      entry.timer = null;
    }
  }

  Future<void> drain() async {
    while (_owned.isNotEmpty) {
      await Future.wait(_owned.toList());
    }
    await previewOwner?.drain();
    final error = _previewRetireError;
    if (error != null) Error.throwWithStackTrace(error.error, error.stackTrace);
    // Core/AppOwner retain and drain actual worker/native/Material writers.
  }

  Future<void> _beforeMutation(String id) {
    final waits = <Future<void>>[];
    try {
      if (previewOwner != null)
        waits.add(previewOwner!.invalidate(candidateId: id));
    } catch (error, stack) {
      waits.add(Future.error(error, stack));
    }
    try {
      final stop = beforeMutation?.call(id);
      if (stop != null) waits.add(stop);
    } catch (error, stack) {
      waits.add(Future.error(error, stack));
    }
    return Future.wait(waits).then((_) {});
  }

  void _fenceObservedPreview(_NarrationEntry entry) {
    final preview = previewOwner;
    if (preview == null || preview.view.value.candidateId != entry.id) return;
    Future<void> stopping;
    try {
      stopping = preview.invalidate(candidateId: entry.id);
    } catch (error, stack) {
      stopping = Future.error(error, stack);
    }
    _admit(() async {
      try {
        await stopping;
      } catch (error) {
        if (!_retired) {
          entry.error = _message(error);
          _publish(entry);
        }
      }
    }).then((_) {}, onError: (Object _, StackTrace __) {});
  }

  Future<void> _previewCommand(
    _NarrationSession session,
    Future<void> Function(NarrationPreviewOwner) action, {
    bool allowDirty = false,
  }) {
    if (!session.active || !_current(session.generation)) return Future.value();
    final preview = previewOwner;
    if (preview == null || (session.dirty && !allowDirty)) {
      session.previewError = preview == null
          ? '当前试听尚未接入。'
          : '请先保存或放弃未保存校对，再试听。';
      _publish(session.entry);
      return Future.value();
    }
    session.previewError = null;
    return _admit(() async {
      try {
        await action(preview);
      } catch (error) {
        if (session.active && _current(session.generation)) {
          session.previewError = _message(error);
          _publish(session.entry);
        }
      }
    });
  }

  void _invalidateView(_NarrationSession session) {
    final preview = previewOwner;
    if (preview == null || _retired) return;
    // Invoke before awaiting or scheduling, so a late Open is fenced now.
    Future<void> stopping;
    try {
      stopping = preview.invalidate(
        candidateId: session.entry.id,
        viewId: session.viewId,
      );
    } catch (error, stack) {
      stopping = Future.error(error, stack);
    }
    _admit(() async {
      try {
        await stopping;
      } catch (error) {
        if (session.active && _current(session.generation)) {
          session.previewError = _message(error);
          _publish(session.entry);
        }
      }
    }).then((_) {}, onError: (Object _, StackTrace __) {});
  }

  String _message(Object error) {
    if (error is NarrationException &&
        error.code == NarrationErrorCode.resourceUnavailable)
      return configuration == null
          ? '当前朗读服务未接入，校对已保留；你可以明确选择仅文字加入学习。'
          : '当前材料暂不能准备朗读，校对已保留；你可以明确选择仅文字加入学习。';
    if (error is LearningStoreException) {
      if (error.code == LearningErrorCode.revisionConflict)
        return '内容状态已更新，请核对最新校对后再操作。';
      if (error.code == LearningErrorCode.deliveryConflict)
        return '本次请求与已保存记录不一致，请核对当前状态，勿重复提交。';
      if (error.code == LearningErrorCode.closed) return '当前应用正在关闭，本次操作未继续。';
      if (error.code == LearningErrorCode.recoveryHold)
        return '本机记录需要核查，校对已保留；请勿重复生成或确认。';
      if (error.code == LearningErrorCode.invalidState)
        return '当前状态不支持这项操作，请核对最新状态。';
    }
    return '操作结果尚未确认，校对已保留；请先刷新状态，不会自动加入学习。';
  }
}

final class _NarrationEntry {
  _NarrationEntry(this.state);
  CandidateNarrationProjection state;
  String get id => state.candidate.candidateId;
  final sessions = <_NarrationSession>{};
  final confirmationRequests = <String, String>{};
  Timer? timer;
  Future<void>? refreshing, command;
  String? commandKey, error, prepareKey, prepareRequestId, preparedOperation;
  bool readFailed = false;
}

final class _NarrationSession implements NarrationReviewSession {
  _NarrationSession(this.owner, this.entry, this.generation)
    : viewId = owner._requestId() {
    notifier = ValueNotifier(owner._viewFor(this));
  }
  final ClientNarrationController owner;
  final _NarrationEntry entry;
  final int generation;
  final String viewId;
  late final ValueNotifier<NarrationReviewView> notifier;
  bool active = true;
  bool dirty = false;
  int editingEpoch = 0;
  String? previewError;
  Future<void>? _previewStarting;
  @override
  ValueListenable<NarrationReviewView> get view => notifier;
  @override
  Future<void> refresh() async {
    if (active && owner._current(generation)) {
      try {
        await owner._refresh(entry);
        owner._observe(entry);
      } catch (_) {}
    }
  }

  @override
  Future<void> save({
    required int expectedRevision,
    required List<LearningSentenceInput> sentences,
  }) {
    final frozen = List<LearningSentenceInput>.unmodifiable(sentences);
    final key =
        'save:$expectedRevision:${jsonEncode(frozen.map((s) => [s.english, s.translation]).toList())}';
    return owner._command(this, key, (e) async {
      await owner.learning.reviseCandidate(
        candidateId: e.id,
        expectedRevision: expectedRevision,
        sentences: frozen,
      );
    });
  }

  @override
  Future<void> prepareSavedNarration() {
    if (dirty) {
      previewError = '先保存校对，再准备朗读或确认加入学习。';
      owner._publish(entry);
      return Future.value();
    }
    final inputEpoch = editingEpoch;
    final intended = entry.state;
    return owner._command(
      this,
      'prepare:${intended.candidate.revision}',
      (e) => owner._prepare(
        e,
        intended,
        currentInput: () => !dirty && inputEpoch == editingEpoch,
      ),
    );
  }

  @override
  Future<void> cancelCurrent() {
    final intended = entry.state.operation;
    return owner._command(
      this,
      'cancel:${intended?.operationId}:${intended?.revision}',
      (e) async {
        await owner._refresh(e);
        if (owner._retired) return;
        final op = e.state.operation;
        if (op == null)
          throw const LearningStoreException(LearningErrorCode.invalidState);
        if (intended == null ||
            op.operationId != intended.operationId ||
            op.revision != intended.revision)
          throw const LearningStoreException(
            LearningErrorCode.revisionConflict,
          );
        await owner.learning.cancel(
          operationId: op.operationId,
          expectedOperationRevision: intended.revision,
        );
      },
    );
  }

  Future<void> _confirm(String kind) {
    if (dirty) {
      previewError = '先保存校对，再准备朗读或确认加入学习。';
      owner._publish(entry);
      return Future.value();
    }
    final inputEpoch = editingEpoch;
    final intended = entry.state;
    return owner._command(
      this,
      'confirm-$kind:${intended.candidate.revision}:${intended.resultDigest}',
      (e) => owner._confirm(
        e,
        kind,
        intended,
        currentInput: () => !dirty && inputEpoch == editingEpoch,
      ),
    );
  }

  @override
  Future<void> confirmTextOnly() => _confirm('text');
  @override
  Future<void> confirmReady() => _confirm('ready');
  @override
  Future<void> confirmExistingMedia() => _confirm('media');
  @override
  Future<void> reject() {
    final intended = entry.state;
    return owner._command(this, 'reject:${intended.candidate.revision}', (
      e,
    ) async {
      await owner._refresh(e);
      if (owner._retired) return;
      owner._sameIntent(e.state, intended);
      await owner.learning.rejectCandidate(
        candidateId: e.id,
        expectedRevision: intended.candidate.revision,
      );
    });
  }

  @override
  Future<void> previewStart() {
    final existing = _previewStarting;
    if (existing != null) return existing;
    final intended = entry.state;
    final inputEpoch = editingEpoch;
    final future = owner._previewCommand(this, (preview) async {
      await owner._refresh(entry);
      if (!active ||
          !owner._current(generation) ||
          dirty ||
          inputEpoch != editingEpoch)
        return;
      owner._sameIntent(entry.state, intended);
      if (entry.state.operation?.state != NarrationOperationState.attached ||
          entry.state.operation?.currentlyApplicable != true ||
          entry.state.resultDigest == null)
        throw const LearningStoreException(LearningErrorCode.invalidState);
      await preview.open(viewId: viewId, expected: intended);
    });
    _previewStarting = future;
    future.then(
      (_) {
        if (identical(_previewStarting, future)) _previewStarting = null;
      },
      onError: (Object _, StackTrace __) {
        if (identical(_previewStarting, future)) _previewStarting = null;
      },
    );
    return future;
  }

  @override
  Future<void> previewPlay() =>
      owner._previewCommand(this, (p) => p.play(viewId: viewId));
  @override
  Future<void> previewPause() => owner._previewCommand(
    this,
    (p) => p.pause(viewId: viewId),
    allowDirty: true,
  );
  @override
  Future<void> previewSeek(Duration position) => owner._previewCommand(
    this,
    (p) => p.seek(viewId: viewId, position: position),
  );
  @override
  Future<void> previewStop() => owner._previewCommand(
    this,
    (p) => p.stop(candidateId: entry.id, viewId: viewId),
    allowDirty: true,
  );
  @override
  void editingChanged(bool value) {
    if (!active || !owner._current(generation)) return;
    editingEpoch++;
    dirty = value;
    if (value) owner._invalidateView(this);
    owner._publish(entry);
  }

  @override
  void disposeView() {
    if (!active) return;
    owner._invalidateView(this);
    active = false;
    entry.sessions.remove(this);
    if (entry.sessions.isEmpty) {
      entry.timer?.cancel();
      entry.timer = null;
    }
    notifier.dispose();
  }
}
