// Actual runtime/coordinator/PlaybackController/Shell with real temporary stores.
// Engine/system observation adapters only; no Native, App, SDK or audio.
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:playback_core/playback_core.dart';

import 'runtime_integration_test.dart' as real;
import '../../client_shell/test/client_shell_test.dart' as widgetIo;

// This adapter reports the requested observed seek position explicitly;
// a submitted Seek Future alone is never used as confirmation.
class SettlingEngine extends real.TestEngine {
  @override
  Future<void> seek(
    Duration position,
    PlaybackToken token,
    int requestId,
  ) async {
    stream.add(
      EngineSeekSettled(token, requestId: requestId, position: position),
    );
  }
}

class SettlingFixture extends real.Fixture {
  @override
  final engine = SettlingEngine();
}

void main() {
  for (final foreground in [true, false]) {
    testWidgets(
      'actual runtime reader restore raw host false foreground=$foreground',
      (tester) async {
        final f = SettlingFixture();
        await tester.runAsync(f.init);
        final version = (await tester.runAsync(
          () => f.edition('Host policy'),
        ))!;
        try {
          tester.view.physicalSize = const Size(390, 844);
          tester.view.devicePixelRatio = 1;
          await tester.pumpWidget(MaterialApp(home: f.shell));
          await widgetIo.drain(tester);
          // Run the actual rendered Widget callback in the fixture's real IO zone.
          // The test fake clock must not own file/cache scheduler work.
          await tester.runAsync(() async {
            tester
                .widget<ListTile>(
                  find.byKey(
                    Key('learning-select-${version.binding.learningVersionId}'),
                  ),
                )
                .onTap!();
            await real.until(() => f.engine.opens.isNotEmpty);
            f.engine.load(f.engine.opens.last);
            await real.until(
              () => f.runtime.playbackView.value.snapshot != null,
            );
          });
          await widgetIo.drain(tester);
          await tester.runAsync(() async {
            f.engine.stream.add(
              EngineProgress(
                f.core.current.token,
                position: const Duration(milliseconds: 2029),
              ),
            );
            expect(
              await f.coordinator.suspendForReadOnly(preserveProgress: true),
              isTrue,
            );
            expect(
              (await f.learning.restoreProgress(
                version.binding.learningVersionId,
              ))!.position,
              const Duration(milliseconds: 2029),
            );
          });
          // A different observed item models the app-owned preview occupying the one player.
          await tester.runAsync(
            () => f.core.dispatch(
              Open(
                PlaybackItem(
                  ownerId: f.materials.trustedOwnerId,
                  itemId: 'synthetic-preview-only',
                  itemRevision: 'fixture',
                  kind: MediaKind.audio,
                ),
              ),
            ),
          );
          f.engine.load(f.engine.opens.last);
          f.system.stream.add(
            ForegroundChanged(f.core.current.token, foreground),
          );
          await widgetIo.drain(tester);
          expect(f.runtime.playbackView.value.snapshot, isNull);
          final before = f.engine.opens.length;
          await tester.runAsync(() async {
            tester
                .widget<OutlinedButton>(
                  find.byKey(const Key('reader-resume-learning')),
                )
                .onPressed!();
            await real.until(() => f.engine.opens.length > before);
            final restored = f.engine.opens.last;
            f.engine.load(restored);
            f.engine.stream.add(
              EngineProgress(
                restored,
                position: const Duration(milliseconds: 2029),
              ),
            );
            await real.until(
              () => f.runtime.playbackView.value.snapshot != null,
            );
          });
          await widgetIo.drain(tester);
          final snapshot = f.runtime.playbackView.value.snapshot!;
          expect(
            f.runtime.playbackView.value.learningVersionId,
            version.binding.learningVersionId,
          );
          expect(snapshot.token, f.coordinator.current.token);
          expect(snapshot.item!.itemId, version.binding.learningVersionId);
          expect(snapshot.hostReady, isFalse);
          expect(snapshot.foreground, foreground);
          expect(snapshot.actual, PlaybackActual.paused);
          expect(snapshot.position, const Duration(milliseconds: 2029));
          expect(snapshot.pendingSeek, isNull);
          expect(snapshot.error, isNull);
          expect(snapshot.engineAvailable, isTrue);
          expect(f.engine.plays, 0);
          if (foreground) {
            expect(find.text('已恢复当前版本，保持暂停。'), findsOneWidget);
            expect(find.textContaining('音频尚未确认打开'), findsNothing);
            expect(
              find.byKey(const Key('reader-resume-learning')),
              findsNothing,
            );
          } else {
            expect(find.text('已恢复当前版本，保持暂停。'), findsNothing);
            expect(find.textContaining('音频尚未确认打开'), findsOneWidget);
            expect(
              find.byKey(const Key('reader-resume-learning')),
              findsOneWidget,
            );
          }
          expect(tester.takeException(), isNull);
        } finally {
          await tester.pumpWidget(const SizedBox());
          await tester.runAsync(f.close);
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        }
      },
      variant: TargetPlatformVariant.only(TargetPlatform.windows),
    );
  }
}
