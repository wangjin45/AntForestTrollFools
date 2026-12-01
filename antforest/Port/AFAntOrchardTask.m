//
//  AFAntOrchardTask.m
//  AntForestPort
//

#import "AFAntOrchardTask.h"
#import "AFRpc.h"
#import "AntForestManager.h"
#import "Rpc/AFAntOrchardRpcCall.h"

/// The orchard's "today's fertiliser is waiting" flag on the packet status.
static NSString *const kAFOrchardFertilizerWaiting = @"todayFertilizerWaitTake";

static NSInteger const kAFOrchardMaxTasksPerRun = 20;

#pragma mark - Tolerant JSON accessors

static NSDictionary *ORDict(id value) {
    return [value isKindOfClass:[NSDictionary class]] ? (NSDictionary *)value : nil;
}

static NSArray *ORArray(id value) {
    return [value isKindOfClass:[NSArray class]] ? (NSArray *)value : nil;
}

static NSString *ORString(id value) {
    if ([value isKindOfClass:[NSString class]]) return (NSString *)value;
    if ([value isKindOfClass:[NSNumber class]]) return [(NSNumber *)value stringValue];
    return nil;
}

static NSInteger ORInteger(id value) {
    if ([value isKindOfClass:[NSNumber class]]) return [(NSNumber *)value integerValue];
    if ([value isKindOfClass:[NSString class]]) return [(NSString *)value integerValue];
    return 0;
}

static BOOL ORBool(id value) {
    if ([value isKindOfClass:[NSNumber class]]) return [(NSNumber *)value boolValue];
    if ([value isKindOfClass:[NSString class]]) {
        NSString *s = [(NSString *)value lowercaseString];
        return [s isEqualToString:@"true"] || [s isEqualToString:@"1"];
    }
    return NO;
}

static id ORPath(id root, NSString *path) {
    id node = root;
    for (NSString *component in [path componentsSeparatedByString:@"."]) {
        NSDictionary *dict = ORDict(node);
        if (!dict) return nil;
        node = dict[component];
        if (node == (id)[NSNull null]) return nil;
    }
    return node;
}

/// `AntOrchardRpcCall.finishTask(sceneCode, taskType)`.
///
/// Hand-ported: the generator skips it because the outBizNo needs the current
/// user id plus a timestamp. Payload copied verbatim from the Java source.
static NSString *AOrchardFinishTaskBody(NSString *sceneCode, NSString *taskType) {
    NSString *userId = [AntForestManager sharedInstance].myUserId ?: @"";
    long long millis = (long long)([[NSDate date] timeIntervalSince1970] * 1000.0);
    NSString *outBizNo = [NSString stringWithFormat:@"%@%lld", userId, millis];
    return [NSString stringWithFormat:
            @"[{\"outBizNo\":\"%@\",\"requestType\":\"NORMAL\",\"sceneCode\":\"%@\","
             "\"source\":\"ANTFARM_ORCHARD\",\"taskType\":\"%@\",\"userId\":\"%@\","
             "\"version\":\"%@\"}]",
            outBizNo, sceneCode ?: @"", taskType ?: @"", userId,
            kAntOrchardRpcCall_VERSION];
}

@interface AFAntOrchardTask ()
@end

@implementation AFAntOrchardTask

+ (instancetype)task {
    static AFAntOrchardTask *task = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        task = [[AFAntOrchardTask alloc] init];
    });
    return task;
}

- (instancetype)init {
    self = [super initWithIdentifier:@"antOrchard.tasks"
                               title:@"芭芭农场·果园任务"
                             summary:@"每日肥料包、七天签到、任务申报与已完成任务领奖"];
    if (self) {
        [self declareField:[AFField boolField:@"autoExtraInfo"
                                        title:@"领取每日肥料包"
                                       detail:@"当日有可领肥料包时自动领取"
                                          def:YES]];
        [self declareField:[AFField boolField:@"autoSign"
                                        title:@"七天签到"
                                       detail:@"当日未签到时自动签到"
                                          def:YES]];
        [self declareField:[AFField boolField:@"autoTasks"                                        title:@"自动做任务"
                                       detail:@"已完成任务领奖、未完成任务申报"
                                          def:YES]];
        [self declareField:[AFField boolField:@"autoPlant"
                                        title:@"自动种植"
                                       detail:@"库存里有种子时种第一个（对齐上游 AntOrchardAutoHarvest）"
                                          def:NO]];
        self.runInterval = 1800.0;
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

#pragma mark 每日肥料包

- (void)stepExtraInfo {
    if (![self.config boolForKey:@"autoExtraInfo"]) return;

    AFDailyLedger *ledger = [AFDailyLedger sharedLedger];
    if (![ledger shouldRunTodayForKey:@"orchard.extraInfo"]) {
        [self addLog:@"今日肥料包已处理"];
        return;
    }

    NSDictionary *root = [self callOperation:@"com.alipay.antorchard.extraInfoGet"
                                 jsonRequest:[AFAntOrchardRpcCall extraInfoGet]];
    if (!root) return;

    NSDictionary *packet = ORDict(ORPath(root, @"data.extraData.fertilizerPacket"));
    if (!packet) {
        [self addLog:@"响应中没有肥料包信息"];
        return;
    }
    if (![ORString(packet[@"status"]) isEqualToString:kAFOrchardFertilizerWaiting]) {
        [self addLog:@"肥料包状态 %@，暂不可领", ORString(packet[@"status"]) ?: @"未知"];
        return;
    }

    NSInteger grams = ORInteger(packet[@"todayFertilizerNum"]);
    if ([self callOperation:@"com.alipay.antorchard.extraInfoSet"
                jsonRequest:[AFAntOrchardRpcCall extraInfoSet]]) {
        [self addLog:@"每日肥料💩[%ldg]", (long)grams];
        [ledger markDoneTodayForKey:@"orchard.extraInfo"];
    }
}

#pragma mark 签到

- (void)stepSignWithTaskInfo:(NSDictionary *)signInfo {
    if (![self.config boolForKey:@"autoSign"]) return;

    AFDailyLedger *ledger = [AFDailyLedger sharedLedger];
    if (![ledger shouldRunTodayForKey:@"orchard.sign"]) {
        [self addLog:@"农场今日已签到"];
        return;
    }

    NSDictionary *currentSign = ORDict(signInfo[@"currentSignItem"]);
    if (ORBool(currentSign[@"signed"])) {
        [self addLog:@"农场今日已签到"];
        [ledger markDoneTodayForKey:@"orchard.sign"];
        return;
    }

    NSDictionary *root = [self callOperation:@"com.alipay.antfarm.orchardSign"
                                 jsonRequest:[AFAntOrchardRpcCall orchardSign]];
    if (!root) return;

    NSDictionary *newSign = ORDict(ORPath(root, @"signTaskInfo.currentSignItem"));
    NSInteger days = ORInteger(newSign[@"currentContinuousCount"]);
    NSInteger award = ORInteger(newSign[@"awardCount"]);
    [self addLog:@"农场任务📅七天签到[第%ld天]#获得[%ldg肥料]", (long)days, (long)award];
    [ledger markDoneTodayForKey:@"orchard.sign"];
}

#pragma mark 任务

/// Claim a FINISHED task through `triggerTbTask`. Returns `YES` on success.
- (BOOL)claimFinishedTask:(NSDictionary *)task {
    NSString *taskId = ORString(task[@"taskId"]) ?: @"";
    NSString *plantType = ORString(task[@"taskPlantType"]) ?: @"";
    NSString *title = ORString(ORPath(task, @"taskDisplayConfig.title")) ?: taskId;
    NSInteger award = ORInteger(task[@"awardCount"]);
    if (taskId.length == 0) return NO;

    NSDictionary *root = [self callOperation:@"com.alipay.antfarm.triggerTbTask"
                                 jsonRequest:[AFAntOrchardRpcCall triggerTbTaskWithTaskId:taskId
                                                                             taskPlantType:plantType]];
    if (!root) return NO;
    [self addLog:@"肥料领取🎖️任务[%@]奖励#获得[%ldg]", title, (long)award];
    return YES;
}

/// Declare an unfinished task through `finishTask`, batching remaining slots.
- (BOOL)finishTask:(NSDictionary *)task {
    NSString *taskId = ORString(task[@"taskId"]) ?: @"";
    NSString *sceneCode = ORString(task[@"sceneCode"]) ?: @"";
    NSString *title = ORString(ORPath(task, @"taskDisplayConfig.title")) ?: taskId;
    if (taskId.length == 0) return NO;

    NSInteger times = ORInteger(task[@"rightsTimes"]);
    NSInteger limit = ORInteger(task[@"rightsTimesLimit"]);

    // VISIT / XLIGHT tasks carry the limit as a string inside `extend`.
    if (limit <= 0) {
        NSString *rawLimit = ORString(ORPath(task, @"extend.rightsTimesLimit"));
        if (rawLimit.length) limit = rawLimit.integerValue;
    }

    NSInteger rounds = (limit > times) ? (limit - times) : 1;
    if (rounds <= 0) return NO;

    BOOL did = NO;
    for (NSInteger i = 0; i < rounds; i++) {
        NSDictionary *root = [self callOperation:@"com.alipay.antiep.finishTask"
                                     jsonRequest:AOrchardFinishTaskBody(sceneCode, taskId)];
        if (!root) break;
        [self addLog:@"肥料任务🧾完成[%@]", title];
        did = YES;
        [NSThread sleepForTimeInterval:0.5];
    }
    return did;
}

- (void)stepTasks {
    if (![self.config boolForKey:@"autoTasks"]) return;

    NSDictionary *root = [self callOperation:@"com.alipay.antfarm.orchardListTask"
                                 jsonRequest:[AFAntOrchardRpcCall orchardListTask]];
    if (!root) return;

    [self addLog:@"当前为%@模式", ORBool(root[@"inTeam"]) ? @"team（合种/帮帮种）" : @"普通单人农场"];

    NSDictionary *signInfo = ORDict(root[@"signTaskInfo"]);
    if (signInfo) {
        [self stepSignWithTaskInfo:signInfo];
    }

    NSArray *tasks = ORArray(root[@"taskList"]);
    if (tasks.count == 0) {
        [self addLog:@"果园任务列表为空"];
        return;
    }

    // Pass 1: collect everything already finished.
    NSInteger claimed = 0;
    for (id entry in tasks) {
        NSDictionary *task = ORDict(entry);
        if (!task) continue;
        if (![ORString(task[@"taskStatus"]) isEqualToString:@"FINISHED"]) continue;
        if ([self claimFinishedTask:task]) claimed += 1;
    }

    // Pass 2: declare whatever still has quota left.
    NSInteger finished = 0;
    NSInteger handled = 0;
    for (id entry in tasks) {
        if (handled >= kAFOrchardMaxTasksPerRun) break;
        NSDictionary *task = ORDict(entry);
        if (!task) continue;

        NSString *status = ORString(task[@"taskStatus"]) ?: @"";
        if ([status isEqualToString:@"RECEIVED"]) continue;

        NSInteger times = ORInteger(task[@"rightsTimes"]);
        NSInteger limit = ORInteger(task[@"rightsTimesLimit"]);
        BOOL todo = [status isEqualToString:@"TODO"];
        if (!todo && !(limit > times)) continue;

        if ([self finishTask:task]) finished += 1;
        handled += 1;
    }

    if (claimed == 0 && finished == 0) {
        [self addLog:@"本轮没有可领奖或可申报的果园任务"];
    }
}

#pragma mark 自动种植

/// Port of `AntOrchardAutoHarvest.autoPlant` + `selectFirstSeed`.
///
/// Only the planting half is ported: the upstream `harvest` entry point drives a
/// silent WebView fetch and then falls back to opening a Taobao page, neither of
/// which has an MTop operation to reproduce.
- (void)stepAutoPlant {
    if (![self.config boolForKey:@"autoPlant"]) return;

    AFDailyLedger *ledger = [AFDailyLedger sharedLedger];
    if (![ledger shouldRunTodayForKey:@"antOrchard.plant"]) {
        [self addLog:@"农场收获🌳今日已种植"];
        return;
    }

    NSDictionary *root = [self callOperation:@"com.alipay.antfarm.orchardSeedList"
                                 jsonRequest:[AFAntOrchardRpcCall orchardSeedList]];
    if (!root) return;

    // The seed list is nested inside a JSON *string* named taobaoData.
    id rawTaobao = root[@"taobaoData"];
    NSDictionary *taobaoData = nil;
    if ([rawTaobao isKindOfClass:[NSDictionary class]]) {
        taobaoData = (NSDictionary *)rawTaobao;
    } else if ([rawTaobao isKindOfClass:[NSString class]]) {
        NSData *data = [(NSString *)rawTaobao dataUsingEncoding:NSUTF8StringEncoding];
        if (data) {
            taobaoData = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
        }
    }
    NSArray *seedList = [taobaoData[@"seedList"] isKindOfClass:[NSArray class]]
        ? (NSArray *)taobaoData[@"seedList"]
        : nil;

    NSString *seedCode = nil;
    NSString *seedName = nil;
    NSMutableArray<NSString *> *available = [NSMutableArray array];

    for (id entry in seedList) {
        if (![entry isKindOfClass:[NSDictionary class]]) continue;
        NSDictionary *seed = (NSDictionary *)entry;
        id hasInventory = seed[@"hasInventory"];
        BOOL inStock = [hasInventory isKindOfClass:[NSNumber class]] && [hasInventory boolValue];
        if (!inStock) continue;

        NSString *code = ORString(seed[@"seedCode"]);
        if (code.length == 0) continue;
        NSString *name = ORString(seed[@"seedTitle"]) ?: code;
        [available addObject:name];
        if (!seedCode) {
            seedCode = code;
            seedName = name;
        }
    }

    if (available.count == 0) {
        [self addLog:@"农场收获🌳可选种子为空(均无库存)"];
        [ledger markDoneTodayForKey:@"antOrchard.plant"];
        return;
    }
    [self addLog:@"农场收获🌳可选种子[%@]", [available componentsJoinedByString:@"、"]];
    [self addLog:@"农场收获🌳默认选第一个种: %@", seedName];

    NSDictionary *reply = [self callOperation:@"com.alipay.antfarm.orchardSelectSeed"
                                  jsonRequest:[AFAntOrchardRpcCall orchardSelectSeedWithSeedCode:seedCode]];
    if (!reply) {
        [self addLog:@"农场收获🌳种植%@失败", seedName];
        return;
    }
    [self addLog:@"农场收获🌳种植%@成功", seedName];
    [ledger markDoneTodayForKey:@"antOrchard.plant"];
}

#pragma mark Entry point

- (void)performRunWithCompletion:(AFRunCompletion)completion {
    [self stepExtraInfo];
    [self stepTasks];
    [self stepAutoPlant];
    completion(AFRunOutcomeSuccess, @"果园任务完成");
}

@end
