import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:client_runtime/client_runtime.dart';

import 'runtime_integration_test.dart' as real;

Future<void> closeKeepingEvidence(
  real.Fixture f,
  ShiyuClientRuntime runtime,
) async {
  await runtime.detach();
  await f.coordinator.close();
  await f.core.dispose();
  await f.engine.stream.close();
  await f.system.stream.close();
  await f.learning.close();
  await f.materials.close();
}

Future<ShiyuClientRuntime> withHook(
  real.Fixture f,
  Future<void> Function() hook,
) async {
  await f.runtime.detach();
  f.detached = true;
  return ShiyuClientRuntime.attach(
    materials: f.materials,
    learning: f.learning,
    playback: f.core,
    coordinator: f.coordinator,
    beforeOpenLearning: hook,
  );
}

void main() {
  test('formal open invokes preview fence synchronously and waits stop before engine Open', () async {
    final f = real.Fixture();
    await f.init();
    final stop = Completer<void>();
    var seals = 0;
    final runtime = await withHook(f, () {
      seals++;
      return stop.future;
    });
    try {
      final version = await f.edition('before-hook');
      final opening = runtime.openLearning(version);
      expect(seals, 1);
      expect(f.engine.opens, isEmpty);
      stop.complete();
      await real.until(() => f.engine.opens.isNotEmpty);
      f.engine.load(f.engine.opens.last);
      await opening;
      expect(f.engine.plays, 0);
      expect(
        runtime.playbackView.value.learningVersionId,
        version.binding.learningVersionId,
      );
    } finally {
      if (!stop.isCompleted) stop.complete();
      await closeKeepingEvidence(f, runtime);
    }
  });
  test('old stop completion cannot open earlier selection after a newer formal intent', () async {
    final f = real.Fixture();
    await f.init();
    final first = Completer<void>(), second = Completer<void>();
    var seals = 0;
    final runtime = await withHook(
      f,
      () => ++seals == 1 ? first.future : second.future,
    );
    try {
      final a = await f.edition('A'), b = await f.edition('B');
      final openingA = runtime.openLearning(a),
          openingB = runtime.openLearning(b);
      first.complete();
      await openingA;
      expect(f.engine.opens, isEmpty);
      second.complete();
      await real.until(() => f.engine.opens.isNotEmpty);
      expect(f.engine.opens.single.itemId, b.binding.learningVersionId);
      f.engine.load(f.engine.opens.last);
      await openingB;
      expect(f.engine.plays, 0);
    } finally {
      if (!first.isCompleted) first.complete();
      if (!second.isCompleted) second.complete();
      await closeKeepingEvidence(f, runtime);
    }
  });
  test(
    'detach while preview stop waits prevents every later formal Open',
    () async {
      final f = real.Fixture();
      await f.init();
      final stop = Completer<void>();
      final runtime = await withHook(f, () => stop.future);
      try {
        final version = await f.edition('detach-hook');
        final opening = runtime.openLearning(version);
        await runtime.detach();
        stop.complete();
        await opening;
        expect(f.engine.opens, isEmpty);
        expect(f.engine.plays, 0);
      } finally {
        if (!stop.isCompleted) stop.complete();
        await closeKeepingEvidence(f, runtime);
      }
    },
  );
}
