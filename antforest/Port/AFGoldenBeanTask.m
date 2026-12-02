//
//  AFGoldenBeanTask.m
//  AntForestPort
//

#import "AFGoldenBeanTask.h"
#import "AFRpc.h"
#import "AntForestManager.h"

#pragma mark - Contract constants
//
// Copied verbatim from Sesame-GR `GoldenBeanRpcCall.java`. Do not "tidy" these
// values: the backend validates them, and VERSION vs VERSION_INDEX differ on
// purpose (the task list is only complete under VERSION_INDEX).

static NSString *const kGBVersion      = @"20260803.01";
static NSString *const kGBVersionIndex = @"20261106.01";
static NSString *const kGBSource       = @"babafarm";
static NSString *const kGBBizType      = @"MASTER";

/// Scene codes, see GoldenBean.java.
static NSString *const kGBSceneMasterTask = @"GOLDEN_BEAN_MASTER_TASK";
static NSString *const kGBSceneMiner      = @"GOLDEN_BEAN_MINER";
static NSString *const kGBSceneChangyong  = @"GOLDEN_BEAN_TASK_CHANGYONGFANGWEN";

/// The miner pages are addressed by a literal H5 URL in the upstream module.
static NSString *const kGBMinerSource =
    @"ch_url-https://render.alipay.com/p/yuyan/180020010001291350/index.html";

/// `index` requests a fixed set of layout fragments.
static NSArray<NSString *> *kGBDarwinSceneList(void) {
    return @[@"indexLayoutTwo", @"indexPreRequestCacheAB", @"taskFlowHandGuide"];
}

/// `sync` refreshes specific boards.
static NSArray<NSString *> *kGBDefaultSyncTypes(void) {
    return @[@"JAR_INFO", @"SIGN", @"TASK_LIST", @"EXCHANGE_MANURE"];
}

#pragma mark - Tolerant JSON accessors

static NSDictionary *AFAsDict(id value) {
    return [value isKindOfClass:[NSDictionary class]] ? (NSDictionary *)value : nil;
}

static NSArray *AFAsArray(id value) {
    return [value isKindOfClass:[NSArray class]] ? (NSArray *)value : nil;
}

static NSString *AFAsString(id value) {
    if ([value isKindOfClass:[NSString class]]) return (NSString *)value;
    if ([value isKindOfClass:[NSNumber class]]) return [(NSNumber *)value stringValue];
    return nil;
}

static NSInteger AFAsInteger(id value) {
    if ([value isKindOfClass:[NSNumber class]]) return [(NSNumber *)value integerValue];
    if ([value isKindOfClass:[NSString class]]) return [(NSString *)value integerValue];
    return 0;
}

/// First present value among `keys`, searched in `dict`.
static id AFFirstValue(NSDictionary *dict, NSArray<NSString *> *keys) {
    for (NSString *key in keys) {
        id value = dict[key];
        if (value != nil && value != (id)[NSNull null]) return value;
    }
    return nil;
}

/// Walk a dotted path such as `@"signInfo.currentSignKey"`.
static id AFValueAtPath(id root, NSString *path) {
    id node = root;
    for (NSString *component in [path componentsSeparatedByString:@"."]) {
        NSDictionary *dict = AFAsDict(node);
        if (!dict) return nil;
        node = dict[component];
        if (node == (id)[NSNull null]) return nil;
    }
    return node;
}

static NSString *AFStringAtPaths(id root, NSArray<NSString *> *paths) {
    for (NSString *path in paths) {
        NSString *value = AFAsString(AFValueAtPath(root, path));
        if (value.length) return value;
    }
    return nil;
}

static NSArray *AFArrayAtPaths(id root, NSArray<NSString *> *paths) {
    for (NSString *path in paths) {
        NSArray *value = AFAsArray(AFValueAtPath(root, path));
        if (value) return value;
    }
    return nil;
}

#pragma mark - AFGoldenBeanTask

@interface AFGoldenBeanTask ()
@property (nonatomic, assign) NSInteger maxTasksPerRun;
@end

@implementation AFGoldenBeanTask

+ (instancetype)task {
    static AFGoldenBeanTask *task = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        task = [[AFGoldenBeanTask alloc] init];
    });
    return task;
}

- (instancetype)init {
    self = [super initWithIdentifier:@"antOrchard.goldenBean"
                               title:@"金豆夺宝"
                             summary:@"芭芭农场下的金豆玩法：签到、收浮动豆、每日求签、做任务、砸蛋领奖"];
    if (self) {
        [self declareField:[AFField boolField:@"autoSign" title:@"自动签到" detail:@"每日领取签到金豆" def:YES]];
        [self declareField:[AFField boolField:@"autoCollect" title:@"收取浮动金豆" detail:@"收集界面上漂浮的金豆" def:YES]];
        [self declareField:[AFField boolField:@"autoFortuneDraw" title:@"每日求签" detail:@"任务 ID 固定 FORTUNE_DRAW" def:YES]];
        [self declareField:[AFField boolField:@"autoTasks" title:@"自动做任务" detail:@"完成并领取任务列表奖励" def:YES]];
        [self declareField:[AFField boolField:@"autoDrawGameCenter" title:@"砸蛋领奖" detail:@"把金豆乐园攒下的砸蛋机会换成金豆" def:YES]];
        [self declareField:[AFField boolField:@"autoManureExchange" title:@"肥料换金豆" detail:@"1 肥料 = 1 金豆，每日上限 10 万，最低 800" def:NO]];
        [self declareField:[AFField integerField:@"manureExchangeAmount" title:@"每次兑换数量" detail:@"低于 800 会被服务端拒绝" def:800 min:800 max:100000]];
        [self declareField:[AFField boolField:@"autoMiner" title:@"金猫矿工" detail:@"自动下钩抓取金豆；需已开启矿工玩法" def:NO]];
        [self declareField:[AFField integerField:@"maxTasksPerRun" title:@"每轮最多任务数" detail:@"避免单轮请求过多" def:10 min:1 max:50]];
        self.runInterval = 900.0;   // 15 minutes
        _maxTasksPerRun = 10;
    }
    return self;
}

#pragma mark Helpers

- (NSString *)currentUserId {
    NSString *userId = [AntForestManager sharedInstance].myUserId;
    return userId.length ? userId : @"";
}

- (nullable AFRpcResponse *)call:(NSString *)operationType params:(NSArray *)params {
    NSError *error = nil;
    AFRpcResponse *response = [[AFRpc sharedClient] callOperationSync:operationType
                                                          requestData:params
                                                                error:&error];
    if (!response) {
        [self addLog:@"%@ 失败：%@", operationType, error.localizedDescription ?: @"未知错误"];
        return nil;
    }
    if (!response.success) {
        [self addLog:@"%@ 返回 code=%@ %@", operationType, response.resultCode, response.message];
    }
    return response;
}

#pragma mark RPC calls (mirror GoldenBeanRpcCall.java)

- (nullable AFRpcResponse *)rpcIndex {
    NSDictionary *body = @{
        @"bizType": kGBBizType,
        @"darwinSceneList": kGBDarwinSceneList(),
        @"source": kGBSource,
        @"version": kGBVersionIndex,
    };
    return [self call:@"com.alipay.goldenbean.index" params:@[body]];
}

- (nullable AFRpcResponse *)rpcSignWithKey:(NSString *)signKey {
    NSDictionary *body = @{
        @"bizType": kGBBizType,
        @"signKey": signKey,
        @"source": kGBSource,
        @"version": kGBVersion,
    };
    return [self call:@"com.alipay.goldenbean.sign" params:@[body]];
}

- (nullable AFRpcResponse *)rpcSyncWithTypes:(NSArray<NSString *> *)types {
    NSDictionary *body = @{
        @"bizType": kGBBizType,
        @"source": kGBSource,
        @"syncTypeList": types ?: kGBDefaultSyncTypes(),
        @"version": kGBVersion,
    };
    return [self call:@"com.alipay.goldenbean.sync" params:@[body]];
}

- (nullable AFRpcResponse *)rpcCollectAssetId:(NSString *)assetId {
    if (assetId.length == 0) return nil;
    NSDictionary *body = @{
        @"assetIds": @[assetId],
        @"bizType": kGBBizType,
        @"source": kGBSource,
        @"version": kGBVersion,
    };
    return [self call:@"com.alipay.goldenbean.collect" params:@[body]];
}

- (nullable AFRpcResponse *)rpcFortuneDraw {
    NSDictionary *body = @{
        @"bizType": kGBBizType,
        @"source": kGBSource,
        @"taskId": @"FORTUNE_DRAW",
        @"version": kGBVersion,
    };
    return [self call:@"com.alipay.goldenbean.fortuneDraw" params:@[body]];
}

- (nullable AFRpcResponse *)rpcFinishTask:(NSString *)taskType version:(NSString *)version {
    NSString *userId = [self currentUserId];
    NSString *outBizNo = [NSString stringWithFormat:@"%@%lld", userId,
                          (long long)([[NSDate date] timeIntervalSince1970] * 1000.0)];
    NSDictionary *body = @{
        @"bizType": kGBBizType,
        @"finishBusinessInfo": @{@"bizType": kGBBizType},
        @"outBizNo": outBizNo,
        @"sceneCode": kGBSceneMasterTask,
        @"source": kGBSource,
        @"taskType": taskType ?: @"",
        @"version": version ?: kGBVersionIndex,
    };
    return [self call:@"com.alipay.antieptask.finishTaskantorchard" params:@[body]];
}

- (nullable AFRpcResponse *)rpcReceiveTaskAward:(NSString *)taskType version:(NSString *)version {
    NSDictionary *body = @{
        @"bizInfo": @{@"bizType": kGBBizType},
        @"bizType": kGBBizType,
        @"ignoreLimit": @YES,
        @"sceneCode": kGBSceneMasterTask,
        @"source": kGBSource,
        @"taskType": taskType ?: @"",
        @"version": version ?: kGBVersionIndex,
    };
    return [self call:@"com.alipay.antieptask.receiveTaskAwardantorchard" params:@[body]];
}

/// Trigger-class tasks (`..._TRIGGER`, e.g. GAME_ZH's "逛一逛金豆乐园"). These
/// are only issued under VERSION_INDEX, matching upstream.
- (nullable AFRpcResponse *)rpcTriggerTaskId:(NSString *)taskId triggerType:(NSString *)triggerType {
    NSDictionary *body = @{
        @"bizType": kGBBizType,
        @"source": kGBSource,
        @"taskId": taskId ?: @"",
        @"triggerType": triggerType ?: @"",
        @"version": kGBVersion,
    };
    return [self call:@"com.alipay.goldenbean.trigger" params:@[body]];
}

/// Convert farm manure into golden beans (1 manure = 1 bean, 800 minimum).
- (nullable AFRpcResponse *)rpcManureExchangeAmount:(NSInteger)amount {
    NSDictionary *body = @{
        @"bizType": kGBBizType,
        @"exchangeBeanAmount": @(amount),
        @"source": kGBSource,
        @"version": kGBVersion,
    };
    return [self call:@"com.alipay.goldenbean.manureExchange" params:@[body]];
}

/// 金猫矿工 board: remaining hook chances and the next level's items.
- (nullable AFRpcResponse *)rpcMinerIndex {
    NSDictionary *body = @{
        @"bizType": kGBBizType,
        @"source": kGBMinerSource,
        @"version": kGBVersionIndex,
    };
    return [self call:@"com.alipay.goldenbean.miner.index" params:@[body]];
}

/// Hook one item on the miner board.
- (nullable AFRpcResponse *)rpcMinerGrabItem:(NSString *)itemId grabResult:(NSString *)grabResult {
    if (itemId.length == 0) return nil;
    NSDictionary *body = @{
        @"bizType": kGBBizType,
        @"grabId": [[NSUUID UUID] UUIDString],
        @"grabResult": grabResult ?: @"BEAN",
        @"itemId": itemId,
        @"source": kGBMinerSource,
        @"version": kGBVersion,
    };
    return [self call:@"com.alipay.goldenbean.miner.grab" params:@[body]];
}

- (nullable AFRpcResponse *)rpcQueryGameCenterList {
    NSDictionary *body = @{
        @"bizType": @"GOLDENBEAN",
        @"commonDegradeFilterRequest": @{
            @"deviceLevel": @"high",
            @"platform": @"Android",
            @"unityDeviceLevel": @"high",
        },
        @"recentAppRecordList": @[],
        @"requestType": @"NORMAL",
        @"sceneCode": @"GOLDENBEAN",
        @"source": @"H5",
        @"version": kGBVersion,
    };
    return [self call:@"com.alipay.charitygamecenter.queryGameList" params:@[body]];
}

- (nullable AFRpcResponse *)rpcDrawGameCenterAwardCount:(NSInteger)count {
    NSDictionary *body = @{
        @"batchDrawCount": @(count),
        @"bizType": @"GOLDENBEAN",
        @"requestType": @"RPC",
        @"sceneCode": @"GOLDENBEAN",
        @"source": kGBSource,
        @"version": kGBVersion,
    };
    return [self call:@"com.alipay.charitygamecenter.drawGameCenterAward" params:@[body]];
}

#pragma mark Steps

/// `index` carries the sign-in key and the task list.
- (nullable NSDictionary *)stepFetchIndex {
    AFRpcResponse *response = [self rpcIndex];
    NSDictionary *data = [response dataDictionary];
    if (!data) {
        // Some antfarm endpoints answer with the business fields at the top level
        // instead of under `data`; fall back to the whole envelope before giving up.
        data = response.raw;
    }
    if (!data) {
        // Enough to tell a transport failure from a response-shape change.
        [self addLog:@"金豆首页无 data，code=%@ msg=%@ 顶层字段：%@",
               response.resultCode ?: @"?",
               response.message ?: @"?",
               [[response.raw allKeys] componentsJoinedByString:@","]];
        return nil;
    }

    // The payload is sometimes the inner node, sometimes a wrapper holding it.
    NSDictionary *root = data;
    for (NSString *wrapper in @[@"result", @"data", @"indexInfo"]) {
        NSDictionary *inner = AFAsDict(root[wrapper]);
        if (inner) {
            root = inner;
            break;
        }
    }
    return root;
}

- (void)stepSignUsingIndex:(NSDictionary *)index {
    if (![self.config boolForKey:@"autoSign"]) return;

    AFDailyLedger *ledger = [AFDailyLedger sharedLedger];
    if (![ledger shouldRunTodayForKey:@"goldenbean.sign"]) {
        [self addLog:@"今日已签到，跳过"];
        return;
    }

    NSString *signKey = AFStringAtPaths(index, @[
        @"signInfo.currentSignKey",
        @"signInfo.signKey",
        @"currentSignKey",
        @"signKey",
    ]);
    if (signKey.length == 0) {
        [self addLog:@"未拿到签到 key，跳过签到"];
        return;
    }

    AFRpcResponse *response = [self rpcSignWithKey:signKey];
    if (response.success) {
        [ledger markDoneTodayForKey:@"goldenbean.sign"];
        [self addLog:@"签到成功（%@）", signKey];
    } else if (response.isSoftFailure) {
        // Already signed server-side; do not retry today.
        [ledger markDoneTodayForKey:@"goldenbean.sign"];
        [self addLog:@"签到已存在（%@）", response.message];
    }
}

- (void)stepCollectFloatingBeans {
    if (![self.config boolForKey:@"autoCollect"]) return;

    AFRpcResponse *response = [self rpcSyncWithTypes:@[@"JAR_INFO", @"SIGN", @"TASK_LIST", @"EXCHANGE_MANURE"]];
    NSDictionary *data = [response dataDictionary];
    if (!data) return;

    NSArray *beans = AFArrayAtPaths(data, @[
        @"floatingBeans",
        @"floatingBeanList",
        @"jarInfo.floatingBeans",
    ]);
    if (beans.count == 0) {
        [self addLog:@"当前没有可收浮动金豆"];
        return;
    }

    NSInteger collected = 0;
    for (id bean in beans) {
        NSDictionary *item = AFAsDict(bean);
        NSString *assetId = AFAsString(AFFirstValue(item, @[@"assetId", @"id"]));
        if (assetId.length == 0) continue;
        if ([self rpcCollectAssetId:assetId].success) collected += 1;
    }
    [self addLog:@"收取浮动金豆 %ld/%lu", (long)collected, (unsigned long)beans.count];
}

- (void)stepFortuneDraw {
    if (![self.config boolForKey:@"autoFortuneDraw"]) return;

    AFDailyLedger *ledger = [AFDailyLedger sharedLedger];
    if (![ledger shouldRunTodayForKey:@"goldenbean.fortuneDraw"]) {
        [self addLog:@"今日已求签，跳过"];
        return;
    }

    AFRpcResponse *response = [self rpcFortuneDraw];
    if (response.success) {
        [ledger markDoneTodayForKey:@"goldenbean.fortuneDraw"];
        [self addLog:@"求签成功"];
    } else if (response.isSoftFailure) {
        [ledger markDoneTodayForKey:@"goldenbean.fortuneDraw"];
        [self addLog:@"求签已被服务端处理（%@）", response.message];
    }
}

/// Task statuses that mean "already finished, reward still claimable".
static BOOL AFGoldenBeanStatusIsClaimable(NSString *status) {
    if (status.length == 0) return NO;
    NSString *upper = [status uppercaseString];
    static NSArray<NSString *> *claimable = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        claimable = @[@"FINISH", @"FINISHED", @"COMPLETE", @"COMPLETED",
                      @"DONE", @"WAIT_RECEIVE", @"CAN_RECEIVE", @"RECEIVABLE", @"2"];
    });
    return [claimable containsObject:upper];
}

- (void)stepRunTasksFromIndex:(NSDictionary *)index {
    if (![self.config boolForKey:@"autoTasks"]) return;

    NSArray *tasks = AFArrayAtPaths(index, @[@"taskList", @"taskInfo.taskList", @"farmTaskList"]);
    if (tasks.count == 0) {
        [self addLog:@"任务列表为空"];
        return;
    }

    NSInteger limit = [AFConfig clampInteger:[self.config integerForKey:@"maxTasksPerRun"]
                                    forField:[AFField integerField:@"maxTasksPerRun" title:@"" detail:nil def:10 min:1 max:50]];
    NSInteger handled = 0;

    for (id entry in tasks) {
        if (handled >= limit) break;
        NSDictionary *task = AFAsDict(entry);
        if (!task) continue;

        NSString *taskType = AFAsString(AFFirstValue(task, @[@"taskType", @"taskId"]));
        NSString *tracer = AFStringAtPaths(task, @[@"spmExtend.iepTaskTracer", @"iepTaskTracer"]);
        NSString *status = AFAsString(AFFirstValue(task, @[@"taskStatus", @"status"]));
        NSString *title = AFAsString(AFFirstValue(task, @[@"title", @"desc", @"typeName"])) ?: taskType;

        if (taskType.length == 0) continue;

        // The finish call is keyed on `iepTaskTracer` when present.
        NSString *finishKey = tracer.length ? tracer : taskType;

        if (!AFGoldenBeanStatusIsClaimable(status)) {
            // Trigger-class tasks are completed by reporting the trigger event,
            // not by calling finishTask.
            if ([taskType hasSuffix:@"_TRIGGER"]) {
                AFRpcResponse *trigger = [self rpcTriggerTaskId:taskType triggerType:@"MARKETING_POPUP_CLICKED"];
                if (!trigger.success && !trigger.isSoftFailure) {
                    [self addLog:@"触发任务「%@」失败：%@", title, trigger.message];
                    continue;
                }
            } else {
                AFRpcResponse *finish = [self rpcFinishTask:finishKey version:kGBVersionIndex];
                if (!finish.success && !finish.isSoftFailure) {
                    [self addLog:@"任务「%@」完成失败：%@", title, finish.message];
                    continue;
                }
            }
        }

        AFRpcResponse *award = [self rpcReceiveTaskAward:finishKey version:kGBVersionIndex];
        if (award.success) {
            handled += 1;
            [self addLog:@"任务「%@」领取成功", title];
        } else if (award.isSoftFailure) {
            [self addLog:@"任务「%@」奖励已领过", title];
        } else {
            [self addLog:@"任务「%@」领奖失败：%@", title, award.message];
        }
    }
}

- (void)stepDrawGameCenterAwards {
    if (![self.config boolForKey:@"autoDrawGameCenter"]) return;

    AFRpcResponse *list = [self rpcQueryGameCenterList];
    NSDictionary *data = [list dataDictionary];
    if (!data) return;

    NSInteger quota = 0;
    id rights = AFValueAtPath(data, @"gameCenterDrawRights");
    NSDictionary *rightsDict = AFAsDict(rights);
    if (rightsDict) {
        quota = AFAsInteger(AFFirstValue(rightsDict, @[@"quotaCanUse", @"canUse", @"remainQuota"]));
    }
    if (quota <= 0) {
        // Fall back to scanning a list of rights blocks.
        NSArray *list2 = AFArrayAtPaths(data, @[@"gameCenterDrawRights", @"drawRights"]);
        for (id entry in list2) {
            NSDictionary *dict = AFAsDict(entry);
            if (!dict) continue;
            quota += AFAsInteger(AFFirstValue(dict, @[@"quotaCanUse", @"canUse", @"remainQuota"]));
        }
    }

    if (quota <= 0) {
        [self addLog:@"没有可用的砸蛋机会"];
        return;
    }

    NSInteger batch = MIN(quota, (NSInteger)10);
    AFRpcResponse *draw = [self rpcDrawGameCenterAwardCount:batch];
    if (draw.success) {
        [self addLog:@"砸蛋 %ld 次成功（可用 %ld 次）", (long)batch, (long)quota];
    } else {
        [self addLog:@"砸蛋失败：%@", draw.message];
    }
}

- (void)stepExchangeManure {
    if (![self.config boolForKey:@"autoManureExchange"]) return;

    // The server rejects anything below 800, and the daily ceiling is 100k.
    NSInteger amount = [self.config integerForKey:@"manureExchangeAmount"];
    if (amount < 800 || amount > 100000) {
        [self addLog:@"兑换数量 %ld 不在 800~100000，跳过", (long)amount];
        return;
    }

    AFRpcResponse *response = [self rpcManureExchangeAmount:amount];
    if (response.success) {
        [self addLog:@"肥料换金豆成功：%ld", (long)amount];
    } else if (response.isSoftFailure) {
        [self addLog:@"肥料兑换受限：%@", response.message];
    } else {
        [self addLog:@"肥料兑换失败：%@", response.message];
    }
}

- (void)stepMineGoldenBeans {
    if (![self.config boolForKey:@"autoMiner"]) return;

    AFRpcResponse *board = [self rpcMinerIndex];
    NSDictionary *data = [board dataDictionary];
    if (!data) {
        [self addLog:@"矿工棋盘获取失败，跳过"];
        return;
    }

    // Remaining hook chances live on the current level node; the exact key has
    // moved between builds, so probe the known spellings and give up quietly.
    NSInteger chances = AFAsInteger(AFFirstValue(data, @[@"hookChance", @"remainChance", @"chanceCount", @"leftTimes"]));
    if (chances <= 0) {
        chances = AFAsInteger(AFFirstValue(AFAsDict(AFValueAtPath(data, @"currentLevel")) ?: @{},
                                           @[@"hookChance", @"remainChance", @"leftTimes"]));
    }
    if (chances <= 0) {
        [self addLog:@"矿工没有剩余下钩次数"];
        return;
    }

    NSArray *items = AFArrayAtPaths(data, @[@"currentLevel.items", @"items", @"currentLevel.itemList"]);
    if (items.count == 0) {
        [self addLog:@"矿工棋盘上没有可抓取物品"];
        return;
    }

    NSInteger grabbed = 0;
    NSInteger budget = MIN(chances, (NSInteger)items.count);
    for (NSInteger index = 0; index < budget; index++) {
        NSDictionary *item = AFAsDict(items[(NSUInteger)index]);
        NSString *itemId = AFAsString(AFFirstValue(item, @[@"itemId", @"id"]));
        if (itemId.length == 0) continue;
        if ([self rpcMinerGrabItem:itemId grabResult:@"BEAN"].success) grabbed += 1;
    }
    [self addLog:@"矿工抓取 %ld 次（剩余机会 %ld）", (long)grabbed, (long)chances];
}

#pragma mark Entry point

- (void)performRunWithCompletion:(AFRunCompletion)completion {
    if ([self currentUserId].length == 0) {
        [self addLog:@"尚未获取到 userId，需先进入一次蚂蚁森林首页"];
        completion(AFRunOutcomeFatal, @"missing userId");
        return;
    }

    NSDictionary *index = [self stepFetchIndex];
    if (!index) {
        [self addLog:@"金豆首页数据获取失败"];
        completion(AFRunOutcomeFailed, @"index unavailable");
        return;
    }

    [self stepSignUsingIndex:index];
    [self stepCollectFloatingBeans];
    [self stepFortuneDraw];
    [self stepRunTasksFromIndex:index];
    [self stepExchangeManure];
    [self stepMineGoldenBeans];
    [self stepDrawGameCenterAwards];

    completion(AFRunOutcomeSuccess, @"金豆任务完成");
}

@end
