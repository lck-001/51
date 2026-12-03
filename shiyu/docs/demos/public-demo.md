# 公开示例入口

普通 `lib/client_main.dart` 不变。独立入口为 `lib/client_demo_main.dart`。
用户点击“载入公开示例”后，校验已提供的音频，在新建的独立演示目录中通过
真实 Core API 导入中英文本与音频，再使用原生产 Owner、Runtime、Shell 和播放器。
这不是自动翻译或新合成，不调用 A/B SDK 或云服务；IPA、专业评分、复习不在完成范围。

每次载入会创建新的演示目录。测试中的重开是同一 Store 目录的持久性验证，
不表示这个独立示例入口会跨进程自动恢复到上一次演示目录。

`examples/public-example.wav` 是已提供的公开合成教学样例，不是真人录音。
SHA256 为 `ef6c5267ac9d2a3dfc1d1074fe06afcdb72300748c4abddbc118f304f403b44c`，
88204 字节，16kHz、单声道 PCM16，2755ms。公开文本、格式和预提供声明见相邻 manifest。
构建、测试和“载入示例”都不重新生成这份音频。

## 测试

在 `validation/playback-01` 使用已有依赖环境执行：

```text
flutter test --no-pub test/public_demo_test.dart
```

测试保留三项已审契约，并检查 Android 内置音频与公开 WAV 的字节一致性：显式点击后真实 Store 导入、重开与生产 Shell 读数；
坏音频零写入和重复载入拒绝；失败不自动重试。只使用新建 owned 临时目录，
不打开普通资料或内部验证 profile，不实例化 Native Owner、播放器或 TTS。
这些 Widget/Store 结果不等于桌面声音或跨机验收。

## Windows 构建

先准备已有 Flutter/Dart、锁定依赖和 Windows C++ 工具链；不修改 `pubspec.lock`。
可在 `tool` 执行 `build_public_demo.ps1 -FlutterSdk <已有SDK> -Mode Release`，
或在全新独立构建目录中用相同 target 和五项 `SHIYU_* = false` 普通门构建。
Native CMake `SHIYU_UI_VALIDATION_ONLY` 必须为 OFF，不能复用内部验证的 ON 缓存。
脚本只执行标准构建和提供音频复制，不启动 App、安装 SDK、执行 pub get 或做失败兜底。

必须保留完整 DLL/data/tools 目录，并将音频和 manifest 放在包根 `examples` 下。
普通代理工具仍按既有 Agent 打包流程提供，示例加载不使用该代理。
Release 包需单独核实际 AOT、即时 DLL 依赖和 Release VC Runtime，不能把 Release 构建当成任何电脑已运行。
本机静态资产工具若失败，应保留原失败记录另审离线分步构建，不能改 SDK 或把失败称为通过。

实际演示由用户主动启动、载入、选择条目并播放/暂停/定位。此文件不授权自动启动、声音或外部分享。

## Android 独立演示包

相同入口在 Android 只会在主动载入时解码 `android_public_demo_audio.dart`，
字节必须与公开样例 SHA 完全一致。普通 Android 包的 applicationId 和入口保持不变。
在独立临时构建副本应用 `demo/android-public-demo-only.patch` 后，以
`lib/client_demo_main.dart` 为目标构建 ARM64 包；该补丁只给演示副本使用 `.demo`
applicationId、“拾语公开示例”标签和原 MainActivity 全名，不能应用到普通工作树。
当前 APK 的静态验证与 Store/Widget 结果不等于手机 Native 播放或听感验收。
