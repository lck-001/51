import 'dart:async';

import 'package:learning_core/learning_core.dart' show LearningErrorCode;
import 'package:playback_core/playback_core.dart';

import '../lib/learning_playback.dart';
import 'controlled_playback.dart';
import 'coordinator_regression.dart' show using, expectOriginalStoreCloseError;
import 'support.dart';

Future<void> main() async {
  final tests = Cases();
  await tests.run(
    'preview suspension saves the last actual paused position before Stop resets the native clock',
    () => using((lab) async {
      final m = await lab.material(), l = await lab.learning(m);
      final v = await lab.edition(m, l), r = lab.rig(l, lab.cache(m, l));
      await r.load(v);
      await r.actualPlayAt(const Duration(milliseconds: 1800));
      await r.coordinator.flushProgress();
      final pauses = r.engine.count('pause'), stops = r.engine.count('stop');
      final suspending = r.coordinator.suspendForReadOnly(
        preserveProgress: true,
      );
      await until(() => r.engine.count('pause') > pauses);
      final paused = r.engine.last('pause').token;
      r.engine.emit(EngineStateChanged(paused, PlaybackActual.paused));
      r.engine.emit(
        EngineProgress(
          paused,
          position: const Duration(milliseconds: 2350),
          duration: const Duration(seconds: 6),
        ),
      );
      await until(() => r.engine.count('stop') > stops);
      expectThat(
        (await l.restoreProgress(v.binding.learningVersionId))!.position ==
            const Duration(milliseconds: 2350),
        'final observed pause is durable before Stop is allowed',
      );
      final stopped = r.engine.last('stop').token;
      r.engine.emit(EngineStateChanged(stopped, PlaybackActual.idle));
      r.engine.emit(EngineProgress(stopped, position: Duration.zero));
      expectThat(
        await suspending,
        'suspension requires actual idle observation',
      );
      expectThat(
        (await l.restoreProgress(v.binding.learningVersionId))!.position ==
            const Duration(milliseconds: 2350),
        'preview cannot replace formal progress with idle zero',
      );
    }),
  );

  await tests.run(
    'protected restored progress is retained without inventing a new play or zero checkpoint',
    () => using((lab) async {
      final m = await lab.material(), l = await lab.learning(m);
      final v = await lab.edition(m, l);
      await lab.seedProgress(l, v);
      final r = lab.rig(l, lab.cache(m, l));
      final opening = await r.begin(v);
      r.observedLoad(opening.token);
      await until(() => r.engine.count('seek') == 1);
      final seek = r.engine.last('seek');
      r.engine.emit(
        EngineSeekSettled(
          seek.token,
          requestId: seek.requestId!,
          position: const Duration(milliseconds: 4200),
        ),
      );
      expectThat(
        (await opening.result).status == LearningOpenStatus.ready,
        'same-edition paused restore',
      );
      final pauses = r.engine.count('pause'),
          stops = r.engine.count('stop'),
          plays = r.engine.count('play');
      final suspending = r.coordinator.suspendForReadOnly(
        preserveProgress: true,
      );
      await until(() => r.engine.count('stop') > stops);
      final stopped = r.engine.last('stop').token;
      r.engine.emit(EngineStateChanged(stopped, PlaybackActual.idle));
      r.engine.emit(EngineProgress(stopped, position: Duration.zero));
      expectThat(await suspending, 'protected session can release for preview');
      expectThat(
        r.engine.count('pause') == pauses && r.engine.count('play') == plays,
        'paused restore needs no fabricated playing or extra pause intent',
      );
      expectThat(
        (await l.restoreProgress(v.binding.learningVersionId))!.position ==
            const Duration(milliseconds: 4200),
        'known restored checkpoint survives preview handoff',
      );
    }),
  );

  await tests.run(
    'checkpoint conflict blocks preview handoff instead of overwriting a newer session position',
    () => using((lab) async {
      final m = await lab.material(), l = await lab.learning(m);
      final v = await lab.edition(m, l), r = lab.rig(l, lab.cache(m, l));
      await r.load(v);
      await r.actualPlayAt(const Duration(milliseconds: 1800));
      await r.coordinator.flushProgress();
      final prior = (await l.restoreProgress(v.binding.learningVersionId))!;
      final external = await l.openPlayback(v.binding.learningVersionId);
      await l.saveProgress(
        session: external,
        expectedRevision: prior.revision,
        sentenceId: v.sentences.first.sentenceId,
        position: const Duration(milliseconds: 2700),
      );
      final pauses = r.engine.count('pause'), stops = r.engine.count('stop');
      Object? error;
      final rejected = r.coordinator
          .suspendForReadOnly(preserveProgress: true)
          .then(
            (_) {},
            onError: (Object value) {
              error = value;
            },
          );
      await until(() => r.engine.count('pause') > pauses);
      final paused = r.engine.last('pause').token;
      r.engine.emit(EngineStateChanged(paused, PlaybackActual.paused));
      r.engine.emit(
        EngineProgress(
          paused,
          position: const Duration(milliseconds: 2300),
          duration: const Duration(seconds: 6),
        ),
      );
      await rejected;
      final actualError = error;
      expectThat(
        actualError is LearningPlaybackException &&
            actualError.code == LearningPlaybackErrorCode.checkpointFailed,
        'failed original progress writer must explicitly block handoff',
      );
      expectThat(
        r.engine.count('stop') == stops,
        'no source switch after failed preservation',
      );
      expectThat(
        (await l.restoreProgress(v.binding.learningVersionId))!.position ==
            const Duration(milliseconds: 2700),
        'newer acknowledged progress is not blindly rebased or erased',
      );
      await expectOriginalStoreCloseError(r, LearningErrorCode.staleSession);
      final recorded = r.coordinator.closeFailures.single;
      final failedClose = r.coordinator.close();
      var originalFailureRetained = false;
      try {
        await failedClose;
      } catch (error, stack) {
        originalFailureRetained = identical(error, recorded.error) &&
            stack.toString() == recorded.stackTrace.toString();
      }
      expectThat(
        originalFailureRetained && identical(failedClose, r.coordinator.close()),
        'preview cleanup retains the original failed close Future, error and stack',
      );
    }),
  );
  tests.finish();
}
