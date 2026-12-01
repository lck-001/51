# 拾语 Shiyu

把用户自己选择的材料变成英语听说练习。材料默认私有，不出售课程或学习包；目标覆盖 Android、iPhone、Windows、macOS。

当前处于技术预验证阶段：最新静态原型 v0.13 含 37 张手机与 4 张桌面画布；Windows 本机基础媒体闭环已验证；Android 0.0.3 测试包已构建并完成模拟器媒体修复验证，实机验证尚未完成。完整学习界面、生产后台及专业发音评测仍未实现。静态示例分数不是测评结果，转写文本相似度不能充当发音准确率。

## 目录

| 路径 | 内容 |
| --- | --- |
| `prototypes-v13/` | 当前原型、编辑/生成源码、单屏 HTML、示例屏幕图 |
| `validation/media-01/` | 可解析/分析的 Flutter 媒体实验及 Android、Windows runner 源码 |
| `validation/local-01/` | Python 标准库合成契约参考模型与回归测试 |
| `planning/` | 产品需求、架构/Agent/反馈方案及公开工具链元数据、实验工具源码 |
| `GLOSSARY.md` | 领域术语与状态边界 |
| `docs/reviews/` | M13播放评审、M14模拟器结果与修复/QA记录 |

只纳管可公开源码。真实素材、个人工作日报示例、原始助手记录、私有文档链接、设备映射、构建日志、SDK、签名密钥与安装包均不进入 Git。原始私有资料在本机及授权文档空间保留。

## 查看原型

直接打开 `prototypes-v13/index.html`，或在本目录执行：

```console
python -m http.server 8765 --bind 127.0.0.1
```

然后打开 `http://127.0.0.1:8765/prototypes-v13/index.html`。画布内数据、价格及连接状态为示例。重新生成当前画布：

```console
python prototypes-v13/build_design.py
```

## 本地契约检查

```console
python validation/local-01/run_checks.py
```

该模型使用合成身份、字典和内存锁，不能替代真实认证、PostgreSQL 事务、费用对账、容灾或设备验收。

## Flutter 媒体实验

采用 Flutter 3.50.0 / Dart 3.14.0，依赖版本见 `pubspec.lock`。建议在不含非 ASCII 字符的短路径检出；部分 Windows 原生着色器工具及旧 MSBuild 对路径存在限制。

```console
cd validation/media-01
flutter pub get
flutter analyze --no-pub
```

Windows 需要符合依赖要求的 C++ 工具链和 CMake（录音插件要求至少 3.23）；Android 需要兼容 JDK/SDK/NDK，工具版本见 `planning/media-v10/android-toolchain-metadata-v0.10.json`。Android SDK 使用前需由使用者接受 Google 许可。项目不自动修改全局 PATH、安装系统组件或接受许可证。

```console
flutter build windows --debug --no-pub
flutter build apk --debug --no-pub
```

操作摄像头/麦克风须由用户主动触发。当前是临时实验，文件列表不具备完整持久化；不要用它保存重要原件。生成原创合成测试素材：

```console
python make_fixtures.py
```

实验的统一后台暂停策略尚不能用于正式离屏听音。后台/锁屏、音频焦点、蓝牙、中断、低存储、其他设备及专业评测分别验收。

M13方案评审已收口，详见[联合结论](docs/reviews/M13-conclusion.md)。下一步是有限状态详细设计/验证，再按平台接入；本轮没有实现后台服务或添加系统权限。

## 工程流程

专家讨论 → 产品评审 → 需求立项/评审 → 各端方案与开发 → 人工验收 → 灰度 → 正式上线 → 反馈迭代。构建成功不等于实机通过，局部技术测试不等于整套产品验收。

`planning/media-*` 的脚本保留受控实验方法，不是默认安装入口；执行前先检查参数、目录、资源及显式授权开关。个人机器的授权不能随源码继承给其他使用者。

## 第三方依赖

保留 Flutter/Gradle 模板自身版权声明。依赖由其各自许可证约束；Dart 包的许可不能代表 libmpv/FFmpeg 等全部原生构件。正式分发前须完成原生依赖来源、维护版本、许可与通知文件复核。本仓库不附带 SDK 或第三方原生二进制安装包。

## M14 模拟器验证

官方 Android 模拟器已安装。0.0.3 修复 Android 视频输出、返回前台刷新和旧提示覆盖，并加入有序退出；最新证据见 [修复与回归记录](docs/reviews/M14-media-fixes.md)、[独立QA复核](docs/reviews/M14-fix-qa.md)。[首轮失败记录](docs/reviews/M14-emulator-results.md)保留为历史，不代表最新版状态。本实验不等于完整产品或真机验收；后续推进 M13 状态模块。

## 后台开发与原生接入更新

播放策略模块52项独立回归已过，Android有限后台链路和Windows隐藏静音原生回归已分别收口。见 [策略验证](docs/reviews/M13-state-validation.md)、[Android实际记录](docs/reviews/M15-android-native-results.md)、[Windows后台记录](docs/reviews/M15-windows-background-results.md)。真实锁屏/媒体键/音质与四端实机仍未验，不操作用户主界面进行自动验收。下一包是 [材料持久化与受限送入](docs/reviews/M16-first-user-flow-workpack.md)，不是继续堆媒体实验。

## M16 业务纵切

[材料与送入验证](docs/reviews/M16-local-flow-results.md)：本地材料缓存30项、受限接收/版本及localhost HTTP37项通过。专业Speech离线34项通过但云请求0；[免费资源方案](docs/reviews/M16-free-speech-resource-plan.md)仍需本人核对F0/额度与开通。SQLite只用于验证，PG/真实身份/真实外部Agent及学习生成没有冒称接通。

## 学习页面与版本化播放串接

当前业务代码由以下本地包组成；它们保留已确认的 v0.13 布局和单独的原生宿主生命周期：

- [learning_core](packages/learning_core/README.md)：固定学习版本、句锚点、来源与暂停续学位置；25项文件/进程测试通过。
- [learning_playback](packages/learning_playback/README.md)：校验媒体缓存、等待实际加载后恢复同版位置；独立22项测试通过。
- [client_shell](packages/client_shell/README.md)：材料输入与确认、阅读、播放控制、紧凑底部词卡及系统返回/未保存保护；12项无窗口 Widget 测试通过。
- [client_runtime](packages/client_runtime/README.md)：把页面回调接到真实存储与播放协调器；9项独立回调/文件集成测试通过。

原生组装、Windows 隐藏播放链与 Android 材料保存/系统返回已有 [M18 限定验证](docs/reviews/M18-client-flow-results.md)。真实英语生成/配音/专业纠音和整产品人工验收仍未完成，不是生产可交付声明。缺少词典、生成或评测服务时显示未接入，不用合成样例冒充真实功能。

## 生成任务与无需账号的后续研发

[M19 本地生成任务](services/backend/GENERATION_VALIDATION.md) 完成持久创建/查询/取消、幂等、预算与调用上限、未知结果保护和私有制品清单；生成相关 23 项、后端完整 60 项回归通过。执行 Adapter 仅为 fixture，默认 blocked，不调用真实供应商、不导入 Dart 学习版，不代表已能翻译配音。

用户暂不开通云账号，[M20 TXT/DOCX 导入](docs/reviews/M20-material-import-results.md) 已完成限定工程验收：原文预览/校对、私有来源与草稿、确认与重启，Android真实SAF验证及Windows构建；未宣称所有格式或四端人验完成。

下一优先项为 [外部助手到学习内容](docs/reviews/M19B-external-assistant-learning-workpack.md)：先评审持久候选、真实来源与确认幂等，再实施受限桥接；[PPTX](docs/reviews/M21-pptx-import-workpack.md) 与 PDF 保留队列。未经核验的来源声明、无音频的文本或测试静音不冒充听力/发音效果。

## C3 本机助手与媒体界面（当前阶段）

受限媒体通道与 SDK 已完成各自验收；[Windows 私有存储工厂](docs/reviews/C3-G1B-storage-factory-results.md)接入同一组材料、学习、缓存和关闭链。[双许可授权与媒体候选界面](docs/reviews/C3-G2-assistant-media-ui-results.md)通过固定源码的独立 50 项 Widget/FileStore 检查：原文读取与音频接收分别授权，确认后不自动选中或播放，保留底部词卡及大字小屏可访问性。

[G3 Windows组合记录](docs/reviews/C3-G3-windows-integration-results.md)补充实际代理/SDK/同Store媒体链、同A重开、静音播放和窗口关闭：专用v4的空资料与完整合成链路均自然exit0，四组运行证据及实物已通过独立有限验收。下一步准备普通Windows人工体验包；专用探针不等于普通界面验收，不外推四端、真实生成或专业发音评测。未合并主分支或发布。

## 2026-11-25 普通客户端自验

[实际功能验收](docs/reviews/QA-20261125-functional-acceptance.md)：普通Windows真实渲染控件的材料、版本、许可、候选和静音播放链已实测；Android真实系统选择器暴露暂存目录错配P1，修复后TXT/DOCX、空文件、取消和冷启来源校验通过。仍有顶部视觉与Windows后台前台异常，完整自动学习、评分、复习看板等尚未接通；整体产品不判通过，未灰度或上线。

[顶部视觉修复](docs/reviews/QA-20261125-preview-banner-fix.md)已完成展示层独立复核、74项相关回归和Android实际横竖屏/大字/导入冷启验证。Windows后台隔离仍待安全方案实证，不能把此布局修复当作其已解决；核心英语与真实朗读方案保持单列评审。

[普通UI启动门与资源保留](docs/reviews/QA-20261126-ordinary-ui-startup-gates.md)增加Debug限定的非输入Desktop/fresh资料校验及失败持有链，最终相关headless合并回归110项通过；完整App构建与真实普通界面尚待准入，不把pure或dummy结果当整产品验收。

## 2026-11-27 材料编辑保护

[未保存保护与编辑页返回入口](docs/reviews/QA-20261127-material-edit-protection.md)修复材料页新增静默清空输入，并补齐材料编辑页的可见返回入口；原有导航与阅读返回保持。最终58项界面、119项关联headless回归通过。新版原生包及真实录入／保存／返回仍需继续验证，不宣称完整产品交付。

[编辑表单的键盘顺序](docs/reviews/QA-20261127-editor-keyboard-traversal.md)修复默认视口下 Tab 从正文跳到底栏的问题，限定编辑列表使用局部控件顺序。新增键盘回归纳入后，client_shell 完整64项、playback关联119项及静态分析通过。新版原生包待重建复验；保存后焦点可见性继续单列处理。

[编辑动作焦点可见性](docs/reviews/QA-20261127-editor-action-visibility.md)补齐反向遍历及保存状态增高时按钮被底栏遮挡的问题，仅对当前已选中的保存、确认动作做一次受范围约束的滚动。原64项、新增8项仓库可见性回归及119项关联回归、格式和分析通过；新包与真实材料链仍待复验。

## 2026-11-30 候选朗读准备

[CV1 N1](docs/reviews/CV1-N1-narration-preparation.md)增加同一学习权威内的朗读准备、不可变快照登记、授权与取消、显式文字确认及安全迁移；145 项关联验证通过，固定编码另有 37 项已通过。N1交付时尚待真实结果接入，后续N2进展见下节；没有合并主分支或发布。

## 2026-11-30 真实朗读结果与固定学习版

[CV1 N2](docs/reviews/CV1-N2-real-public-narration-results.md)已用新建公开材料实际完成校对、fresh worker、真实 WAV 登记、结果绑定、一次 ready 确认及同版暂停位置重开核对。245 项关联检查通过，另有实际链路独立复核。普通 App 的通用私料资源仍默认未接入；下一项接原型的试听/确认界面及同版播放，人工听感、专业评分与四端完整验收继续单列。

## 2026-12-01 普通客户端试听与确认接线

[N3限定机制记录](docs/reviews/CV1-N3-client-narration-preview-mechanisms.md)接入真实候选状态与确认前只读试听、同播放器互斥、改稿封停、一次确认及同版暂停恢复；界面全套87项与独立真实Store/播放器机制检查通过。当前在准备准确普通客户端入口的新Windows/Android候选，provider默认未接入，真实平台及集中人工验收不由Widget或替身结果代替。
