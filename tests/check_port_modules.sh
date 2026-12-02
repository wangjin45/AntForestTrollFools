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

echo "[1/19] Checking GoldenBean contract constants..."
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

echo "[2/19] Checking GoldenBean RPC operation names..."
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

echo "[3/19] Checking the native dispatch selector survives..."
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

echo "[4/19] Checking config namespacing and daily ledger keys..."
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

echo "[5/19] Checking every ported module is registered..."
boot="$root/antforest/Port/AFPortBootstrap.m"
for mod in 'AFGoldenBeanTask task' 'AFAncientTreeTask task' 'AFAntInsuranceTask task' 'AFAntBookReadTask task' 'AFAntFarmTask task' 'AFAntStallTask task' 'AFAntOrchardTask task' 'AFAntDodoTask task' 'AFOmegakoiTownTask task' 'AFAntOceanTask task' 'AFGreenFinanceTask task' 'AFSesameAlchemyTask task' 'AFGameCenterTask task' 'AFForestSignTask task'; do
    cls="${mod% *}"
    if ! grep -Fq "$cls" "$boot"; then
        echo "module $cls is implemented but never registered in AFPortBootstrap" >&2
        exit 1
    fi
done

echo "[6/19] Checking the AncientTree module drives the generated builders..."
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

echo "[7/19] Checking the AntInsurance module contract..."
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

echo "[8/19] Checking the AntBookRead module contract..."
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

echo "[9/19] Checking the AntFarm feed-task module contract..."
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

echo "[10/19] Checking the RPC fallback chain is intact..."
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

# The JS-queue transport only reaches MTop through a live page of the matching
# business. Four things must stay in place for that to be enforced instead of
# silently timed out:
#   1. a scene model with a page-URL matcher per business
#   2. a liveness check (a closed page's bridge must never be reused)
#   3. a fast failure when no page of that scene is open
#   4. module-level accounting so a zero-reply run cannot report success
if ! grep -Fq 'AFRpcScene' "$rpc"; then
    echo "AFRpc lost its scene model" >&2
    exit 1
fi
if ! grep -Fq 'liveBridgeForScene' "$rpc"; then
    echo "AFRpc no longer selects a bridge per scene" >&2
    exit 1
fi
if ! grep -Fq 'AFRpcErrorSceneNotOpen' "$rpc"; then
    echo "AFRpc no longer fails fast when a scene is not open" >&2
    exit 1
fi
if ! grep -Fq 'pageURLForBridge' "$rpc"; then
    echo "AFRpc lost the bridge liveness check (dead bridges would be reused)" >&2
    exit 1
fi
if ! grep -Fq 'respondedCallCount' "$taskmod"; then
    echo "AFTaskModule no longer cross-checks replies before reporting success" >&2
    exit 1
fi
if ! grep -Fq 'sceneReport' "$boot"; then
    echo "AFPortBootstrap no longer logs the scene report" >&2
    exit 1
fi

echo "[11/19] Checking the AntStall module contract..."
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

echo "[12/19] Checking the AntOrchard module contract..."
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

echo "[13/19] Checking the AntDodo module contract..."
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

echo "[14/19] Checking the OmegakoiTown module contract..."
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

echo "[15/19] Checking the AntOcean module contract..."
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

echo "[16/19] Checking the GreenFinance module contract..."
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

echo "[17/19] Checking the SesameAlchemy module contract..."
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

echo "[18/19] Checking the GameCenter module contract..."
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

echo "[19/19] Checking the ForestSign module contract..."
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


# `self.foo(arg)` is not Objective-C: dot syntax only reaches zero-argument
# methods, and calling the result is a compile error ("called object type
# 'NSString *' is not a function or function pointer"). It looks enough like a
# message send to survive review, so check for it mechanically.
# Block-typed properties are the one legitimate case, and the port has none.
if grep -Rn --include=*.m --include=*.h -E 'self\.[A-Za-z_][A-Za-z0-9_]*\(' antforest/Port/ >/tmp/af_dotcall 2>/dev/null; then
    echo "dot syntax used as a message send (won't compile):" >&2
    cat /tmp/af_dotcall >&2
    exit 1
fi
