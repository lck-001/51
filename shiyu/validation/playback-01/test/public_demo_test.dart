// Headless real-Store and Widget contracts for the demo. Never opens media/native owner.
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:client_shell/client_shell.dart';
import 'package:learning_core/learning_core.dart';
import 'package:shiyu_playback_probe/public_demo_seed.dart';
import 'package:shiyu_playback_probe/public_demo_gate.dart';
import 'package:shiyu_playback_probe/android_public_demo_audio.dart';
import '../../../packages/client_shell/test/client_shell_test.dart' as real;

Future<Uint8List> provided()=>File('examples/public-example.wav').readAsBytes();
void main(){
 test('Android bundled public audio equals the declared provided WAV',()async{
  final audio=androidPublicExampleAudio();
  verifyPublicExample(audio);
  expect(audio,orderedEquals(await provided()));
 });
 testWidgets('explicit click imports real public example and mounts real production Shell',(tester)async{
  debugDefaultTargetPlatformOverride=TargetPlatform.windows;
  final h=(await tester.runAsync(()=>real.Harness.create(owner:'local-device-only')))!;var loads=0;LearningVersion? loaded;
  try{
   final audio=(await tester.runAsync(provided))!;
   await tester.pumpWidget(PublicDemoGate(load:()async{
    loads++;loaded=await loadPublicExample(materials:h.materials,learning:h.learning,audio:audio);
    return MaterialApp(debugShowCheckedModeBanner:false,theme:ShiyuClientTokens.lightTheme(),home:ShiyuClientShell(
      materials:h.materials,learning:h.learning,onOpenLearning:(_)async{}));
   },closeLoadedOwner:()async{}));
   await tester.pumpAndSettle();expect(loads,0);
   expect((await tester.runAsync(h.materials.listDrafts))!,isEmpty);
   expect(find.text('载入公开示例'),findsOneWidget);
   await tester.tap(find.byKey(const Key('load-public-example')));await real.drain(tester);
   expect(loads,1);expect(loaded!.state,LearningState.ready);expect(loaded!.sentences.single.english,demoEnglish);
   expect(loaded!.sentences.single.translation,demoChinese);expect(loaded!.media!.artifact.sha256,demoAudioSha256);
   expect((await tester.runAsync(h.materials.listDrafts))!.length,1);expect((await tester.runAsync(h.learning.listVersions))!.length,1);
   expect(find.textContaining('公开示例 · 新增分区'),findsWidgets);expect(find.text(demoDisclosure),findsOneWidget);
   await tester.tap(find.byKey(Key('learning-select-${loaded!.binding.learningVersionId}')));await real.drain(tester);
   expect(find.byKey(const Key('playback-controls')),findsOneWidget);expect(find.text('We'),findsWidgets);
   expect(find.text('我们只处理新增分区。'),findsWidgets);expect(tester.takeException(),isNull);
   // Reopen actual file stores: supplied bytes and persisted ready version survive.
   await tester.pumpWidget(const SizedBox.shrink());await tester.runAsync(h.reopen);
   final reread=(await tester.runAsync(()=>h.learning.readVersion(loaded!.binding.learningVersionId)))!;
   expect(reread.state,LearningState.ready);expect(reread.media!.artifact.sha256,demoAudioSha256);
   final rereadAudio=(await tester.runAsync(()=>h.materials.readArtifact(reread.media!.artifact)))!;verifyPublicExample(rereadAudio);
   await tester.runAsync(()async{await expectLater(loadPublicExample(materials:h.materials,learning:h.learning,audio:audio),throwsStateError);});
  }finally{await tester.pumpWidget(const SizedBox.shrink());await tester.runAsync(h.close);debugDefaultTargetPlatformOverride=null;}
 });
 testWidgets('corrupt audio fails before any real Store mutation',(tester)async{
  final h=(await tester.runAsync(()=>real.Harness.create(owner:'local-device-only')))!;
  try{final audio=Uint8List.fromList((await tester.runAsync(provided))!);audio[44]^=1;
   await tester.runAsync(()async{await expectLater(loadPublicExample(materials:h.materials,learning:h.learning,audio:audio),throwsStateError);});
   expect((await tester.runAsync(h.materials.listDrafts))!,isEmpty);expect((await tester.runAsync(h.learning.listVersions))!,isEmpty);
  }finally{await tester.runAsync(h.close);debugDefaultTargetPlatformOverride=null;}
 });
 testWidgets('failed explicit load cannot auto-retry or pretend production loaded',(tester)async{
  var calls=0;await tester.pumpWidget(PublicDemoGate(load:()async{calls++;throw StateError('controlled');},closeLoadedOwner:()async{}));
  await tester.pumpAndSettle();expect(calls,0);await tester.tap(find.byKey(const Key('load-public-example')));await tester.pumpAndSettle();
  expect(calls,1);expect(find.textContaining('示例载入未确认'),findsOneWidget);expect(find.byType(ShiyuClientShell),findsNothing);
  expect(tester.widget<FilledButton>(find.byKey(const Key('load-public-example'))).onPressed,isNull);
 });
}
