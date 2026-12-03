// Separate demo entry. Ordinary client_main.dart stays byte-for-byte unchanged.
import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';
import 'package:path_provider/path_provider.dart';
import 'client_application.dart';
import 'client_startup_retention.dart';
import 'public_demo_gate.dart';
import 'public_demo_seed.dart';
import 'android_public_demo_audio.dart';

void main(){
 WidgetsFlutterBinding.ensureInitialized();
 ClientApplicationOwner? owner;ClientStartupAttempt? attempt;
 Future<Widget> load()async{
  // All bytes are checked BEFORE native owner/media initialization or Store writes.
  final audio=Platform.isAndroid ? androidPublicExampleAudio() : await File('${File(Platform.resolvedExecutable).parent.path}/examples/public-example.wav').readAsBytes();
  verifyPublicExample(audio);
  final support=await getApplicationSupportDirectory();
  final nonce=List.generate(12,(_)=>Random.secure().nextInt(16).toRadixString(16)).join();
  final root=Directory('${support.path}/shiyu_public_demo_v1_$nonce');
  if(await FileSystemEntity.type(root.path,followLinks:false)!=FileSystemEntityType.notFound){
    throw StateError('演示目录已存在，未使用任何现有资料。');
  }
  final current=ClientStartupAttempt();attempt=current;
  try{
   current.mediaLibraryAttempted=true;MediaKit.ensureInitialized();current.mediaLibraryReturned=true;
   owner=await current.observe(ClientStartupOperation.ownerOpen,
     ClientApplicationOwner.open(root:root,startupAttempt:current));
   final actual=owner!;
   await loadPublicExample(materials:actual.materials,learning:actual.learning,audio:audio);
   actual.notice.value='预置中英和音频已载入：选择公开示例后可主动播放、暂停与定位。';
   return ShiyuLocalClient(owner:actual); // same production owner/runtime/host/reader/player
  }catch(error,stack){
   // Keep the real owner (or original startup retention token) until its normal close.
   // Never swap roots, reinitialize a player, retry import, or force process exit.
   if(owner==null){current.fail(error,stack);unawaited(current.holdResident());}
   rethrow;
  }
 }
 runApp(PublicDemoGate(load:load,closeLoadedOwner:()async{
   final actual=owner;if(actual!=null)await actual.uiRequestExit();
   // If startup remained unknown without an owner, only the original retained
   // startup path is authoritative; this UI cannot force-close its resources.
   if(actual==null&&attempt!=null)unawaited(attempt!.holdResident());
 }));
}
