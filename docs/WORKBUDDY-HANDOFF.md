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

## 四、关键问题：RPC 通道不通（当前唯一阻塞点）

这是接手后**最优先**要解决的事。现象（来自真机日志）：

1. 走原生 `callHandler:@"rpc"` 时，`responseCallback` 回调拿到的是桥自己的事件对象，
   顶层字段只有 `rpcEventCanceled` 和 `syncJsApis`，**不含任何 MTop 业务数据**。
   后果：每个模块都取不到字段，一路走「未开启 / 列表为空 / 无任务」的兜底分支，
   最后仍返回 `success`——日志看起来成功，实际上什么都没做。

2. 改走 JS 队列 `_doFlushMessageQueue:url:` 后，消息发出去了，但
   **20 秒超时，没有任何回包**：
   ```
   fallback RPC com.alipay.goldenbean.index timed out after 20.0s
   ```

3. 用于接回包的钩子 `transformResponseData:` 加打印后发现**一次都没触发**，
   所以响应根本无法关联到发起的调用。

4. 无 H5 页面打开时，`resolveBridge` 返回 nil，日志出现
   `no live RVKJsBridge; open an Alipay H5 page first`。

**对照**：原版插件（repo1）自己的收能量功能在同一台机器上是正常工作的。
它调用 `_doFlushMessageQueue:消息 url:页面URL`，其中 **URL 是按场景选定的**
（`AntForestManager` 的 `-urlForSceneCode:bridge:`），而不是桥自带的 URL。

**推断的修复方向**（未验证）：给每个模块绑定它对应的场景页面 URL，
并且只在对应 H5 页面打开时才发起请求。需要参考
`antforest/AntForestManager.m` 里 `urlForSceneCode:bridge:` 和
`effectiveUrlForBridge:` 的用法。

---

## 五、功能取舍（用户已确认）

### 保留（16 项）

已移植 12 项：金豆夺宝、古树保护、蚂蚁保障、读书听书、蚂蚁新村、神奇物种、
蚂蚁小镇、芝麻炼金、森林签到、芭芭农场饲料、果园任务、神奇海洋。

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
  AFRpc.{h,m}             RPC 传输层（问题所在）
  AFPortBootstrap.m       注册 14 个模块、装 UI
  AFGenSupport.{h,m}      生成代码的运行时支持
  Rpc/*.m                 639 个生成的请求构造器
PortEntry.m               入口、hook 安装、设置面板（3400+ 行）
Makefile                  构建（clang + lipo，arm64/arm64e）
docs/UPSTREAM-FEATURES.md 上游全部功能清单
docs/HANDOVER.md          详细交接记录
tools/                    24 个静态检查脚本（make test）
```

已修的、有代表性的 bug（避免重复踩）：

- `AFTaskModule` 曾把 `init` 标成 `NS_UNAVAILABLE`，导致 21 个模块的
  `[[X alloc] init]` 全部编译失败。
- `AFConfig -boolForKey:` 曾不读字段声明的默认值，导致所有子开关默认关闭。
- `AFStallTask` 曾把「字段缺失」当成「新村未开启」而放弃。
- 生成的 RPC 代码里 `farmVO`、`hasRegister` 等字段路径在真机上取不到。

---

## 七、下一步建议顺序

1. 先修 RPC 通道（第五条）。**通道不通，加多少模块都是零。**
2. 通道通了以后，用真机日志逐个验证 12 个已移植模块。
3. 再移植那 4 个新功能。
4. 最后处理与 repo1 自带功能的重叠（打地鼠/海洋/摸鱼三处，目前靠用户只开一个回避）。
