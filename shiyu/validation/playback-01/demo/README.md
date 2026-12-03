# 独立公开示例 target

该入口基于 commit 50e168fa7f6626ff9a02d8e669b6c89eba07dacc。本目录提供独立演示构建的包装补丁，不含日志、SDK、密钥、profile、build输出或本机绝对路径。已交APK的来源以各自产物冻结记录为准。

共用入口为 lib/client_demo_main.dart，Win/Android共用 public_demo_gate.dart 与 public_demo_seed.dart。Android分支仅在显式点击后的load中解码 android_public_demo_audio.dart，再按同ef6 SHA校验；Windows仍从打包目录 examples/public-example.wav 读同一公开音频。88204字节为已提供素材，非新合成；Core变更仅createDraft/confirmVersion/importArtifact/createVersion manual provenance。

源码包括lib内4文件、examples/public-example.wav、test/public_demo_test.dart、demo/android-public-demo-only.patch与本说明。WAV与Base64均锁定ef6c5267ac9d2a3dfc1d1074fe06afcdb72300748c4abddbc118f304f403b44c；保留两者用于直接核验，不引入生成器/依赖/新SDK。

普通client_main.dart与默认Android applicationId必须原样。Android打包补丁只用于独立临时demo项目副本，绝不能直接应用到普通版工作树。该补丁只设置.demo独立applicationId、拾语公开示例label、显式原MainActivity全名；生产Owner/Runtime/Reader/Player、普通profile与原资料均不改。不要为当前交付引入flavor重构。

独立副本的构建目标为 lib/client_demo_main.dart、android-arm64/debug；使用当前已齐缓存与离线/拒网边界，输出单独demo APK。Windows构建同target后把原WAV放在exe同级examples目录。锁文件原字节，禁止pub升级/下载。

test/public_demo_test.dart使用仓库相对路径和既有owned Harness。仓库版本4项实际通过：Android内置音频与公开文件逐字节一致；显式载入的真实Store/生产Shell与同目录重开；坏音频零写入及重复拒绝；失败不自动重试。测试运行在独立临时目录，只用静态test-assets，不复制旧kernel；测试IPC允许localhost/127.0.0.1/::1，外部仍拒网。这不等于Native Owner、手机或有声播放验收。

每次载入都会创建新演示目录。Store同目录重开验证不代表示例入口跨进程自动找到上次的演示目录。

示例不调用云服务/生成新翻译或配音，不代表IPA、专业发音评分或已完成复习。Native手机播放仍须用户自己的设备实际体验。
