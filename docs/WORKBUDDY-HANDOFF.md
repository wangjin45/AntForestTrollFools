# 交接说明：蚂蚁森林 iOS 移植项目

> 把这份文件整段粘贴给另一个 AI 助手，即可让它接手。信息自包含，不需要额外上下文。

---

## 一、目标

把 Android Xposed 模块 **Sesame-GR**（<https://github.com/Dragon813/Sesame-GR>，GPL-3.0）
里面的业务功能，移植到 iOS 越狱插件 **AntForestTrollFools**（<https://github.com/walt-chenp/AntForestTrollFools>，MIT），
最终产物是一个可注入支付宝的 **`.dylib`**（arm64 + arm64e，最低 iOS 14）。

当前工作副本：`D:\dsh-test\_src\AntForestTrollFools`（分支 `clean-main`，跟踪 `origin/main`）。
产物仓库：`https://github.com/wangjin45/AntForestTrollFools`（public）。

许可证：上游 GPL-3.0，合并分发整体必须按 GPL-3.0 发布。

---

## 二、构建方式（已经跑通）

本机是 Windows，**没有 clang、没有 iOS SDK、没有 WSL**，无法本地编译。

已验证可用的云端构建：**Codemagic**（免费额度，macOS M2，约 1 分 30 秒）。
配置文件 `codemagic.yaml` 在仓库根目录，workflow 名 `antforest-dylib`，
产物在构建页 `Build artifacts` 里下载。

- GitHub Actions **不可用**：该账号拿不到 macOS 运行器（macos-14 报 not supported，
  macos-13/15 永久排队），但 ubuntu 运行器正常，已用 `diag.yml` 验证。
- 推送命令（网络不稳，常需重试）：
  `git -c http.sslBackend=openssl push origin HEAD:main`

构建流程要点：`make clean && make all` → `build/AntForestPort-v3.2.8-iOS14.dylib`。
仓库里的 `build/*.dylib` 是上游移植前的旧产物，**不含本次移植**，已从 git 移除。

---

## 三、已完成的部分

- 21 个功能模块（现按需求裁剪为 14 个）手写成 Objective-C，放在 `antforest/Port/`
- 机械生成 639 个 MTop 请求构造器（`antforest/Port/Rpc/`，27 个类）
- 覆盖 522 / 596 个唯一 MTop 操作（87.6%）
- 设置面板、模块注册表、配置系统、调度器、每日台账均已实现
- 编译已通过，能产出 dylib，并已注入真机运行

---

## 四、关键问题：RPC 通道不通（已改造，待真机确认）

### 4.1 现在的结论

不是 hook 装错了，是**消息没进对页面**。

`-[RVKJsBridge _doFlushMessageQueue:url:]` 并不直接连 MTop：它把消息塞进**某一个页面**
的 JS 队列，由那个页面自己的 `rpc` handler 转发给原生客户端。所以：

- 目标页面活着 → 有回包；
- 页面已关（或该页面根本不处理这个业务）→ **消息被静默丢弃，没有回包、没有异常**，只有超时。

原版插件从来只用 `[self jsBridge]` + 森林首页 URL 发请求（`safeFlushBridge:url:`），
它所有功能都发生在「用户正打开着森林首页」的时候，所以一直没踩到这个坑。

四条真机现象都能对上：

| 现象 | 解释 |
|---|---|
| `callHandler:@"rpc"` 只拿到 `rpcEventCanceled` / `syncJsApis` | 这是 JSAPI 事件对象，不是 MTop 回包。原版从不走这条路 |
| `_doFlushMessageQueue:` 20 秒超时 | 消息进了页面但那个页面不认这个业务（或页面已关） |
| `transformResponseData:` 一次都没触发 | 没有回包自然没有 transform。它不是坏了，是**没东西可转** |
| 无页面时 `resolveBridge` 返回 nil | 正确行为；旧实现会退回 `AFLastResolvedBridge`（一个已经死掉的桥），继续发，继续超时 |

### 4.2 已做的改造（`antforest/Port/AFRpc.*`）

1. **场景模型**：`AFRpcScene` 把 8 类页面（森林/农场/庄园/海洋/抽奖机/保护地/摸鱼/金豆）
   按 URL 特征登记；`+sceneForOperation:requestData:` 先看请求体里的 `sceneCode`
   （`com.alipay.antiep.*` 的真实业务在这里），再看操作名前缀。
2. **死桥剔除**：只认 `effectiveUrlForBridge:` 还能读到 URL 的桥。原来的「记住最后一个桥」
   只保留为诊断字段，不再用于派发——那正是静默超时的来源。
3. **快速失败**：没有任何页面时立刻返回 `AFRpcErrorSceneNotOpen` 并说明需要哪个页面，
   不再等 20 秒。
4. **超时/重试收敛**：20s×3 次 → 8s×2 次；只有超时会重试，"没页面/页面已关" 不重试；
   跨场景借用别人的页面时超时压到 5 秒。
5. **熔断**：连续 3 次无回包就暂停 60 秒，避免一轮扫描对每条请求都付一次超时代价。
6. **停止虚假成功**：`AFTaskModule` 在轮次结束时比对 RPC 计数器，
   若「零回包 + 有失败」就把 `success` 降级成 `failed` 并写明原因。
7. **诊断日志**：启动时和启动后 25 秒各打印一次 `[AFPort] scenes:` 块，
   逐条列出哪类页面已打开、绑到了哪个桥、当前页面 URL。

### 4.3 仍需真机确认的三件事

改造依据是「页面决定请求能不能出去」，这一点在代码层面有强证据，但下面三个只能上机看：

1. **A/B**：用森林首页的桥 + 森林 URL 能否发出**其它业务**的请求（例如农场）。
   若可以，一个森林页就能支撑全部模块；若不行，各模块必须等自己的页面打开。
   （现在的实现：场景匹配优先，不匹配时回退到当前页面并打一条告警。）
2. **回包关联**：回包里的 `responseId` 是否等于我们发出的 `callbackId`。
   `ingestResponse:` 已按 `responseId` → `callbackId` → 扫值找 `afrpc_` 前缀三级匹配，
   并会在「回包到了但对不上」时打印 `reply ... had no pending caller`。
3. **场景判定是否过窄**：如果日志里 `scenes` 显示 `-- closed` 但页面其实是开着的，
   说明该业务的 URL 特征需要补进 `AFRpcScene` 的 matcher 表。

上机步骤见 `docs/VERIFY.md` §1 与 §3；一句话版本：
**开一个页面对应业务 → 打开该模块开关 → 看 `[AFPort] scenes` 和模块日志**。

---

## 五、功能取舍（用户已确认）

### 保留（18 项）

已移植 14 项（= 当前的 14 个已注册模块）：金豆夺宝、古树保护、蚂蚁保障、读书听书、
蚂蚁新村、神奇物种、蚂蚁小镇、芝麻炼金、森林签到、芭芭农场饲料、果园任务、神奇海洋、
绿色经营、游戏中心。

**待新做 4 项**：
| 功能 | 上游源码 | 行数 |
|---|---|---:|
| 小鸡厨房 | `antFarm/ChickenKitchen.java` | 1022 |
| 森林抽抽乐 | `antForest/ForestChouChouLe.java` | 1330 |
| 能量加速卡规划 | `antForest/MultiplierCardPlanner.java` | 1091 |
| 保护地（大富翁） | `protectEcology/ProtectEcology.java` | 953 |

### 已删除（7 项，用户明确不要）

消费金、文体中心、商家服务、青春特权、打地鼠、能量雨、公益捐赠。

### 不做（上游限制）

森林无纸阅读、阅读搭搭（直连第三方网关不走 MTop）、小游戏厂商上报（3997 行，易碎）。

---

## 六、代码结构速查

```
antforest/Port/
  AFTaskModule.{h,m}      模块基类：配置字段、调度、日志
  AFConfig.{h,m}          配置读写 + 字段默认值注册表
  AFRpc.{h,m}             RPC 传输层：场景路由 + 熔断 + 诊断
  AFPortBootstrap.m       注册 14 个模块、装 UI
  AFGenSupport.{h,m}      生成代码的运行时支持
  Rpc/*.m                 639 个生成的请求构造器
PortEntry.m               入口、hook 安装、设置面板（3400+ 行）
Makefile                  构建（clang + lipo，arm64/arm64e）
docs/UPSTREAM-FEATURES.md 上游全部功能清单
docs/HANDOVER.md          详细交接记录
tools/ + tests/           22 个静态检查（make test）
```

已修的、有代表性的 bug（避免重复踩）：

- `AFTaskModule` 曾把 `init` 标成 `NS_UNAVAILABLE`，导致各模块的
  `[[X alloc] init]` 全部编译失败。
- `AFConfig -boolForKey:` 曾不读字段声明的默认值，导致所有子开关默认关闭。
- `AFStallTask` 曾把「字段缺失」当成「新村未开启」而放弃。
- 生成的 RPC 代码里 `farmVO`、`hasRegister` 等字段路径在真机上取不到。

---

## 七、下一步建议顺序

1. ~~修 RPC 通道~~ —— 已按 §4.2 改造，**还差一次真机确认**（§4.3 的三件事）。
   构建方式不变（Codemagic）；这次改动没有新增源文件，`codemagic.yaml` 不用动。
2. 上机确认后，按 `docs/VERIFY.md` 逐个验证 14 个已移植模块。
   重点看 `[AFPort] scenes` 与每轮结束时的 `(failed)` / `(success)`。
3. 场景通了之后再移植那 4 个新功能（小鸡厨房、森林抽抽乐、能量加速卡、保护地）。
4. 最后处理与 repo1 自带功能的重叠（打地鼠/海洋/摸鱼三处，目前靠用户只开一个回避）。

