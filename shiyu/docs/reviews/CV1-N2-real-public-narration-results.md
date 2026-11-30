# CV1 N2：同一公开材料的真实朗读与一次确认

日期：2026-11-30。完成范围：一份新建公开合成材料的真实 file-only 朗读、结果绑定、唯一 ready 学习版与重开核对。该结论经独立架构、产品和运行资料复核；不代表普通 App 界面或整个产品交付。

## 实际结果

新建原文“我们只处理新增分区。”，候选初稿为 `We only process new partitions.`，明确校对保存为 `We process only new partitions.`，形成修订2、英文 epoch1。prepare 登记快照与授权后，由拥有者启动一个新运行；实际 helper、准入、请求哈希和结果之间有独立因果记录。

实际唯一 Enabled Zira/en-US 在私有输出流上生成 PCM WAV；独立读取结果为 88,204 字节、44,080 帧、2.755 秒、30,799 个非零样本。新 run 输出、runner 副本与 Material blob 逐字节相同。此次结果可与此前固定句生成相同哈希，但本次使用新的运行及原始句柄终态证据，未重新挂接旧文件。

结果 attached 时正式学习版仍为0。一次显式确认后只有一个 ready 固定版，媒体来源为独立 `localOsTts`，文字保留 external 供稿与校对来源。相同 ACK 重放、重开后的版本、音频与500毫秒暂停位置一致。helper、输出流、job、Desktop、broker、Dart runner 与存储关闭链均有终态记录；原 broker 会话自然退出0，全程未播放。

本次候选使用受控拥有者入口；未声称认证了外部助手品牌或新增实际 SDK 链路。前阶段的外部 SDK 证据单独保留，不能拼接成本次同一次运行。

## 代码与合同

Learning schema5 是候选、授权、结果、绑定和 ACK 的唯一权威。升级归档两份 schema4 原字节，保留 scope、英文 epoch、历史日志、固定版本、暂停进度及 textOnly ACK。新旧格式混合或未完成运行恢复时持久 hold，不自动重发 worker、降级或重建 scope。

拥有者可注入 `NarrationWorker` 并调用具体 Store 的 `runNarration`，外部助手不能提交 result JSON 或直接创建本机媒体来源。结果依次经过 Learning intent、离队 Material 登记与 Learning 重入校验；确认再次读取真实音频、重新检查 CAS，并在一次提交内创建版本、候选确认链接与 ready ACK。并发同请求确认回到同一固定版。

AppOwner 同步退役并等待已接纳 worker 与写者。终态不完整或 run/build 不匹配时，即使 worker 方法已返回，也保留强引用、原错误及 pending lifetime，不释放权威。历史回执、当前适用性与真实 worker 终态分别展示。

实际 Windows 能力通过经过源审的临时 loopback broker 接入。它只绑定127.0.0.1，使用不落盘的临时 capability，仅接 Root 批准的完整请求一次；broker 来源和原工具会话保持绑定。普通 App 不自动配置此能力，通用私料默认 Unavailable。Core 不启动 Windows 窗口或引擎；已审 helper 负责真实 native 句柄及文件输出。

## 验证

245项去重后的关联检查通过：

| 范围 | 通过数 |
| --- | ---: |
| Core 运行、确认、完整性及原操作/Unavailable | 38 |
| 纯 execution 类型 | 10 |
| 独立恢复、scope、ACK，含真实旧 writer/reader | 35 |
| 固定版本、候选、B2及媒体接缝 | 65 |
| 原规范编码与向量 | 37 |
| AppOwner存储/关闭与候选 Widget | 50 |
| fake loopback与broker协议 | 10 |

另外对实际闭环独立检查60项链路关系及16个底层源码/映像 pin。实际执行后，运行适配稿和测试仅在保留原稿后修正两处无行为 lint；相应协议测试再次自然退出0，静态分析通过，未为此重复合成。

原失败保留：早期协议断言已打印通过但未发送 HTTP 请求未释放，实际进程未退出，按生命周期失败记录；修复 abort 后自然退出。新增媒体来源遗漏旧界面的穷尽 switch 导致编译失败，补齐“本机朗读”标签后13项候选界面测试通过。纯测试的未知终态子程序没有真实 native 资源，在证明 pending 后显式自退出；该测试退出不是生产恢复机制。

## 下一项

接入已确认原型的朗读准备、试听/确认状态与同版播放位置，先做可操作的普通客户端闭环，再进行 Windows 与 Android 模拟器的限定验证。原布局、底部紧凑词卡和导航保持；避免将内部技术字段放入产品操作。

本次没有验证人工听感、口语自然度、通用私料的离线网络行为、专业发音评分、视频、复习看板或四端完整体验。引擎网络行为仍为 Unknown；没有新增账号、费用、下载、默认声线修改、主机播放、合并 main 或发布。
