#!/bin/sh
# Guards the ported Sesame-GR RPC contract.
#
# The operation names, bizType/source/version constants and scene codes below are
# copied verbatim from Sesame-GR's GoldenBeanRpcCall.java / GoldenBean.java. The
# backend validates them, so an accidental "cleanup" of one of these strings
# silently breaks the feature at runtime. Failing the build is much cheaper than
# discovering it on a device.
set -eu

root="$(dirname "$0")/.."
gb="$root/antforest/Port/AFGoldenBeanTask.m"
rpc="$root/antforest/Port/AFRpc.m"
cfg="$root/antforest/Port/AFConfig.m"

for f in "$gb" "$rpc" "$cfg"; do
    if [ ! -f "$f" ]; then
        echo "missing required source: $f" >&2
        exit 1
    fi
done

echo "[1/26] Checking GoldenBean contract constants..."
for needle in \
    '20260803.01' \
    '20261106.01' \
    '"babafarm"' \
    '"MASTER"' \
    'GOLDEN_BEAN_MASTER_TASK' \
    'GOLDEN_BEAN_MINER' \
    'GOLDEN_BEAN_TASK_CHANGYONGFANGWEN' \
    'render.alipay.com/p/yuyan/180020010001291350/index.html' \
    'FORTUNE_DRAW'
do
    if ! grep -Fq "$needle" "$gb"; then
        echo "GoldenBean contract drift: missing $needle" >&2
        exit 1
    fi
done

echo "[2/26] Checking GoldenBean RPC operation names..."
for op in \
    'com.alipay.goldenbean.index' \
    'com.alipay.goldenbean.sign' \
    'com.alipay.goldenbean.sync' \
    'com.alipay.goldenbean.collect' \
    'com.alipay.goldenbean.fortuneDraw' \
    'com.alipay.goldenbean.trigger' \
    'com.alipay.goldenbean.manureExchange' \
    'com.alipay.goldenbean.miner.index' \
    'com.alipay.goldenbean.miner.grab' \
    'com.alipay.antieptask.finishTaskantorchard' \
    'com.alipay.antieptask.receiveTaskAwardantorchard' \
    'com.alipay.charitygamecenter.queryGameList' \
    'com.alipay.charitygamecenter.drawGameCenterAward'
do
    if ! grep -Fq "\"$op\"" "$gb"; then
        echo "GoldenBean RPC drift: missing operation $op" >&2
        exit 1
    fi
done

echo "[3/26] Checking the native dispatch selector survives..."
# The whole port hinges on this exact selector. Renaming it silently downgrades
# every ported module to the slower JS-queue path.
if ! grep -Fq 'callHandler:data:responseCallback:' "$rpc"; then
    echo "AFRpc no longer targets callHandler:data:responseCallback:" >&2
    exit 1
fi
if ! grep -Fq 'AFRpcNativeDispatch' "$rpc"; then
    echo "AFRpc lost its AFRpcNativeDispatch protocol declaration" >&2
    exit 1
fi

echo "[4/26] Checking config namespacing and daily ledger keys..."
if ! grep -Fq 'AFConfigPrefix = @"AFConfig";' "$cfg"; then
    echo "AFConfig storage prefix changed" >&2
    exit 1
fi
if ! grep -Fq 'AFConfig.dailyLedger' "$cfg"; then
    echo "AFDailyLedger persistence key changed" >&2
    exit 1
fi
# Without the per-run watchdog, a module that never calls its completion stays
# `isRunning` forever and is silently skipped by every later sweep.
taskmod="$root/antforest/Port/AFTaskModule.m"
if ! grep -Fq 'runTimeout' "$taskmod"; then
    echo "AFTaskModule lost its run watchdog (modules could wedge permanently)" >&2
    exit 1
fi
if ! grep -Fq 'finished' "$taskmod"; then
    echo "AFTaskModule no longer guards against a double completion" >&2
    exit 1
fi

echo "[5/26] Checking every ported module is registered..."
boot="$root/antforest/Port/AFPortBootstrap.m"
for mod in 'AFGoldenBeanTask task' 'AFAncientTreeTask task' 'AFAntInsuranceTask task' 'AFAntBookReadTask task' 'AFAntFarmTask task' 'AFConsumeGoldTask task' 'AFAntStallTask task' 'AFAntOrchardTask task' 'AFAntDodoTask task' 'AFAntSportsTask task' 'AFOmegakoiTownTask task' 'AFAntOceanTask task' 'AFGreenFinanceTask task' 'AFMerchantServiceTask task' 'AFSesameAlchemyTask task' 'AFGameCenterTask task' 'AFYouthPrivilegeTask task' 'AFWhackMoleTask task' 'AFEnergyRainTask task' 'AFForestSignTask task' 'AFCharityDonateTask task'; do
    cls="${mod% *}"
    if ! grep -Fq "$cls" "$boot"; then
        echo "module $cls is implemented but never registered in AFPortBootstrap" >&2
        exit 1
    fi
done

echo "[6/26] Checking the AncientTree module drives the generated builders..."
at="$root/antforest/Port/AFAncientTreeTask.m"
if [ ! -f "$at" ]; then
    echo "missing AncientTree module: $at" >&2
    exit 1
fi
# The whole point of the port is that request bodies come from the generated
# catalog rather than being re-typed here, so assert both halves of that link.
for call in \
    'homePageWithSelectCityCode' \
    'districtDetailWithDistrictCode' \
    'projectDetailWithAncientTreeProjectId' \
    'protectWithActivityId'
do
    if ! grep -Fq "$call" "$at"; then
        echo "AncientTree no longer uses generated builder $call" >&2
        exit 1
    fi
done
for op in \
    'alipay.greenmatrix.rpc.h5.ancienttree.homePage' \
    'alipay.greenmatrix.rpc.h5.ancienttree.districtDetail' \
    'alipay.greenmatrix.rpc.h5.ancienttree.projectDetail' \
    'alipay.greenmatrix.rpc.h5.ancienttree.protect'
do
    if ! grep -Fq "$op" "$at"; then
        echo "AncientTree lost operation $op" >&2
        exit 1
    fi
done
if ! grep -Fq 'jsonRequestData:' "$at"; then
    echo "AncientTree no longer routes bodies through AFRpc jsonRequestData:" >&2
    exit 1
fi

echo "[7/26] Checking the AntInsurance module contract..."
ins="$root/antforest/Port/AFAntInsuranceTask.m"
if [ ! -f "$ins" ]; then
    echo "missing AntInsurance module: $ins" >&2
    exit 1
fi
for op in \
    'com.alipay.insmarketingbff.bean.querySignInProcess' \
    'com.alipay.insmarketingbff.bean.signInTrigger' \
    'com.alipay.insmarketingbff.point.queryUserAccountInfo' \
    'com.alipay.insmarketingbff.onestop.planTrigger' \
    'com.alipay.insmarketingbff.lottery.queryAvailableNum' \
    'com.alipay.insmarketingbff.lottery.draw' \
    'com.alipay.insgiftbff.insgiftMain.queryMultiSceneWaitToGainList' \
    'com.alipay.insgiftbff.insgiftMain.gainMyAndFamilySumInsured'
do
    if ! grep -Fq "$op" "$ins"; then
        echo "AntInsurance lost operation $op" >&2
        exit 1
    fi
done
# Item ids and the 安心豆 product code are wire constants copied from the Java
# module; a typo here silently exchanges the wrong item.
for needle in 'IT20230214000700069722' 'IT20240322000100086304' 'INS_BLUE_BEAN' 'jkj_zhima_dairy66'; do
    if ! grep -Fq "$needle" "$ins"; then
        echo "AntInsurance contract drift: missing $needle" >&2
        exit 1
    fi
done

echo "[8/26] Checking the AntBookRead module contract..."
br="$root/antforest/Port/AFAntBookReadTask.m"
if [ ! -f "$br" ]; then
    echo "missing AntBookRead module: $br" >&2
    exit 1
fi
for op in \
    'com.alipay.antbookpromo.taskcenter.queryTaskCenterPage' \
    'com.alipay.antbookread.biz.mgw.queryHomePage' \
    'com.alipay.antbookread.biz.mgw.queryReaderContent' \
    'com.alipay.antbookread.biz.mgw.syncUserReadInfo' \
    'com.alipay.antbookread.biz.mgw.queryReaderForestEnergyInfo' \
    'com.alipay.antbookpromo.taskcenter.collectTaskPrize' \
    'com.alipay.antbookpromo.taskcenter.taskFinish' \
    'com.alipay.antbookpromo.taskcenter.queryTreasureBox' \
    'com.alipay.antbookpromo.taskcenter.openTreasureBox'
do
    if ! grep -Fq "$op" "$br"; then
        echo "AntBookRead lost operation $op" >&2
        exit 1
    fi
done
# syncUserReadInfo is the one operation the generator could not emit, so it is
# hand-ported. Guard it and the verified version constant it depends on.
if ! grep -Fq 'BRSyncUserReadInfoBody' "$br"; then
    echo "the hand-ported syncUserReadInfo body builder is gone" >&2
    exit 1
fi
if ! grep -Fq 'kAntBookReadRpcCall_VERSION' "$br"; then
    echo "syncUserReadInfo no longer uses the verified yuyanVersion constant" >&2
    exit 1
fi

echo "[9/26] Checking the AntFarm feed-task module contract..."
af="$root/antforest/Port/AFAntFarmTask.m"
if [ ! -f "$af" ]; then
    echo "missing AntFarm module: $af" >&2
    exit 1
fi
for op in \
    'com.alipay.antfarm.listFarmTask' \
    'com.alipay.antfarm.sign' \
    'com.alipay.antfarm.doFarmTask' \
    'com.alipay.antfarm.receiveFarmTaskAward' \
    'com.alipay.antfarm.enterFarm' \
    'com.alipay.antfarm.collectManurePot'
do
    if ! grep -Fq "$op" "$af"; then
        echo "AntFarm lost operation $op" >&2
        exit 1
    fi
done
# enterFarm's two-argument overload could not be generated (it needs a timestamp
# for shareUniqueId), so it is hand-ported. Guard it and the field names the
# manure slice depends on.
if ! grep -Fq 'AFFarmEnterBody' "$af"; then
    echo "the hand-ported enterFarm body builder is gone" >&2
    exit 1
fi
if ! grep -Fq 'kAntFarmRpcCall_VERSION' "$af"; then
    echo "hand-ported enterFarm no longer uses the verified version constant" >&2
    exit 1
fi
for field in 'manurePotNO' 'manurePotNum' 'subFarmVO'; do
    if ! grep -Fq "$field" "$af"; then
        echo "AntFarm manure slice lost field $field" >&2
        exit 1
    fi
done
# These bizKeys are skipped upstream because the RPC can never satisfy them.
for key in 'HEART_DONAT' 'BAIDUJS_202512' 'BABAFARM_TB' 'monthlyCard'; do
    if ! grep -Fq "$key" "$af"; then
        echo "AntFarm lost its skip-list entry $key" >&2
        exit 1
    fi
done
if ! grep -Fq '饲料槽已满' "$af"; then
    echo "AntFarm no longer treats a full feed trough as a normal state" >&2
    exit 1
fi

echo "[10/26] Checking the RPC fallback chain is intact..."
# The fallback only works if three pieces stay connected: AFRpc declares the
# legacy entry, AFRpc can correlate replies, and PortEntry feeds replies in.
# Losing any one of them degrades every ported module silently.
if ! grep -Fq '_doFlushMessageQueue:url:' "$rpc"; then
    echo "AFRpc lost the legacy _doFlushMessageQueue:url: fallback" >&2
    exit 1
fi
if ! grep -Fq 'allowsLegacyFlushFallback' "$rpc"; then
    echo "AFRpc lost the allowsLegacyFlushFallback switch" >&2
    exit 1
fi
if ! grep -Fq 'ingestResponse' "$rpc"; then
    echo "AFRpc lost its reply correlator" >&2
    exit 1
fi
pe="$root/PortEntry.m"
if ! grep -Fq 'ingestResponse' "$pe"; then
    echo "PortEntry no longer feeds bridge replies to AFRpc ingestResponse:" >&2
    exit 1
fi
if ! grep -Fq 'transportDescription' "$boot"; then
    echo "AFPortBootstrap no longer reports the active RPC transport" >&2
    exit 1
fi

echo "[11/26] Checking the ConsumeGold module contract..."
cg="$root/antforest/Port/AFConsumeGoldTask.m"
if [ ! -f "$cg" ]; then
    echo "missing ConsumeGold module: $cg" >&2
    exit 1
fi
for op in \
    'alipay.mobile.ipsponsorprod.consume.gold.task.signin.calendar' \
    'alipay.mobile.ipsponsorprod.consume.gold.task.openBoxAward' \
    'alipay.mobile.ipsponsorprod.consume.gold.taskV2.index' \
    'alipay.mobile.ipsponsorprod.consume.gold.taskV2.trigger' \
    'alipay.mobile.ipsponsorprod.consume.gold.index' \
    'alipay.mobile.ipsponsorprod.consume.gold.index.promo.trigger' \
    'alipay.mobile.ipsponsorprod.consume.gold.send.promo.advertisement'
do
    if ! grep -Fq "$op" "$cg"; then
        echo "ConsumeGold lost operation $op" >&2
        exit 1
    fi
done
# The scene codes drive which task boards are walked; losing one silently stops
# that board from ever being processed.
for scene in 'CG_TASK_LIST' 'HOME_NAVIGATION' 'CG_SIGNIN_AD_FEEDS' 'SURPRISE_TASK' 'CG_BROWSER_AD_FEEDS'; do
    if ! grep -Fq "$scene" "$cg"; then
        echo "ConsumeGold lost scene code $scene" >&2
        exit 1
    fi
done
# Four bodies could not be generated (they need a UUID per call), so they are
# hand-ported. Guard them.
for fn in 'CGBodyTaskV2Index' 'CGBodyIndex' 'CGBodyPromoTrigger' 'CGBodyAdvertisement' 'CGRequestId'; do
    if ! grep -Fq "$fn" "$cg"; then
        echo "ConsumeGold lost hand-ported builder $fn" >&2
        exit 1
    fi
done

echo "[12/26] Checking the AntStall module contract..."
st="$root/antforest/Port/AFAntStallTask.m"
if [ ! -f "$st" ]; then
    echo "missing AntStall module: $st" >&2
    exit 1
fi
for op in \
    'com.alipay.antstall.self.home' \
    'com.alipay.antstall.sign.today' \
    'com.alipay.antstall.task.list' \
    'com.alipay.antiep.finishTask' \
    'com.alipay.antiep.receiveTaskAward' \
    'com.alipay.antstall.manure.queryManureInfo' \
    'com.alipay.antstall.manure.collectManure'
do
    if ! grep -Fq "$op" "$st"; then
        echo "AntStall lost operation $op" >&2
        exit 1
    fi
done
# Three bodies are hand-ported because the generator refuses methods with early
# branches or timestamps. Guard them, and the busy memo that stops a retry loop.
for fn in 'AStallSelfHomeBody' 'AStallTaskListBody' 'AStallFinishTaskBody'; do
    if ! grep -Fq "$fn" "$st"; then
        echo "AntStall lost hand-ported builder $fn" >&2
        exit 1
    fi
done
if ! grep -Fq '系统繁忙，请稍后再试。' "$st"; then
    echo "AntStall no longer honours the system-busy stop condition" >&2
    exit 1
fi
if ! grep -Fq 'kAntStallRpcCall_VERSION' "$st"; then
    echo "AntStall hand-ported bodies lost the verified version constant" >&2
    exit 1
fi

echo "[13/26] Checking the AntOrchard module contract..."
oc="$root/antforest/Port/AFAntOrchardTask.m"
if [ ! -f "$oc" ]; then
    echo "missing AntOrchard module: $oc" >&2
    exit 1
fi
for op in \
    'com.alipay.antorchard.extraInfoGet' \
    'com.alipay.antorchard.extraInfoSet' \
    'com.alipay.antfarm.orchardListTask' \
    'com.alipay.antfarm.orchardSign' \
    'com.alipay.antfarm.triggerTbTask' \
    'com.alipay.antfarm.orchardSeedList' \
    'com.alipay.antfarm.orchardSelectSeed' \
    'com.alipay.antiep.finishTask'
do
    if ! grep -Fq "$op" "$oc"; then
        echo "AntOrchard lost operation $op" >&2
        exit 1
    fi
done
if ! grep -Fq 'AOrchardFinishTaskBody' "$oc"; then
    echo "the hand-ported orchard finishTask body builder is gone" >&2
    exit 1
fi
if ! grep -Fq 'kAntOrchardRpcCall_VERSION' "$oc"; then
    echo "AntOrchard hand-ported body lost the verified version constant" >&2
    exit 1
fi
if ! grep -Fq 'todayFertilizerWaitTake' "$oc"; then
    echo "AntOrchard no longer recognises the claimable fertiliser packet status" >&2
    exit 1
fi

echo "[14/26] Checking the AntDodo module contract..."
dd="$root/antforest/Port/AFAntDodoTask.m"
if [ ! -f "$dd" ]; then
    echo "missing AntDodo module: $dd" >&2
    exit 1
fi
for op in \
    'alipay.antdodo.rpc.h5.queryAnimalStatus' \
    'alipay.antdodo.rpc.h5.homePage' \
    'alipay.antdodo.rpc.h5.collect' \
    'alipay.antdodo.rpc.h5.taskList' \
    'com.alipay.antiep.finishTask' \
    'com.alipay.antiep.receiveTaskAward'
do
    if ! grep -Fq "$op" "$dd"; then
        echo "AntDodo lost operation $op" >&2
        exit 1
    fi
done
if ! grep -Fq 'DDFinishTaskBody' "$dd"; then
    echo "the hand-ported AntDodo finishTask body builder is gone" >&2
    exit 1
fi
if ! grep -Fq 'DAILY_COLLECT' "$dd"; then
    echo "AntDodo no longer looks for the DAILY_COLLECT quota entry" >&2
    exit 1
fi
# The upstream body deliberately uses lower-case `requestType` and no `version`.
if ! grep -Fq 'af-biodiversity' "$dd"; then
    echo "AntDodo finishTask body lost its af-biodiversity source" >&2
    exit 1
fi

echo "[15/26] Checking the AntSports module contract..."
sp="$root/antforest/Port/AFAntSportsTask.m"
if [ ! -f "$sp" ]; then
    echo "missing AntSports module: $sp" >&2
    exit 1
fi
for op in \
    'alipay.tiyubiz.sports.userTaskGroup.query' \
    'alipay.tiyubiz.sports.userTask.complete' \
    'alipay.tiyubiz.sports.userTaskRights.receive' \
    'com.alipay.sportshealth.biz.rpc.sportsHealthHomeRpc.queryEnergyBubbleModule' \
    'com.alipay.neverland.biz.rpc.pickBubbleTaskEnergy'
do
    if ! grep -Fq "$op" "$sp"; then
        echo "AntSports lost operation $op" >&2
        exit 1
    fi
done
# Two bodies are hand-ported because they read a module-level cityCode constant.
for fn in 'ASportsUserTaskGroupQueryBody' 'ASportsUserTaskCompleteBody'; do
    if ! grep -Fq "$fn" "$sp"; then
        echo "AntSports lost hand-ported builder $fn" >&2
        exit 1
    fi
done
for needle in '330100' 'SPORTS_DAILY_SIGN_GROUP' 'SPORTS_DAILY_GROUP'; do
    if ! grep -Fq "$needle" "$sp"; then
        echo "AntSports contract drift: missing $needle" >&2
        exit 1
    fi
done

echo "[16/26] Checking the OmegakoiTown module contract..."
koi="$root/antforest/Port/AFOmegakoiTownTask.m"
if [ ! -f "$koi" ]; then
    echo "missing OmegakoiTown module: $koi" >&2
    exit 1
fi
for op in \
    'com.alipay.omegakoi.town.v2.task.getUserTasks' \
    'com.alipay.omegakoi.town.v2.task.triggerTaskReward' \
    'com.alipay.omegakoi.town.v2.signIn.getSignInStatus' \
    'com.alipay.omegakoi.town.v2.signIn.signIn' \
    'com.alipay.omegakoi.town.v2.house.product' \
    'com.alipay.omegakoi.town.v2.house.collect'
do
    if ! grep -Fq "$op" "$koi"; then
        echo "OmegakoiTown lost operation $op" >&2
        exit 1
    fi
done
# The ported enum tables are parallel id/name arrays: a length mismatch would
# silently mislabel every reward and building after the gap.
if ! grep -Fq 'AFKoiRewardIds' "$koi" || ! grep -Fq 'AFKoiHouseNames' "$koi"; then
    echo "OmegakoiTown lost its enum tables" >&2
    exit 1
fi
if ! grep -Fq 'dailyBuild' "$koi"; then
    echo "OmegakoiTown no longer skips the dailyBuild task" >&2
    exit 1
fi

echo "[17/26] Checking the AntOcean module contract..."
oc2="$root/antforest/Port/AFAntOceanTask.m"
if [ ! -f "$oc2" ]; then
    echo "missing AntOcean module: $oc2" >&2
    exit 1
fi
for op in \
    'alipay.antocean.ocean.h5.queryOceanStatus' \
    'alipay.antocean.ocean.h5.queryTaskList' \
    'alipay.antaifish.h5.status' \
    'alipay.antaifish.h5.homepage' \
    'alipay.antaifish.h5.drawFish' \
    'alipay.antaifish.h5.touchfish' \
    'alipay.antaifish.h5.queryProjectDetail' \
    'alipay.antaifish.h5.exchangeProject' \
    'alipay.antocean.ocean.h5.queryReplicaHome' \
    'alipay.antocean.ocean.h5.collectReplicaAsset' \
    'alipay.antocean.ocean.h5.unLockReplicaPhase' \
    'com.alipay.antiep.receiveTaskAward' \
    'com.alipay.antiep.finishTask' \
    'com.alipay.antiep.receiveTaskAward' \
    'com.alipay.reading.game.dada.openDailyAnswer.getQuestion' \
    'com.alipay.reading.game.dada.openDailyAnswer.submitAnswer'
do
    if ! grep -Fq "$op" "$oc2"; then
        echo "AntOcean lost operation $op" >&2
        exit 1
    fi
done
for needle in '每日任务：答题学海洋知识' '随机任务：' '绿色任务：' 'taskProgress'; do
    if ! grep -Fq "$needle" "$oc2"; then
        echo "AntOcean contract drift: missing $needle" >&2
        exit 1
    fi
done

echo "[18/26] Checking the GreenFinance module contract..."
gf="$root/antforest/Port/AFGreenFinanceTask.m"
if [ ! -f "$gf" ]; then
    echo "missing GreenFinance module: $gf" >&2
    exit 1
fi
for op in \
    'com.alipay.mcaplatformunit.common.mobile.newservice.GreenFinancePageQueryService.indexV2' \
    'com.alipay.loanpromoweb.promo.camp.queryPrizes' \
    'com.alipay.loanpromoweb.promo.camp.trigger'
do
    if ! grep -Fq "$op" "$gf"; then
        echo "GreenFinance lost operation $op" >&2
        exit 1
    fi
done
# The upstream source calls methods that do not exist; the port must not pretend
# to implement those paths.
if ! grep -Fq 'CP14664674' "$gf"; then
    echo "GreenFinance camp id changed" >&2
    exit 1
fi
if grep -Fq 'signInTrigger' "$gf" || grep -Fq 'doTask' "$gf"; then
    echo "GreenFinance references an upstream method that does not exist" >&2
    exit 1
fi

echo "[19/26] Checking the MerchantService module contract..."
mc="$root/antforest/Port/AFMerchantServiceTask.m"
if [ ! -f "$mc" ]; then
    echo "missing MerchantService module: $mc" >&2
    exit 1
fi
# These operation names were hand-typed and 7 of 8 were wrong the first time;
# pin the exact strings.
for op in \
    'alipay.mrchservbase.mrchbusiness.sign.transcode.check' \
    'alipay.mrchservbase.zcj.taskList.query.v2' \
    'com.alipay.adtask.biz.mobilegw.service.task.finish' \
    'alipay.mrchservbase.sqyj.task.receive' \
    'alipay.mrchservbase.task.query.by.actioncode' \
    'alipay.mrchservbase.biz.task.action.produce' \
    'alipay.mrchservbase.mrchpoint.ball.query.v1' \
    'alipay.mrchservbase.mrchpoint.ball.receive'
do
    if ! grep -Fq "$op" "$mc"; then
        echo "MerchantService lost operation $op" >&2
        exit 1
    fi
done
if ! grep -Fq 'MORE' "$mc"; then
    echo "MerchantService no longer filters on planCode MORE" >&2
    exit 1
fi

echo "[20/26] Checking the SesameAlchemy module contract..."
sa="$root/antforest/Port/AFSesameAlchemyTask.m"
if [ ! -f "$sa" ]; then
    echo "missing SesameAlchemy module: $sa" >&2
    exit 1
fi
for op in \
    'com.antgroup.zmxy.zmmemberop.biz.rpc.pointtask.CheckInTaskRpcManager.queryTaskLists' \
    'com.antgroup.zmxy.zmmemberop.biz.rpc.pointtask.CheckInTaskRpcManager.completeTask' \
    'com.antgroup.zmxy.zmmemberop.biz.rpc.PointHomeRpcManager.queryTreasureBox' \
    'com.antgroup.zmxy.zmmemberop.biz.rpc.PointHomeRpcManager.openTreasureBox'
do
    if ! grep -Fq "$op" "$sa"; then
        echo "SesameAlchemy lost operation $op" >&2
        exit 1
    fi
done
for needle in 'CAN_COMPLETE' 'WAIT_CLAIM' 'alchemy'; do
    if ! grep -Fq "$needle" "$sa"; then
        echo "SesameAlchemy contract drift: missing $needle" >&2
        exit 1
    fi
done

echo "[21/26] Checking the GameCenter module contract..."
gc="$root/antforest/Port/AFGameCenterTask.m"
if [ ! -f "$gc" ]; then
    echo "missing GameCenter module: $gc" >&2
    exit 1
fi
for op in \
    'com.alipay.gamecenteruprod.biz.rpc.v3.querySignInBall' \
    'com.alipay.gamecenteruprod.biz.rpc.continueSignIn' \
    'com.alipay.gamecenteruprod.biz.rpc.v3.queryPointBallList' \
    'com.alipay.gamecenteruprod.biz.rpc.v3.batchReceivePointBall'
do
    if ! grep -Fq "$op" "$gc"; then
        echo "GameCenter lost operation $op" >&2
        exit 1
    fi
done
if ! grep -Fq 'SUCCESS' "$gc" || ! grep -Fq 'signInStatus' "$gc"; then
    echo "GameCenter sign-in success rule drifted" >&2
    exit 1
fi

echo "[22/26] Checking the YouthPrivilege module contract..."
yp="$root/antforest/Port/AFYouthPrivilegeTask.m"
if [ ! -f "$yp" ]; then
    echo "missing YouthPrivilege module: $yp" >&2
    exit 1
fi
for op in \
    'com.alipay.antieptask.listTaskopengreen' \
    'com.alipay.antiep.receiveTaskAward' \
    'alipay.membertangram.biz.rpc.student.queryCheckInModel' \
    'alipay.membertangram.biz.rpc.student.checkIn'
do
    if ! grep -Fq "$op" "$yp"; then
        echo "YouthPrivilege lost operation $op" >&2
        exit 1
    fi
done
# The three youth-privilege task codes are backend-validated constants.
for code in 'DNHZ_SL_college' 'DAXUESHENG_SJK' 'DXS_BHZ' 'NENGLIANGZHAO_20230807' 'DXS_JSQ' 'JIASUQI_20230808'; do
    if ! grep -Fq "$code" "$yp"; then
        echo "YouthPrivilege lost task code $code" >&2
        exit 1
    fi
done
for needle in 'DO_TASK' '处理成功' 'double' 'single'; do
    if ! grep -Fq "$needle" "$yp"; then
        echo "YouthPrivilege contract drift: missing $needle" >&2
        exit 1
    fi
done

echo "[23/26] Checking the WhackMole module contract..."
wm="$root/antforest/Port/AFWhackMoleTask.m"
if [ ! -f "$wm" ]; then
    echo "missing WhackMole module: $wm" >&2
    exit 1
fi
for op in \
    'alipay.antforest.forest.h5.startWhackMole' \
    'alipay.antforest.forest.h5.whackMole' \
    'alipay.antforest.forest.h5.settlementWhackMole'
do
    if ! grep -Fq "$op" "$wm"; then
        echo "WhackMole lost operation $op" >&2
        exit 1
    fi
done
# The two hand-written bodies must keep the exact field names the backend validates.
for field in 'moleIdList' 'settlementScene' 'senlinguangchangdadishu' 'energyAmount' 'canPlayToday'; do
    if ! grep -Fq "$field" "$wm"; then
        echo "WhackMole contract drift: missing $field" >&2
        exit 1
    fi
done
# The version field comes from the host app version, not a constant.
if ! grep -Fq 'AFGenForestApiVersion' "$wm"; then
    echo "WhackMole stopped computing the version field" >&2
    exit 1
fi

echo "[24/26] Checking the EnergyRain module contract..."
er="$root/antforest/Port/AFEnergyRainTask.m"
if [ ! -f "$er" ]; then
    echo "missing EnergyRain module: $er" >&2
    exit 1
fi
for op in \
    'alipay.antforest.forest.h5.queryEnergyRainHome' \
    'alipay.antforest.forest.h5.startEnergyRain' \
    'alipay.antforest.forest.h5.energyRainSettlement'
do
    if ! grep -Fq "$op" "$er"; then
        echo "EnergyRain lost operation $op" >&2
        exit 1
    fi
done
# The perfect-score special case is upstream behaviour, not an optimisation.
if ! grep -Fq 'kAFEnergyRainPerfectScore' "$er"; then
    echo "EnergyRain lost the perfect-score rule" >&2
    exit 1
fi
for field in 'canPlayToday' 'bubbleEnergyList' 'token'; do
    if ! grep -Fq "$field" "$er"; then
        echo "EnergyRain contract drift: missing $field" >&2
        exit 1
    fi
done

echo "[25/26] Checking the ForestSign module contract..."
fs="$root/antforest/Port/AFForestSignTask.m"
if [ ! -f "$fs" ]; then
    echo "missing ForestSign module: $fs" >&2
    exit 1
fi
for op in \
    'alipay.antforest.forest.h5.vitalitySign' \
    'alipay.antforest.forest.h5.queryCommonSign' \
    'com.alipay.antiep.sign'
do
    if ! grep -Fq "$op" "$fs"; then
        echo "ForestSign lost operation $op" >&2
        exit 1
    fi
done
if ! grep -Fq 'ANTFOREST_GIFT7TH_SIGN_202506' "$fs"; then
    echo "ForestSign lost the seven-day campaign id" >&2
    exit 1
fi
for field in 'currentSignKey' 'signRecords' 'continuousCount'; do
    if ! grep -Fq "$field" "$fs"; then
        echo "ForestSign contract drift: missing $field" >&2
        exit 1
    fi
done

echo "[26/26] Checking the CharityDonate module contract..."
cd2="$root/antforest/Port/AFCharityDonateTask.m"
if [ ! -f "$cd2" ]; then
    echo "missing CharityDonate module: $cd2" >&2
    exit 1
fi
for op in \
    'alipay.antsports.walk.charity.queryDonateRecord' \
    'alipay.antsports.walk.charity.queryProjectList' \
    'alipay.antsports.walk.charity.donate'
do
    if ! grep -Fq "$op" "$cd2"; then
        echo "CharityDonate lost operation $op" >&2
        exit 1
    fi
done
for field in 'footballFieldLongModel' 'lastDonationTime' 'DONATE_COMPLETED' 'acwProjectStatus'; do
    if ! grep -Fq "$field" "$cd2"; then
        echo "CharityDonate contract drift: missing $field" >&2
        exit 1
    fi
done

echo "✅ All ported-module contract checks passed."

