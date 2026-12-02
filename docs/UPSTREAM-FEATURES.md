# Sesame-GR 上游功能全清单

> 来源：<https://github.com/Dragon813/Sesame-GR>（Android Xposed 模块，GPL-3.0）
> 规模：`model/task` 下 17 个包、约 42 个功能类、约 4.6 万行 Java。

**重要前提**：本表仍是上游 21 项的视角，但仓库当前只注册 **14 个**模块（7 项已按需求删除，
见文末）。RPC 通道已按场景改造（见 `docs/WORKBUDDY-HANDOFF.md` §4），但**尚未真机确认**：
这些请求必须通过对应业务的 H5 页面才发得出去。下面「已移植」只表示代码已翻译过来，
**不表示功能已在真机验证可用**。

按用途分成四组，方便决定去留。

---

## A. 已移植（仓库内 14 个模块；下表为上游全集视角）

| # | 功能 | 上游源码 | 行数 | 状态 | 备注 |
|---|---|---|---:|---|---|
| 1 | 金豆夺宝 | `antOrchard/GoldenBean` | 1466 | 已移植 | 签到/求签/抓豆/任务 |
| 2 | 古树保护 | `ancientTree/AncientTree` | 144 | 已移植 | 需配区划代码 |
| 3 | 蚂蚁保障 | `antMember/AntInsurance` | 135 | 已移植 | 安心豆/福利抽奖 |
| 4 | 读书听书 | `antBookRead/AntBookRead` | 218 | 已移植 | 依赖已有书籍 |
| 5 | 芭芭农场·饲料 | `antFarm/AntFarm` | 5023 | **部分** | 只做饲料任务+种植，缺小鸡厨房等 |
| 6 | 消费金 | `consumeGold/ConsumeGold` | 190 | 已删除 | 用户不要 |
| 7 | 蚂蚁新村 | `antStall/AntStall` | 1442 | 已移植 | 需已开通 |
| 8 | 果园任务 | `antOrchard/AntOrchard` | 2204 | **部分** | 任务+自动种植，缺游戏停留 |
| 9 | 神奇物种 | `antDodo/AntDodo` | 1356 | 已移植 | 任务/抽卡/图鉴 |
| 10 | 文体中心 | `antSports/AntSports` | 3085 | 已删除 | 用户不要 |
| 11 | 蚂蚁小镇 | `omegakoiTown/OmegakoiTown` | 188 | 已移植 | 签到/房屋/任务 |
| 12 | 神奇海洋 | `antOcean/AntOcean` | 1826 | **部分** | 任务/答题/摸鱼/证书/复刻；缺清理海域 |
| 13 | 绿色经营 | `greenFinance/GreenFinance` | 470 | **部分** | 上游源码缺两个接口，签到/任务不可用 |
| 14 | 商家服务 | `antMember/MerchantService` | 245 | 已删除 | 用户不要 |
| 15 | 芝麻炼金 | `antMember/SesameAlchemy` | 927 | 已移植 | 宝箱/签到/积分 |
| 16 | 游戏中心 | `antMember/GameCenter` | 1530 | **部分** | 乐豆签到，缺 P2E |
| 17 | 青春特权 | `antMember/YouthPrivilege` | 543 | 已删除 | 用户不要 |
| 18 | 森林打地鼠 | `antForest/WhackMole` | 331 | 已删除 | 用户不要 |
| 19 | 能量雨 | `antForest/AntForestV2`（片段） | — | 已删除 | 用户不要 |
| 20 | 森林签到 | `antForest/AntForestV2`（片段） | — | 已移植 | 7日签到 |
| 21 | 公益捐赠 | `antForest/AntForestV2`（片段） | — | 已删除 | 用户不要 |

---

## B. repo1 已有，我没有重复移植（6 项）

这些功能 AntForestTrollFools 本身就在做，属于重复，**可以整块砍掉**。

| 功能 | 上游源码 | 行数 | 说明 |
|---|---|---:|---|
| 收能量 / 浇水 / 复活 / 赠能 | `antForest/AntForestV2` | 6636 | 主循环，repo1 完整具备 |
| 森林巡护自动驾驶 | `antForest/AntForestV2`（片段） | — | repo1 有 `installPatrolAutoPilot` |
| 海洋清理 / 拼图 | `antOcean/AntOcean`（片段） | — | repo1 自带 |
| AI 摸鱼 | `antOcean/AntOcean`（片段） | — | repo1 自带 |
| 打地鼠（模拟点击版） | `antForest/AntForestV2`（片段） | — | repo1 自带，与 18 重叠 |
| 蚂蚁庄园基础 | `antFarm/AntFarm`（片段） | — | repo1 自带 |

**注意**：18（打地鼠原生版）、12（海洋任务）、直移植的摸鱼与 repo1 的功能**重叠**。
现在两边都保留、靠用户只开一个来回避冲突——如果要去重，这一块需要合并成一套。

---

## C. 未移植（约 20 个类，可按需取舍）

### C1. 值得做，但工作量大

| 功能 | 源码 | 行数 | 说明 |
|---|---|---:|---|
| 小鸡厨房 | `antFarm/ChickenKitchen` | 1022 | 农场子玩法，需要 250KB 的 `AntFarm.java` 字段名 |
| 森林抽抽乐 | `antForest/ForestChouChouLe` | 1330 | 抽奖玩法 |
| 能量加速卡规划 | `antForest/MultiplierCardPlanner` | 1091 | 纯算法，独立性强、风险低 |
| 保护地（大富翁） | `protectEcology/ProtectEcology` | 953 | repo1 有「新版保护地」开关，可能已覆盖 |
| 小游戏厂商任务 | `antGame/MiniGameVendorReporter` | 3997 | 最大的单体，厂商适配多、易变 |
| 小游戏任务表 | `antGame/MiniGameTaskTable` | 602 | 与上者配套 |
| 会员中心其他任务 | `antMember/AntMember` | 1773 | 杂项集合 |
| 游戏中心小游戏上报 | `antMember/GameCenterMiniGameReporter` | 1785 | 与 16 配套 |
| 包裹旅程 | `antMember/ParcelJourney` | 420 | 快递任务 |
| 森林特权 | `antForest/Privilege` | 234 | 特权领取 |
| 农场游戏停留 | `antOrchard/AntOrchardGameStayTask` | 297 | repo1 有类似逻辑 |

### C2. 不建议做 / 做不了

| 功能 | 源码 | 行数 | 原因 |
|---|---|---:|---|
| 森林无纸阅读 | `antForest/ReadForestTask` | 335 | 直连第三方网关，不走 MTop，要另建 HTTP 传输 |
| 阅读搭搭 | `readingDada/ReadingDada` | 59 | 同上，且功能已被其他入口覆盖 |
| 其他杂项 | `otherTask/OtherTask` | 75 | 空壳/入口类 |
| 游戏间隔计算 | `antForest/GameIntervalCalculator` | 100 | 工具类，不是功能 |
| 任务兜底 | `antGame/TaskAlternative` | 1710 | 为小游戏兜底的调度层，依赖 C1 |

---

## D. 判断依据

按「去留」给你三个参考维度：

1. **收益**：能量/肥料产出大的优先（农场、果园、海洋、小镇）；纯签到类收益小。
2. **稳定性**：接口少、字段少的稳定（古树、消费金、小镇）；依赖页面结构或厂商适配的易碎
   （小鸡厨房、小游戏厂商、包裹旅程）。
3. **重叠**：B 组全部与 repo1 重复；18/12/摸鱼也与 repo1 重叠。这一组是最该砍的。

---

## E. 当前代码规模

| 项目 | 数值 |
|---|---:|
| 已移植模块 | 21 |
| 生成 RPC 方法 | 639 / 762 |
| 覆盖 MTop 操作 | 522 / 596（87.6%） |
| 源文件 | 202 |
| 未移植上游类 | 约 20 |
