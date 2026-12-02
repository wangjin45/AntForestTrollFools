//
//  AFAntFarmTask.m
//  AntForestPort
//

#import "AFAntFarmTask.h"
#import "AFRpc.h"
#import "AntForestManager.h"
#import "Rpc/AFAntFarmRpcCall.h"

/// bizKeys the Android module refuses to declare. They either need a real paid
/// subscription (monthlyCard) or a business flow the RPC cannot satisfy, so
/// declaring them only wastes a request every round.
static NSArray<NSString *> *kAFFarmSkipBizKeyPrefixes(void) {
    static NSArray<NSString *> *prefixes = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        prefixes = @[@"HEART_DONAT"];
    });
    return prefixes;
}

static NSArray<NSString *> *kAFFarmSkipBizKeys(void) {
    static NSArray<NSString *> *keys = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        keys = @[@"BAIDUJS_202512", @"BABAFARM_TB", @"monthlyCard"];
    });
    return keys;
}

/// Task titles that need a dedicated flow (video / quiz) which this slice does
/// not port yet. They are skipped loudly rather than silently.
static NSArray<NSString *> *kAFFarmSpecialTitles(void) {
    static NSArray<NSString *> *titles = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        titles = @[@"庄园小视频", @"庄园小课堂"];
    });
    return titles;
}

/// The server uses this memo when the feed trough is already full. It is a
/// normal state, not an error.
static NSString *const kAFFarmTroughFullMemo = @"饲料槽已满";

/// A manure pot is worth collecting once it holds this many grams.
static NSInteger const kAFFarmManurePotThreshold = 100;

/// Hand-ported `AntFarmRpcCall.enterFarm(String farmId, String userId)` with an
/// empty farmId — the exact call the Android module makes on entry.
///
/// The generator skipped this overload because `shareUniqueId` needs a
/// timestamp, so the payload is reproduced here verbatim.
static NSString *AFFarmEnterBody(NSString *userId) {
    long long millis = (long long)([[NSDate date] timeIntervalSince1970] * 1000.0);
    NSString *shareUniqueId = [NSString stringWithFormat:@"%lld_%@", millis, userId ?: @""];
    return [NSString stringWithFormat:
            @"[{\"animalId\":\"\",\"bizCode\":\"\",\"farmId\":\"\",\"gotoneScene\":\"\","
             "\"gotoneTemplateId\":\"\",\"groupId\":\"\",\"growthExtInfo\":\"\",\"inviteUserId\":\"\","
             "\"masterFarmId\":\"\",\"queryLastRecordNum\":true,\"recall\":false,"
             "\"requestType\":\"NORMAL\",\"sceneCode\":\"ANTFARM\",\"shareId\":\"\","
             "\"shareUniqueId\":\"%@\",\"source\":\"ANTFOREST\",\"starFarmId\":\"\","
             "\"subBizCode\":\"\",\"touchRecordId\":\"\",\"userId\":\"%@\",\"version\":\"%@\"}]",
            shareUniqueId, userId ?: @"", kAntFarmRpcCall_VERSION];
}

#pragma mark - Tolerant JSON accessors

static NSDictionary *FMDict(id value) {
    return [value isKindOfClass:[NSDictionary class]] ? (NSDictionary *)value : nil;
}

static NSArray *FMArray(id value) {
    return [value isKindOfClass:[NSArray class]] ? (NSArray *)value : nil;
}

static NSString *FMString(id value) {
    if ([value isKindOfClass:[NSString class]]) return (NSString *)value;
    if ([value isKindOfClass:[NSNumber class]]) return [(NSNumber *)value stringValue];
    return nil;
}

static NSInteger FMInteger(id value) {
    if ([value isKindOfClass:[NSNumber class]]) return [(NSNumber *)value integerValue];
    if ([value isKindOfClass:[NSString class]]) return [(NSString *)value integerValue];
    return 0;
}

static BOOL FMBool(id value) {
    if ([value isKindOfClass:[NSNumber class]]) return [(NSNumber *)value boolValue];
    if ([value isKindOfClass:[NSString class]]) {
        NSString *s = [(NSString *)value lowercaseString];
        return [s isEqualToString:@"true"] || [s isEqualToString:@"1"];
    }
    return NO;
}

/// Walk a dotted path through nested dictionaries.
static id FMPath(id root, NSString *path) {
    id node = root;
    for (NSString *component in [path componentsSeparatedByString:@"."]) {
        NSDictionary *dict = FMDict(node);
        if (!dict) return nil;
        node = dict[component];
        if (node == (id)[NSNull null]) return nil;
    }
    return node;
}

@interface AFAntFarmTask ()
@property (nonatomic, assign) NSInteger maxTasksPerRun;
/// Feed stock reported by `enterFarm`. Used to skip awards that would overflow
/// the trough, matching the upstream pre-check.
@property (nonatomic, assign) NSInteger foodStock;
@property (nonatomic, assign) NSInteger foodStockLimit;
@end

@implementation AFAntFarmTask

+ (instancetype)task {
    static AFAntFarmTask *task = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        task = [[AFAntFarmTask alloc] init];
    });
    return task;
}

- (instancetype)init {
    self = [super initWithIdentifier:@"antFarm.feedTasks"
                               title:@"芭芭农场·饲料任务"
                             summary:@"每日农场签到、申报未完成饲料任务并领取已完成任务奖励"];
    if (self) {
        [self declareField:[AFField boolField:@"autoSign"
                                        title:@"自动签到"
                                       detail:@"领取当日农场签到饲料"
                                          def:YES]];
        [self declareField:[AFField boolField:@"autoCollectManure"
                                        title:@"自动打扫鸡屎"
                                       detail:@"肥料达到 100g 的鸡屎盆自动收取"
                                          def:YES]];
        [self declareField:[AFField boolField:@"doTasks"
                                        title:@"自动申报任务"
                                       detail:@"对未完成且仍有剩余档位的任务发起申报"
                                          def:YES]];
        [self declareField:[AFField integerField:@"maxTasksPerRun"
                                           title:@"每轮最多处理任务数"
                                          detail:@"避免单轮请求过多"
                                             def:15 min:1 max:60]];
        [self declareField:[AFField integerField:@"startHour"
                                           title:@"每日开始时刻（小时）"
                                          detail:@"芝麻粒在 8 点后才执行"
                                             def:8 min:0 max:23]];
        self.runInterval = 3600.0;
        _maxTasksPerRun = 15;
    }
    return self;
}

#pragma mark RPC helper

- (nullable NSDictionary *)callOperation:(NSString *)operationType
                             jsonRequest:(NSString *)jsonRequest {
    if (jsonRequest.length == 0) {
        [self addLog:@"%@ 请求体构造失败，跳过", operationType];
        return nil;
    }
    NSError *error = nil;
    AFRpcResponse *response = [[AFRpc sharedClient] callOperationSync:operationType
                                                      jsonRequestData:jsonRequest
                                                                error:&error];
    if (!response) {
        [self addLog:@"%@ 失败：%@", operationType, error.localizedDescription ?: @"未知错误"];
        return nil;
    }
    if (!response.success) {
        [self addLog:@"%@ 返回 code=%@ %@", operationType, response.resultCode, response.message];
        return nil;
    }
    return response.raw;
}

#pragma mark 进入农场 / 打扫鸡屎

/// Enter the farm and cache the feed-stock figures. Returns `farmVO`.
- (nullable NSDictionary *)stepEnterFarm {
    AntForestManager *manager = [AntForestManager sharedInstance];
    NSString *userId = manager.myUserId;
    if (userId.length == 0) {
        [self addLog:@"尚未获取到 userId，无法进入农场"];
        return nil;
    }

    NSDictionary *root = [self callOperation:@"com.alipay.antfarm.enterFarm"
                                 jsonRequest:AFFarmEnterBody(userId)];
    if (!root) return nil;

    // Upstream reads `farmVO` from the top level; some builds wrap it.
    NSDictionary *farmVO = FMDict(root[@"farmVO"]);
    if (!farmVO) farmVO = FMDict(FMDict(root[@"data"])[@"farmVO"]);
    if (!farmVO) farmVO = FMDict(FMDict(root[@"result"])[@"farmVO"]);
    if (!farmVO) {
        [self addLog:@"enterFarm 响应缺少 farmVO，顶层字段：%@",
               [[root allKeys] componentsJoinedByString:@","]];
        return nil;
    }

    self.foodStock = FMInteger(farmVO[@"foodStock"]);
    self.foodStockLimit = FMInteger(farmVO[@"foodStockLimit"]);
    return farmVO;
}

- (void)stepCollectManureFromFarmVO:(NSDictionary *)farmVO {
    if (![self.config boolForKey:@"autoCollectManure"]) return;

    // `enterFarm` already carries the manure pots, so no separate
    // syncAnimalStatus round-trip is needed here.
    NSArray *pots = FMArray(FMPath(farmVO, @"subFarmVO.manureVO.manurePotList"));
    if (pots.count == 0) {
        [self addLog:@"没有鸡屎盆数据"];
        return;
    }

    NSInteger collected = 0;
    for (id entry in pots) {
        NSDictionary *pot = FMDict(entry);
        if (!pot) continue;
        if (FMInteger(pot[@"manurePotNum"]) < kAFFarmManurePotThreshold) continue;

        NSString *potNo = FMString(pot[@"manurePotNO"]);
        if (potNo.length == 0) continue;

        NSDictionary *reply = [self callOperation:@"com.alipay.antfarm.collectManurePot"
                                      jsonRequest:[AFAntFarmRpcCall collectManurePotWithManurePotNO:potNo]];
        if (!reply) continue;

        NSInteger grams = FMInteger(reply[@"collectManurePotNum"]);
        [self addLog:@"打扫鸡屎🧹获得[%ldg肥料]", (long)grams];
        collected += 1;
    }

    if (collected == 0) {
        [self addLog:@"没有满 100g 的鸡屎盆"];
    }
}

#pragma mark 签到

- (void)stepSignWithRoot:(NSDictionary *)root {
    if (![self.config boolForKey:@"autoSign"]) return;

    AFDailyLedger *ledger = [AFDailyLedger sharedLedger];
    if (![ledger shouldRunTodayForKey:@"antFarm.sign"]) {
        [self addLog:@"农场今日已签到"];
        return;
    }

    NSDictionary *signList = FMDict(root[@"signList"]);
    if (!signList) return;
    NSString *currentSignKey = FMString(signList[@"currentSignKey"]);
    NSArray *entries = FMArray(signList[@"signList"]);
    if (entries.count == 0) return;

    NSDictionary *today = nil;
    for (id entry in entries) {
        NSDictionary *candidate = FMDict(entry);
        if (!candidate) continue;
        if (currentSignKey.length &&
            ![FMString(candidate[@"signKey"]) isEqualToString:currentSignKey]) {
            continue;
        }
        today = candidate;
        break;
    }
    if (!today) return;

    if (FMBool(today[@"signed"])) {
        [self addLog:@"庄园今日已签到"];
        [ledger markDoneTodayForKey:@"antFarm.sign"];
        return;
    }

    NSInteger awardCount = FMInteger(today[@"awardCount"]);
    NSInteger streak = FMInteger(today[@"currentContinuousCount"]);

    NSDictionary *reply = [self callOperation:@"com.alipay.antfarm.sign"
                                  jsonRequest:[AFAntFarmRpcCall sign]];
    if (!reply) return;

    if ([FMString(reply[@"memo"]) isEqualToString:kAFFarmTroughFullMemo]) {
        [self addLog:@"饲料槽已满，今日签到跳过"];
        return;
    }
    [ledger markDoneTodayForKey:@"antFarm.sign"];
    [self addLog:@"饲料任务📅签到[坚持%ld天]#获得[%ldg饲料]", (long)streak, (long)awardCount];
}

#pragma mark 任务领奖

/// Returns `YES` when an award was claimed.
- (BOOL)claimAwardForTask:(NSDictionary *)task {
    NSString *taskId = FMString(task[@"taskId"]) ?: @"";
    NSString *title = FMString(task[@"title"]) ?: taskId;
    NSString *awardType = FMString(task[@"awardType"]) ?: @"";
    NSInteger awardCount = FMInteger(task[@"awardCount"]);
    if (taskId.length == 0) return NO;

    // Upstream skips a feed award that would overflow the trough instead of
    // letting the server reject it. Only meaningful once enterFarm has reported
    // the limits.
    if ([awardType isEqualToString:@"ALLPURPOSE"] && self.foodStockLimit > 0) {
        if (self.foodStock >= self.foodStockLimit ||
            awardCount + self.foodStock > self.foodStockLimit) {
            [self addLog:@"饲料槽将满，跳过任务[%@]奖励", title];
            return NO;
        }
    }

    NSDictionary *reply = [self callOperation:@"com.alipay.antfarm.receiveFarmTaskAward"
                                  jsonRequest:[AFAntFarmRpcCall receiveFarmTaskAwardWithTaskId:taskId]];
    if (!reply) return NO;

    // A full trough is a normal state; the Android module stays silent here too.
    if ([FMString(reply[@"memo"]) isEqualToString:kAFFarmTroughFullMemo]) return NO;

    if ([awardType isEqualToString:@"ALLPURPOSE"]) {
        [self addLog:@"饲料领取🎖️任务[%@]奖励#获得[%ldg]", title, (long)awardCount];
        return YES;
    }
    return NO;
}

/// Returns `YES` when the declaration call was accepted.
- (BOOL)declareTask:(NSDictionary *)task {
    NSString *bizKey = FMString(task[@"bizKey"]) ?: FMString(task[@"taskId"]) ?: @"";
    NSString *title = FMString(task[@"title"]) ?: bizKey;
    if (bizKey.length == 0) return NO;

    for (NSString *prefix in kAFFarmSkipBizKeyPrefixes()) {
        if ([bizKey hasPrefix:prefix]) return NO;
    }
    if ([kAFFarmSkipBizKeys() containsObject:bizKey]) return NO;

    if ([kAFFarmSpecialTitles() containsObject:title]) {
        [self addLog:@"任务「%@」需要专属流程，本切分暂未移植", title];
        return NO;
    }

    NSDictionary *reply = [self callOperation:@"com.alipay.antfarm.doFarmTask"
                                  jsonRequest:[AFAntFarmRpcCall doFarmTaskWithBizKey:bizKey]];
    if (!reply) return NO;

    [self addLog:@"饲料任务🧾完成[%@]", title];
    return YES;
}

#pragma mark Step: task list

- (void)stepFarmTasksWithRoot:(NSDictionary *)root {
    NSArray *tasks = FMArray(root[@"farmTaskList"]);
    if (tasks.count == 0) {
        [self addLog:@"饲料任务列表为空"];
        return;
    }

    BOOL doTasks = [self.config boolForKey:@"doTasks"];
    NSInteger budget = [self.config integerForKey:@"maxTasksPerRun"];
    if (budget <= 0) budget = self.maxTasksPerRun;

    NSInteger claimed = 0;
    NSInteger declared = 0;
    NSInteger handled = 0;

    for (id entry in tasks) {
        if (handled >= budget) break;
        NSDictionary *task = FMDict(entry);
        if (!task) continue;

        NSString *status = FMString(task[@"taskStatus"]) ?: @"";
        NSInteger times = FMInteger(task[@"rightsTimes"]);
        NSInteger limit = FMInteger(task[@"rightsTimesLimit"]);

        // Already claimed — nothing to do.
        if ([status isEqualToString:@"RECEIVED"] || [status isEqualToString:@"COMPLETED"]) {
            continue;
        }

        // Step 1: finished tasks are claimed directly.
        if ([status isEqualToString:@"FINISHED"] || [status isEqualToString:@"TO_RECEIVE"]) {
            handled += 1;
            if ([self claimAwardForTask:task]) claimed += 1;
            continue;
        }

        if (!doTasks) continue;

        // Step 2: declare, then claim. Declaring fills one quota slot at a time,
        // so the loop runs up to the remaining slots (1 when unbounded).
        NSInteger remaining = (limit > 0) ? MAX((NSInteger)0, limit - times) : 1;
        if (remaining <= 0) continue;

        NSInteger rounds = MIN(remaining, budget - handled);
        for (NSInteger round = 0; round < rounds; round++) {
            if (![self declareTask:task]) break;
            declared += 1;
            handled += 1;
            [NSThread sleepForTimeInterval:1.0];
            if ([self claimAwardForTask:task]) claimed += 1;
        }
    }

    if (claimed == 0 && declared == 0) {
        [self addLog:@"本轮没有可申报或可领取的饲料任务"];
    }
}

#pragma mark Entry point

- (BOOL)isPastStartHour {
    NSInteger hour = [[NSCalendar currentCalendar] component:NSCalendarUnitHour
                                                    fromDate:[NSDate date]];
    return hour >= [self.config integerForKey:@"startHour"];
}

- (void)performRunWithCompletion:(AFRunCompletion)completion {
    if (![self isPastStartHour]) {
        completion(AFRunOutcomeSkipped, @"未到每日开始时刻");
        return;
    }

    NSDictionary *farmVO = [self stepEnterFarm];
    if (farmVO) {
        [self stepCollectManureFromFarmVO:farmVO];
    }

    NSDictionary *root = [self callOperation:@"com.alipay.antfarm.listFarmTask"
                                 jsonRequest:[AFAntFarmRpcCall listFarmTask]];
    if (!root) {
        completion(AFRunOutcomeFailed, @"饲料任务列表获取失败");
        return;
    }

    [self stepSignWithRoot:root];
    [self stepFarmTasksWithRoot:root];

    completion(AFRunOutcomeSuccess, @"芭芭农场饲料任务完成");
}

@end
