// Offline generation through the exact Flutter tool's own injectPlugins API.
// No pub resolution, Gradle, downloads, launch, SDK alteration or hand-written Java.
import 'dart:convert';
import 'dart:io' as io;
import 'package:crypto/crypto.dart';
import 'package:file/file.dart';
import 'package:file/local.dart';
import 'package:platform/platform.dart';
import 'package:flutter_tools/src/base/context.dart';
import 'package:flutter_tools/src/base/logger.dart';
import 'package:flutter_tools/src/base/template.dart';
import 'package:flutter_tools/src/isolated/mustache_template.dart';
import 'package:flutter_tools/src/flutter_plugins.dart';
import 'package:flutter_tools/src/platform_plugins.dart';
import 'package:flutter_tools/src/project.dart';
String digest(io.File file)=>sha256.convert(file.readAsBytesSync()).toString();
Future<void> main(List<String> args) async {
  if(args.length!=2)throw ArgumentError('project-root and new report path required');
  final root=io.Directory(args[0]).absolute;
  final report=io.File(args[1]).absolute;
  if(report.existsSync())throw StateError('preserve earlier generator report');
  final pins=<String,String>{};
  for(final rel in ['pubspec.yaml','pubspec.lock','.dart_tool/package_config.json','.dart_tool/package_graph.json','.flutter-plugins-dependencies']) {
    final file=io.File('${root.path}/$rel');
    if(!file.existsSync())throw StateError('pre-resolved pinned input missing: $rel');
    pins[rel]=digest(file);
  }
  final fs=const LocalFileSystem();final logger=BufferLogger.test();
  await context.run<void>(name:'offline-official-Android-registrant',overrides:<Type,Generator>{
    FileSystem:()=>fs,Platform:()=>const LocalPlatform(),Logger:()=>logger,
    TemplateRenderer:()=>const MustacheTemplateRenderer(),
  },body:() async {
    final project=FlutterProjectFactory(logger:logger,fileSystem:fs).fromDirectory(fs.directory(root.path));
    final plugins=await findPlugins(project,logger:logger);
    final expected=<String>[];
    for(final resolution in resolvePlatformImplementation(plugins,selectDartPluginsOnly:false)) {
      if(resolution.platform!='android')continue;
      final plugin=resolution.plugin.platforms['android']! as AndroidPlugin;
      if(!plugin.hasMethodChannel())continue;
      final metadata=plugin.toMap();
      if(metadata['supportsEmbeddingV2']!=true)throw StateError('unsupported native plugin: ${plugin.name}');
      expected.add('${plugin.package}.${plugin.pluginClass}');
    }
    expected.sort();
    await injectPlugins(project,releaseMode:false,androidPlatform:true);
    final generated=io.File('${root.path}/android/app/src/main/java/io/flutter/plugins/GeneratedPluginRegistrant.java');
    final text=generated.readAsStringSync();
    final actual=RegExp(r'flutterEngine\.getPlugins\(\)\.add\(new ([A-Za-z0-9_.]+)\(\)\);').allMatches(text).map((m)=>m.group(1)!).toList()..sort();
    if(jsonEncode(actual)!=jsonEncode(expected) || expected.isEmpty)throw StateError('official Java does not register every resolved native plugin');
    for(final entry in pins.entries)if(digest(io.File('${root.path}/${entry.key}'))!=entry.value)throw StateError('pinned dependency input modified: ${entry.key}');
    report.parent.createSync(recursive:true);
    report.writeAsStringSync('${const JsonEncoder.withIndent('  ').convert(<String,Object>{
      'generator':'Flutter injectPlugins(androidPlatform:true, releaseMode:false)',
      'project':root.path,'generatedJava':generated.path,'generatedJavaSHA256':digest(generated),
      'nativePluginClasses':actual,'pinnedInputsUnchanged':pins,
      'pubResolutionExecuted':false,'SDKModified':false,'downloads':0,'AppOrDeviceExecuted':false,
    })}\n',flush:true);
    io.stdout.writeln(jsonEncode({'officialNativePluginCount':actual.length,'generatedJavaSHA256':digest(generated),'pinnedInputsUnchanged':true}));
  });
}
