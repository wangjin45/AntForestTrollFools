# 交接说明

本文件面向接手者：**已经做了什么、和原版插件有没有冲突、怎么构建验证、还差什么**。
技术细节见 [`PORTING.md`](PORTING.md)，上机验收见 [`VERIFY.md`](VERIFY.md)，
未移植清单见 [`REMAINING.md`](REMAINING.md)。

> **三句话总结**
>
> 1. 14 个功能模块已移植进 `antforest/Port/`，**全部默认关闭**，注入后行为与原版一致；
>    其中 3 个与原版自带功能重叠，**不要同时开**（见第二节）。
> 2. **这些代码一次都没有被编译过。** 本地能做的 20 项静态检查已全绿，但类型、ARC、
>    链接只有 macOS 上的 `clang` 能验证。
> 3. 拿到 dylib 需要**先把代码推到你有权限的仓库**（当前的 `origin` 指向上游原仓库），
>    再让 Actions 跑一次 —— 具体步骤在第三节。

---

## 一、当前状态

| 项目 | 数值 |
|---|---:|
| 移植过来的模块 | **14 个**，全部默认**关闭** |
| 生成的 RPC 构造器 | 639 个方法 / 516 个唯一 MTop 操作 |
| 已覆盖唯一操作 | 518 / 596（**86.9%**） |
| 源文件 | 200 个（语法解析全通过） |
| 本地检查 | **22 个测试脚本**（`make test`），其中 14 个为移植层新增 |
| **是否编译过** | **没有。一次都没有。** |

最后一行是最重要的：这个仓库里所有移植代码**从未被编译器验证**，也没有上过真机。
下面第二节就是为此准备的。

---

## 二、⚠️ 与原版插件的功能重叠

原版 `AntForestTrollFools` **自带**若干功能，其中三个与本次移植**做了同一件事**。
同时打开两边的开关会对同一接口重复发请求，可能触发风控。**建议二选一。**

| 原版开关 | 原版做的事 | 移植的对应模块 | 建议 |
|---|---|---|---|
| `神奇海洋（自动任务）` | 自动完成海洋日常任务与拼图领奖 | `antOcean.tasks` 神奇海洋·任务（移植） | **只开一个**。移植版多了答题、摸鱼、证书、复刻，覆盖面更广；原版更久经考验 |
| `AI摸鱼（任务与机会）` | 手动进入 AI 摸鱼页后自动完成任务并领取 | 同上模块的「自动摸鱼」子开关 | **只开一个**。原版靠页面自动化，移植版走原生 RPC |
| `赚能量（打地鼠玩法）` | 手动进入活动后自动点击头像 | `whackMole` 森林打地鼠（移植） | **只开一个**。原版是模拟点击，移植版是原生接口 |

原版其余功能（定时收取、步数模拟、好友浇水、复活、森林寻宝、芭芭农场、蚂蚁庄园、
新版保护地）**与移植模块不重叠**，可以同时开启。

> 移植模块**全部默认关闭**，所以只要不主动打开，注入后的行为与原版完全一致。

---

## 三、怎么拿到 dylib

### 3.1 先解决一个前置问题：远端指向的是上游仓库

本仓库的 `origin` 指向 **`walt-chenp/AntForestTrollFools`**（上游原仓库），而本地 `main`
领先它 **54 个提交**。除非你有该仓库的写权限，否则 `git push origin main` 会失败。

所以先把代码推到**你自己的仓库**：

```sh
# 1. 在 GitHub 上 fork walt-chenp/AntForestTrollFools（或用你自己的空仓库）
# 2. 把 origin 指到你的仓库
git remote set-url origin https://github.com/<你的用户名>/AntForestTrollFools.git
# 3. 推上去
git push -u origin main
```

**fork 之后 Actions 默认可能是关闭的**：到仓库的 Actions 页面点一次
「I understand my workflows, go ahead and enable them」，否则工作流不会运行。

推送完成后工作流会在 `main` 上自动触发（也支持 `release/**`、`feature/**`、`fix/**`
和 PR，或在 Actions 页面手动 Run workflow）。

### 3.2 ⚠️ `build/` 里已经有两个 dylib，但它们不含本次移植

上游仓库把**预编译好的二进制**一起提交了：

```
build/AntForestPort-v3.2.8.dylib          2.4 MB
build/AntForestPort-v3.2.8-iOS14.dylib    2.4 MB
antforest/Package/.../antforest.dylib     295 KB
```

它们确实**是** Mach-O 格式的 dylib（前两个还是 fat 通用二进制），但**构建于本次移植之前**——
里面只有上游自己的 `AntForestManager`，**没有任何移植模块**（检查过 `strings`，`AFPort`、
模块标识符、`AFGenRandomString` 全部不存在）。

所以：

- **不要**直接拿 `build/` 里的文件当成品，那样你拿到的是没有 14 个新模块的旧版
- `make clean` 会删掉它们
- CI 在构建前**强制** `make clean`，构建后还会断言产物里含 `AFPort` / `omegakoiTown`
  等移植标记——防止把旧二进制当成新产物上传

### 3.2 产物与下载

工作流 `.github/workflows/build.yml`（`macos-14`）成功后，在运行页面的 Artifacts
区域下载：

| 产物 | 内容 |
|---|---|
| `AntForestPort-iOS14-dylib` | `AntForestPort-v3.2.8-iOS14.dylib`，arm64 + arm64e，minOS 14 |
| `AntForestPort-iOS15-dylib` | 同上，minOS 15 |
| `AntForestPort-checksums` | SHA-256 校验和 |

### 3.3 本地构建（需要 macOS + Xcode）

```sh
make test     # 22 个源码检查脚本
make all      # 产出 iOS 14 与 iOS 15+ 两个 dylib
```

`make test` 在 `make all` **之前**运行。CI 里这两个步骤**互不短路**——检查失败时构建仍会跑，
构建失败时检查结果也保留。所以一次 CI 运行能同时告诉你「检查是否通过」和
「代码是否能编译」，这两件事的修法完全不同。最后有一个 `Enforce overall result`
步骤负责把整体结果判为失败。

失败时 Summary 页面会写入排查顺序（`Triage hints` 步骤）。

**如果编译失败**：错误大概率集中在 `antforest/Port/` 与 `antforest/Port/Rpc/`。
生成的 `Rpc/` 目录可以整目录重新生成（`tools/gen_rpc_calls.py`），不要手改。
手写模块的常见编译问题按这个顺序查：

1. **头文件包含** —— `tools/verify_imports.py` 已在本地拦截「用了某个类型/函数但没 include」
   这一类（会顺着传递包含判断）。它没报，就说明 include 基本齐了
2. `AFGenSupport.h` —— 用到 `AFGen*` 函数的文件必须包含它
3. `Makefile` 的 `SOURCES` —— 已用通配符，新文件会自动纳入
4. 剩下的才是真正的类型/语法问题，需要看编译器输出

---

## 四、怎么上机验证

按 [`VERIFY.md`](VERIFY.md) 走。**第一步永远是看安装日志**：

```
[AFPort] installed: 14 module(s) [...] transport=<native|legacy|none>
[AFPort] scenes:
    forest     蚂蚁森林首页 -- closed
    farm       芭芭农场 <- PSDJsBridge
    ...
```

- `transport=legacy` 是正常态：请求走 H5 页面的 JS 队列
- `transport=none` → 一条 H5 页面都没开，模块不会发出任何请求
- **`scenes` 块比 transport 更重要**：这些请求只有通过「对应业务的活页面」才发得出去。
  对标 `<- PSDJsBridge` 的那一行就是可用页面；`-- closed` 的模块会直接报
  「需要「XX」页面」，这是设计行为。
- 一轮里所有请求都没通时，模块结果会写成 `(failed)` 并附原因，不会再有
  「日志成功、实际没做」的情况。

然后按模块逐项验收：每个模块的「通过标志」日志、以及**正常但容易误判的日志**
（例如「未开通」「今日已签到」「今日没有剩余次数」都不是 bug）。

---

## 五、还差什么

未移植的主要是三类，详见 [`REMAINING.md`](REMAINING.md)：

1. **需要延期调度的**：神奇海洋·清理海域。上游用 `ChildModelTask` 按时间点调度，
   本移植的 `AFTaskModule` 只支持固定间隔轮询。要做得先扩展框架。
2. **需要表达式求值的**：123 个被生成器拒绝的方法里，相当一部分是
   `条件 ? A拼接B : C` 这种形态，机械翻译会出错，需要人工逐个判断语义。
3. **上游自己就没有的**：`GreenFinanceRpcCall.signInTrigger` 与 `doTask` 在发布源码里
   **不存在**（见 `PORTING.md` §8.1），对应功能没有请求体可复现。

非 MTop 的部分也不在范围内：森林无纸阅读是直连第三方网关的 HTTP 客户端，
需要另建一套传输层。
