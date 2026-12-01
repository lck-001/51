# N3 受控平台验证入口

2026-12-01。这些增量只用于对同一普通客户端实施新根下的限定平台验收，不替代正式产品入口、真实 provider 或人工听感。机制代码基线08096d9的普通Windows/Android包已分别封存，新增验证构建须另记来源、flags与产物哈希。

## Windows

原有 Native 与 Dart ValidationOnly 双门保持。验证base闭白名单从 `.ui-runs` 增加且仅增加固定的 `.ui-runs-n3`，用于保留旧actual根和旧anchor；没有任意root参数。原workspace parent、物理identity、owner/ACL、anchor/intent摘要、profileAbsent、private非input Desktop及五个封闭启动参数检查全部保持。普通模式根不变。

原有wire/root/gate与新增Dart向量16项、新生产表达式提取的纯C++15项、原纯C++67项通过；公开生成器可从实际guard生成临时头文件，拒绝缺失、多命中或额外语法，stdlib测试不调用Win32、COM或Flutter。生成器本身3项失败反例通过。私有程序与metadata合同另有13项纯检查，但不等于真实UI actor或进程已执行。

普通包必须Native OFF、Dart OFF；专用后台验证包必须Native ON、Dart ON。编译成功但两门不一致的初始产物已拒作候选并保存EXE、kernel和构建配置。普通和验证包分别封存，不能混称。

## Android

同一 `lib/client_main.dart` 增加编译期限定分支：`SHIYU_N3_ANDROID_VALIDATION_ONLY` 默认false，启用时必须debug、Android以及严格 `n3-` 加32位小写十六进制scope；guard先于Widgets/MediaKit。普通及Windows未启用分支的路径保持。

验证profile只在本AppSupport下的该scope。Root在owner打开前捕获fresh事实；通过正常Material/Core API明确送入一条原创中文及已提供英文候选，provider仍默认Unavailable，正式学习版0，不调用翻译、语音或评分。它是可操作的受控候选，不是Android外部Agent接入证明。

首次准入检查新初始化空业务，再先admission、后正常source/candidate、最后闭合收据；重开同scope只核原始不可变来源与候选链接，不重复送入、回滚校对、重建版本、修复hold或复制manifest。失败沿原startup保权路径，不换根或显示伪成功。

helper真实Store专项13项与静态检查通过，覆盖并发幂等、已保存校对/明确partial保留、错scope/平台/provider拒绝、损坏/pending/hold及跨Store半提交。上述pure平台参数测试不等于设备运行。

## 产物与执行门

普通Android候选的Flutter引擎仅x86_64。插件附带其他ABI的库不能当作ARM手机已支持；不连接用户手机。AVD必须新userdata、新scope、隐藏无声，明确本次ADB路由与原进程/句柄，不能复用旧M14 userdata或擅自fallback默认服务。实际启动前仍需Root冻结source、image、scope和操作范围；未知资源保原件与权威，不用超时当停止。

所有平台验证仍不合并main、不灰度或上线，不扩大私有材料、账号、云费、SDK版本、主桌面输入/激活或有声范围。
