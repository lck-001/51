// Demo-only explicit consent/loading page; production Shell is supplied unchanged.
import 'package:material_ui/material_ui.dart';
import 'public_demo_seed.dart';
class PublicDemoGate extends StatefulWidget{
 const PublicDemoGate({super.key,required this.load,required this.closeLoadedOwner});
 final Future<Widget> Function() load;
 final Future<void> Function() closeLoadedOwner;
 @override State<PublicDemoGate> createState()=>_PublicDemoGateState();
}
class _PublicDemoGateState extends State<PublicDemoGate>{
 Widget? loaded;bool attempted=false,busy=false;String? failure;
 Future<void> start()async{
  if(attempted)return;
  setState((){attempted=true;busy=true;});
  try{final actual=await widget.load();if(mounted)setState((){loaded=actual;busy=false;});}
  catch(_){if(mounted)setState((){busy=false;failure='示例载入未确认，未开始播放。请关闭演示窗口后重试，普通资料未改动。';});}
 }
 @override Widget build(BuildContext context){
  if(loaded!=null){return Directionality(textDirection:TextDirection.ltr,child:Column(children:[
   ColoredBox(color:const Color(0xffEAF2FC),child:SizedBox(width:double.infinity,child:Padding(padding:const EdgeInsets.all(9),
    child:Text(demoDisclosure,textAlign:TextAlign.center,style:const TextStyle(fontSize:13,color:Color(0xff24558A)))))),
   Expanded(child:loaded!)]));}
  return MaterialApp(debugShowCheckedModeBanner:false,home:Scaffold(body:Center(child:ConstrainedBox(
   constraints:const BoxConstraints(maxWidth:620),child:Padding(padding:const EdgeInsets.all(32),child:Column(mainAxisSize:MainAxisSize.min,children:[
    const Text('拾语 · 公开示例体验',style:TextStyle(fontSize:28,fontWeight:FontWeight.w700)),const SizedBox(height:20),
    const Text(demoDisclosure,textAlign:TextAlign.center),const SizedBox(height:12),
    const Text('点击后在独立演示资料中载入一份已提供的中英学习内容和音频。随后可在学习页选择示例，主动播放、暂停、定位和点词。\n不访问你的普通资料；不调用云服务或生成新配音。词卡不代表专业发音评分或已完成复习。',textAlign:TextAlign.center),
    const SizedBox(height:24),FilledButton(key:const Key('load-public-example'),onPressed:attempted?null:start,
      child:Text(busy?'正在载入预置示例…':'载入公开示例')),
    if(failure!=null)...[const SizedBox(height:16),Text(failure!),TextButton(onPressed:widget.closeLoadedOwner,child:const Text('关闭演示'))],
   ]))))));
 }
}
