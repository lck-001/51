// Independent demo-only public input importer. No providers, native players or network.
import 'dart:typed_data';
import 'package:crypto/crypto.dart';
import 'package:learning_core/learning_core.dart';
import 'package:material_core/material_core.dart';

const demoAudioSha256='ef6c5267ac9d2a3dfc1d1074fe06afcdb72300748c4abddbc118f304f403b44c';
const demoAudioBytes=88204;
const demoDurationMs=2755;
const demoEnglish='We process only new partitions.';
const demoChinese='我们只处理新增分区。';
const demoDisclosure='预置公开示例 · 中英及音频已提供，非自动翻译、非新合成';

void verifyPublicExample(Uint8List bytes){
  if(bytes.length!=demoAudioBytes||sha256.convert(bytes).toString()!=demoAudioSha256){
    throw StateError('公开示例音频不完整或校验不符，未载入。');
  }
}
Future<LearningVersion> loadPublicExample({required MaterialStore materials,
  required LearningStore learning,required Uint8List audio})async{
  verifyPublicExample(audio);
  if(materials.trustedOwnerId!='local-device-only'||learning.trustedOwnerId!='local-device-only'||
      (await materials.listDrafts()).isNotEmpty||(await learning.listVersions()).isNotEmpty){
    throw StateError('演示只允许写入新建的独立资料目录。');
  }
  final draft=await materials.createDraft(title:'公开示例 · 新增分区',text:demoChinese);
  final fixed=await materials.confirmVersion(materialId:draft.materialId,expectedRevision:draft.revision);
  final artifact=await materials.importArtifact(audio);
  return learning.createVersion(materialVersionId:fixed.versionId,
    sentences:const[LearningSentenceInput(english:demoEnglish,translation:demoChinese)],
    textProvenance:const ContentProvenance(origin:ContentOrigin.manual,reference:'preprovided-public-demo-text-v1'),
    media:LearningMediaInput(artifact:artifact,
      provenance:const ContentProvenance(origin:ContentOrigin.manual,reference:'preprovided-public-demo-audio-v1'),
      timings:const[SentenceTiming(sentenceIndex:0,startMs:0,endMs:demoDurationMs)]));
}
