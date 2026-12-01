# 尚未移植的清单
> 本文件由 `tools/report_remaining.py` 生成，请勿手改。
- 上游 RPC 方法：**762**，已生成 **639**，未生成 **123**
- 唯一 MTop 操作：**596**，已生成 **516**，未生成 **80**

## 一、按类统计的未生成方法
| 类 | 已生成 / 总数 | 主要拒绝原因 |
|---|---:|---|
| `AntBookReadRpcCall` | 18 / 19 | runtime helper (System.currentTimeMillis)×1 |
| `AntDodoRpcCall` | 22 / 23 | other expression shape×1 |
| `AntFarmRpcCall` | 99 / 113 | control flow / guard before the request×6、other expression shape×4 |
| `AntForestRpcCall` | 95 / 122 | other expression shape×12、runtime helper (System.currentTimeMillis)×7 |
| `EcoLifeRpcCall` | 5 / 7 | no requestString in body×2 |
| `ReadForestRpcCall` | 0 / 1 | no requestString in body×1 |
| `AntMemberRpcCall` | 64 / 84 | control flow / guard before the request×7、other expression shape×6 |
| `GameCenterRpcCall` | 16 / 28 | JSONObject builder shape (may now translate)×8、no requestString in body×3 |
| `MerchantServiceRpcCall` | 13 / 15 | no requestString in body×2 |
| `AntOceanRpcCall` | 44 / 49 | no requestString in body×3、runtime helper (System.currentTimeMillis)×1 |
| `AntOrchardRpcCall` | 41 / 46 | other expression shape×2、runtime helper (System.currentTimeMillis)×1 |
| `GoldenBeanRpcCall` | 23 / 25 | other expression shape×1、control flow / guard before the request×1 |
| `AntSportsRpcCall` | 63 / 80 | other expression shape×14、control flow / guard before the request×1 |
| `AntStallRpcCall` | 39 / 43 | control flow / guard before the request×2、runtime helper (RandomUtil)×1 |
| `ConsumeGoldRpcCall` | 8 / 9 | runtime helper (UUID.randomUUID)×1 |
| `GreenFinanceRpcCall` | 13 / 16 | other expression shape×2、runtime helper (System.currentTimeMillis)×1 |
| `ProtectOceanRpcCall` | 1 / 3 | other expression shape×2 |
| `ProtectTreeRpcCall` | 7 / 10 | no requestString in body×2、other expression shape×1 |
| `ReadingDadaRpcCall` | 1 / 2 | other expression shape×1 |

## 二、逐条未生成的方法

### AntBookReadRpcCall

- `syncUserReadInfo` — runtime helper (System.currentTimeMillis)

### AntDodoRpcCall

- `finishTask` — other expression shape

### AntFarmRpcCall

- `syncAnimalStatus` — other expression shape
- `doFarmTask` — control flow / guard before the request
- `finishTask` — control flow / guard before the request
- `feedFriendAnimal` — control flow / guard before the request
- `farmId2UserId` — no requestString in body
- `initFarmGame` — control flow / guard before the request
- `recordFarmGame` — no requestString in body
- `recordFarmGame` — control flow / guard before the request
- `getMD5` — no requestString in body
- `getMallHome` — no requestString in body
- `familyEatTogether` — other expression shape
- `familyTaskTips` — other expression shape
- `exchangeBenefit` — control flow / guard before the request
- `dadaDailySubmit` — other expression shape

### AntForestRpcCall

- `collectEnergy` — other expression shape
- `collectBatchEnergy` — other expression shape
- `queryTaskList` — no requestString in body
- `initTask` — runtime helper (System.currentTimeMillis)
- `queryPropList` — no requestString in body
- `queryPropList` — other expression shape
- `consumeProp` — runtime helper (System.currentTimeMillis)
- `consumeProp` — runtime helper (System.currentTimeMillis)
- `itemList` — no requestString in body
- `exchangeBenefit` — runtime helper (System.currentTimeMillis)
- `testH5Rpc` — other expression shape
- `patrolKeepGoing` — control flow / guard before the request
- `queryAnimalAndPiece` — control flow / guard before the request
- `queryMonopolyEntryInfo` — other expression shape
- `triggerMonopolyHomeProps` — other expression shape
- `rollMonopolyDice` — other expression shape
- `confirmMonopolyEvent` — other expression shape
- `assignMonopolyCreature` — other expression shape
- `oldsettlementWhackMole` — other expression shape
- `settlementWhackMole` — other expression shape
- `produceForestEnergy` — runtime helper (System.currentTimeMillis)
- `harvestForestEnergy` — other expression shape
- `partnerteamWater` — runtime helper (System.currentTimeMillis)
- `exchangeTimesFromTaskopengreen` — no requestString in body
- `finishTask4Chouchoule` — no requestString in body
- `finishTaskopengreen` — no requestString in body
- `teamWater` — runtime helper (System.currentTimeMillis)

### EcoLifeRpcCall

- `uploadBeforeMealsDishImage` — no requestString in body
- `uploadAfterMealsDishImage` — no requestString in body

### ReadForestRpcCall

- `getReferer` — no requestString in body

### AntMemberRpcCall

- `applyTask` — other expression shape
- `executeTask` — runtime helper (System.currentTimeMillis)
- `queryConsumeHome` — control flow / guard before the request
- `submitConsume` — control flow / guard before the request
- `collectProgressBall` — control flow / guard before the request
- `promiseQueryHome` — other expression shape
- `exchangeBenefit` — runtime helper (System.currentTimeMillis)
- `queryoceanHomePage` — other expression shape
- `oceanTask` — other expression shape
- `oceanreceiveTaskAward` — other expression shape
- `getSesameTreeHomePage` — no requestString in body
- `getSesameTreeTaskList` — no requestString in body
- `cleanSesameTreeByClick` — no requestString in body
- `finishSesameTreeTask` — no requestString in body
- `receiveSesameTreeTaskReward` — no requestString in body
- `collectInsuredGold` — other expression shape
- `annualReviewQueryTasks` — control flow / guard before the request
- `annualReviewApplyTask` — control flow / guard before the request
- `annualReviewProcessTask` — control flow / guard before the request
- `annualReviewGetReward` — control flow / guard before the request

### GameCenterRpcCall

- `queryP2eTaskListWithSource` — JSONObject builder shape (may now translate)
- `queryP2eTaskList` — JSONObject builder shape (may now translate)
- `reportP2eExposedTasks` — JSONObject builder shape (may now translate)
- `p2ePlatformTaskSignUp` — no requestString in body
- `p2ePlatformTaskComplete` — no requestString in body
- `p2eTaskReceive` — JSONObject builder shape (may now translate)
- `p2eMilestoneReceive` — JSONObject builder shape (may now translate)
- `doP2eGoldExchangePrize` — JSONObject builder shape (may now translate)
- `p2eFloatingBallComplete` — JSONObject builder shape (may now translate)
- `channelTaskFloatingBallComplete` — JSONObject builder shape (may now translate)
- `requestArray` — other expression shape
- `floatingBallFrontEndConsultAnswer` — no requestString in body

### MerchantServiceRpcCall

- `zcjSignInQuery` — no requestString in body
- `zcjSignInExecute` — no requestString in body

### AntOceanRpcCall

- `getAntfishUniqueId` — no requestString in body
- `exchangeProp` — runtime helper (System.currentTimeMillis)
- `exchangeUniversalPiece` — no requestString in body
- `usePropByType` — other expression shape
- `useUniversalPiece` — no requestString in body

### AntOrchardRpcCall

- `batchHireAnimal` — other expression shape
- `orchardSpreadManure` — other expression shape
- `finishTaskantorchard` — runtime helper (System.currentTimeMillis)
- `achieveBeShareP2P` — runtime helper (RandomUtil)
- `orchardSyncIndex` — no requestString in body

### GoldenBeanRpcCall

- `finishMinerTrialTask` — other expression shape
- `submitGameEvent` — control flow / guard before the request

### AntSportsRpcCall

- `walkRankingDailySteps` — other expression shape
- `walkDonateSignInfo` — other expression shape
- `donateWalkHome` — other expression shape
- `donateWalkExchange` — other expression shape
- `queryCityPath` — control flow / guard before the request
- `queryPath` — other expression shape
- `queryPathName` — no requestString in body
- `userTaskGroupQuery` — other expression shape
- `userTaskComplete` — runtime helper (System.currentTimeMillis)
- `participate` — other expression shape
- `pathFeatureQuery` — other expression shape
- `pathMapJoin` — other expression shape
- `pathMapHomepage` — other expression shape
- `stepQuery` — other expression shape
- `tiyubizGo` — other expression shape
- `rewardReceive` — other expression shape
- `queryClubHome` — other expression shape

### AntStallRpcCall

- `selfHome` — control flow / guard before the request
- `taskList` — control flow / guard before the request
- `achieveBeShareP2P` — runtime helper (RandomUtil)
- `throwManure` — other expression shape

### ConsumeGoldRpcCall

- `promoTrigger` — runtime helper (UUID.randomUUID)

### GreenFinanceRpcCall

- `batchSelfCollect` — other expression shape
- `queryExpireMcaPoint` — runtime helper (System.currentTimeMillis)
- `batchSteal` — other expression shape

### ProtectOceanRpcCall

- `queryCultivationDetail` — other expression shape
- `oceanExchangeTree` — other expression shape

### ProtectTreeRpcCall

- `queryTreeForExchange` — other expression shape
- `pkSeason2Home` — no requestString in body
- `pkSeason2Water` — no requestString in body

### ReadingDadaRpcCall

- `submitAnswer` — other expression shape

## 三、仍缺席的 MTop 操作
这些操作在上游被调用，但本仓库没有任何构造器能发出它们。

- `alipay.antforest.forest.h5.patrolKeepGoing`
- `alipay.antforest.forest.h5.queryAnimalAndPiece`
- `alipay.antforest.forest.h5.queryPropList`
- `alipay.antforest.forest.h5.settlementWhackMole`
- `alipay.antforest.forest.h5.teamWater`
- `alipay.antisle.monopoly.h5.assignMonopolyCreature`
- `alipay.antisle.monopoly.h5.eventConfirm`
- `alipay.antisle.monopoly.h5.queryMonopolyEntryInfo`
- `alipay.antisle.monopoly.h5.rollDice`
- `alipay.antisle.monopoly.h5.triggerHomePageProps`
- `alipay.antmember.biz.rpc.membertask.h5.applyTask`
- `alipay.antmember.biz.rpc.membertask.h5.executeTask`
- `alipay.antocean.ocean.h5.exchangeProp`
- `alipay.antocean.ocean.h5.exchangeTree`
- `alipay.antocean.ocean.h5.queryCultivationDetail`
- `alipay.antocean.ocean.h5.usePropByType`
- `alipay.antsports.club.home.queryClubHome`
- `alipay.antsports.walk.ranking.dailySteps`
- `alipay.charity.mobile.donate.walk.exchange`
- `alipay.charity.mobile.donate.walk.home`
- `alipay.charity.mobile.donate.walk.walkDonateSignInfo`
- `alipay.imasp.program.programInvoke`
- `alipay.mobile.ipsponsorprod.consume.gold.index.promo.trigger`
- `alipay.mrchservbase.zcj.view.invoke`
- `alipay.promoprod.play.trigger`
- `alipay.tiyubiz.path.feature.query`
- `alipay.tiyubiz.path.map.go`
- `alipay.tiyubiz.path.map.homepage`
- `alipay.tiyubiz.path.map.join`
- `alipay.tiyubiz.path.map.reward.receive`
- `alipay.tiyubiz.path.map.step.query`
- `alipay.tiyubiz.sports.userTask.complete`
- `alipay.tiyubiz.sports.userTaskGroup.query`
- `alipay.tiyubiz.wenti.walk.participate`
- `com.alipay.alipaymember.biz.rpc.exchange.h5.exchangeBenefit`
- `com.alipay.antbookread.biz.mgw.syncUserReadInfo`
- `com.alipay.antcommonweal.exchange.h5.exchangeBenefit`
- `com.alipay.antfarm.DeliverContentExpand`
- `com.alipay.antfarm.DeliverMsgSend`
- `com.alipay.antfarm.OpenPrivatePolicy`
- `com.alipay.antfarm.QueryExpandContent`
- `com.alipay.antfarm.deliverSubjectRecommend`
- `com.alipay.antfarm.familyEatTogether`
- `com.alipay.antfarm.familyTaskTips`
- `com.alipay.antfarm.initFarmGame`
- `com.alipay.antfarm.orchardSpreadManure`
- `com.alipay.antfarm.recordFarmGame`
- `com.alipay.antfarm.syncAnimalStatus`
- `com.alipay.antiep.achieveBeShareP2P`
- `com.alipay.antiep.initTask`
- `com.alipay.antiepdrawprod.exchangeTimesFromTaskopengreen`
- `com.alipay.antieprights.batchQueryAndTouchopengreen`
- `com.alipay.antorchard.batchHireAnimal`
- `com.alipay.antorchard.indexFeeds`
- `com.alipay.antorchard.orchardIndexDelivery`
- `com.alipay.antstall.manure.throwManure`
- `com.alipay.antstall.task.list`
- `com.alipay.gamecenteruprod.biz.rpc.channeltask.floatingball.complete`
- `com.alipay.gamecenteruprod.biz.rpc.external.gamecenter.batchReceiveTaskPrize`
- `com.alipay.gamecenteruprod.biz.rpc.external.gamecenter.completeBrowseTask`
- `com.alipay.gamecenteruprod.biz.rpc.external.gamecenter.queryHomePage`
- `com.alipay.gamecenteruprod.biz.rpc.external.gamecenter.queryRecommendGames`
- `com.alipay.gamecenteruprod.biz.rpc.p2e.doGoldExchangePrize`
- `com.alipay.gamecenteruprod.biz.rpc.p2e.gameP2eFloatingBallComplete`
- `com.alipay.gamecenteruprod.biz.rpc.p2e.gameP2eTaskReceive`
- `com.alipay.gamecenteruprod.biz.rpc.p2e.queryTaskList`
- `com.alipay.gamecenteruprod.biz.rpc.p2e.receiveTaskMileStoneReward`
- `com.alipay.gamecenteruprod.biz.rpc.p2e.reportExposedTasks`
- `com.alipay.gamecenteruprod.biz.rpc.queryGameComponent`
- `com.alipay.gameevent.biz.rpc.submitEvent`
- `com.alipay.mcaplatformunit.common.mobile.newservice.GreenFinancePageQueryService.queryExpireMcaPoint`
- `com.alipay.mcaplatformunit.common.mobile.service.GreenFinancePointCollectService.batchSelfCollect`
- `com.alipay.mcaplatformunit.common.mobile.service.GreenFinancePointCollectService.batchSteal`
- `com.alipay.reading.game.dadaDaily.submit`
- `com.alipay.sportsplay.biz.rpc.walk.queryCityPath`
- `com.alipay.sportsplay.biz.rpc.walk.queryPath`
- `com.alipay.wealthgoldtwa.needle.consume.query`
- `com.alipay.wealthgoldtwa.needle.consume.submit`
- `com.antgroup.zmxy.zmcustprod.biz.rpc.growthbehavior.apiGrowthBehaviorRpcManager.collectProgressBall`
- `com.antgroup.zmxy.zmmemberop.biz.rpc.promise.PromiseRpcManager.queryHome`
