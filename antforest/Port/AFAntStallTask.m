//
//  AFAntStallTask.m
//  AntForestPort
//

#import "AFAntStallTask.h"
#import "AFRpc.h"
#import "Rpc/AFAntStallRpcCall.h"

/// The server's "system busy" memo. Once seen, the Android module stops trying
/// for the rest of the day rather than hammering.
static NSString *const kAFAntStallBusyMemo = @"系统繁忙，请稍后再试。";

static NSInteger const kAFAntStallMaxTasksPerRun = 20;

#pragma mark - Tolerant JSON accessors

static NSDictionary *ASDict(id value) {
    return [value isKindOfClass:[NSDictionary class]] ? (NSDictionary *)value : nil;
}

static NSArray *ASArray(id value) {
    return [value isKindOfClass:[NSArray class]] ? (NSArray *)value : nil;
}

static NSString *ASString(id value) {
    if ([value isKindOfClass:[NSString class]]) return (NSString *)value;
    if ([value isKindOfClass:[NSNumber class]]) return [(NSNumber *)value stringValue];
    return nil;
}

static NSInteger ASInteger(id value) {
    if ([value isKindOfClass:[NSNumber class]]) return [(NSNumber *)value integerValue];
    if ([value isKindOfClass:[NSString class]]) return [(NSString *)value integerValue];
    return 0;
}

static BOOL ASBool(id value) {
    if ([value isKindOfClass:[NSNumber class]]) return [(NSNumber *)value boolValue];
    if ([value isKindOfClass:[NSString class]]) {
        NSString *s = [(NSString *)value lowercaseString];
        return [s isEqualToString:@"true"] || [s isEqualToString:@"1"];
    }
    return NO;
}

static id ASPath(id root, NSString *path) {
    id node = root;
    for (NSString *component in [path componentsSeparatedByString:@"."]) {
        NSDictionary *dict = ASDict(node);
        if (!dict) return nil;
        node = dict[component];
        if (node == (id)[NSNull null]) return nil;
    }
    return node;
}

/// `bizInfo` arrives as a nested JSON *string*, not an object.
static NSDictionary *ASParseBizInfo(NSDictionary *task) {
    id raw = task[@"bizInfo"];
    if ([raw isKindOfClass:[NSDictionary class]]) return (NSDictionary *)raw;
    if (![raw isKindOfClass:[NSString class]]) return nil;
    NSData *data = [(NSString *)raw dataUsingEncoding:NSUTF8StringEncoding];
    if (!data) return nil;
    id parsed = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
    return ASDict(parsed);
}

#pragma mark - Hand-ported request bodies
//
// These three could not be generated: two need a timestamp or a runtime guard,
// and `selfHome` has an early branch that a straight-line translation would
// silently drop (the generator now refuses such methods). Payloads are copied
// verbatim from AntStallRpcCall.java.

/// `AntStallRpcCall.selfHome(villageType)` for the non-empty case. Upstream only
/// ever builds the HAIYANG body here; the empty case is the generated `home`.
static NSString *AStallSelfHomeBody(void) {
    return @"[{\"source\":\"ANTFARM\",\"villageType\":\"HAIYANG\"}]";
}

/// `AntStallRpcCall.taskList()` minus its `blockTask` guard, which the caller
/// applies through the daily ledger.
static NSString *AStallTaskListBody(void) {
    return [NSString stringWithFormat:
            @"[{\"source\":\"ch_appcenter__chsub_9patch\",\"systemType\":\"android\","
             "\"version\":\"%@\"}]",
            kAntStallRpcCall_VERSION];
}

/// `AntStallRpcCall.finishTask(taskType)`; the outBizNo embeds a timestamp.
static NSString *AStallFinishTaskBody(NSString *taskType) {
    long long millis = (long long)([[NSDate date] timeIntervalSince1970] * 1000.0);
    NSString *outBizNo = [NSString stringWithFormat:@"%@_%lld", taskType ?: @"", millis];
    return [NSString stringWithFormat:
            @"[{\"outBizNo\":\"%@\",\"requestType\":\"RPC\",\"sceneCode\":\"ANTSTALL_TASK\","
             "\"source\":\"AST\",\"systemType\":\"android\",\"taskType\":\"%@\","
             "\"version\":\"%@\"}]",
            outBizNo, taskType ?: @"", kAntStallRpcCall_VERSION];
}

@interface AFAntStallTask ()
@end

@implementation AFAntStallTask

+ (instancetype)task {
    static AFAntStallTask *task = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        task = [[AFAntStallTask alloc] init];
    });
    return task;
}

- (instancetype)init {
    self = [super initWithIdentifier:@"antStall"
                               title:@"蚂蚁新村"
                             summary:@"进入新村、每日签到、任务申报与领奖、收取肥料"];
    if (self) {
        [self declareField:[AFField boolField:@"autoSignIn"
                                        title:@"自动签到"
                                       detail:@"领取当日签到产速奖励"
                                          def:YES]];
        [self declareField:[AFField boolField:@"autoTasks"
                                        title:@"自动做任务"
                                       detail:@"申报并领取可完成的新村任务"
                                          def:YES]];
        [self declareField:[AFField boolField:@"autoCollectManure"
                                        title:@"自动收肥料"
                                       detail:@"有肥料可收时自动收取"
                                          def:YES]];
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

/// Daily "stop trying" flag, matching upstream's Status.flags.
- (BOOL)isBlockedForToday:(NSString *)key {
    return ![[AFDailyLedger sharedLedger] shouldRunTodayForKey:key];
}

- (void)markBlockedForToday:(NSString *)key {
    [[AFDailyLedger sharedLedger] markDoneTodayForKey:key];
}

#pragma mark 进入新村

- (nullable NSDictionary *)stepSelfHome {
    NSDictionary *root = [self callOperation:@"com.alipay.antstall.self.home"
                                 jsonRequest:[AFAntStallRpcCall home]];
    if (!root) return nil;

    // Only conclude "not opened" when the server actually said so. A missing key was
    // being read as false, which reported a perfectly open village as closed; when the
    // key is absent, log the envelope's keys and keep going so the real failure shows.
    id hasRegisterValue = root[@"hasRegister"];
    if (hasRegisterValue == nil) {
        [self addLog:@"新村首页缺少 hasRegister，顶层字段：%@",
               [[root allKeys] componentsJoinedByString:@","]];
    } else if (!ASBool(hasRegisterValue) || ASBool(root[@"hasQuit"])) {
        [self addLog:@"蚂蚁新村⛪请先开启蚂蚁新村"];
        return nil;
    }

    NSString *userVillage = ASString(ASPath(root, @"userInfo.currentVillageType")) ?: @"";
    NSString *currentVillage = ASString(ASPath(root, @"currentVillage.villageType")) ?: @"";
    if (userVillage.length && ![userVillage isEqualToString:currentVillage]) {
        [self addLog:@"村类型不一致（%@ != %@），重新进入", userVillage, currentVillage];
        [NSThread sleepForTimeInterval:2.0];
        NSDictionary *refetched = [self callOperation:@"com.alipay.antstall.self.home"
                                          jsonRequest:AStallSelfHomeBody()];
        if (!refetched) return nil;
        root = refetched;
    }

    return root;
}

#pragma mark 签到

- (void)stepSignIn {
    if (![self.config boolForKey:@"autoSignIn"]) return;
    if ([self isBlockedForToday:@"antStall.sign"]) return;

    AFDailyLedger *ledger = [AFDailyLedger sharedLedger];
    if (![ledger shouldRunTodayForKey:@"antStall.signAttempt"]) {
        return;
    }

    NSDictionary *root = [self callOperation:@"com.alipay.antstall.sign.today"
                                 jsonRequest:[AFAntStallRpcCall signToday]];
    if (!root) return;

    [ledger markDoneTodayForKey:@"antStall.sign"];

    NSMutableArray<NSString *> *rewards = [NSMutableArray array];
    for (id entry in ASArray(root[@"signRewardModelList"])) {
        NSDictionary *reward = ASDict(entry);
        if (!reward) continue;
        NSInteger count = ASInteger(reward[@"count"]);
        NSString *type = ASString(reward[@"type"]) ?: @"";
        if ([type isEqualToString:@"ANTSTALL_HOT"]) {
            [rewards addObject:[NSString stringWithFormat:@"产速增加%ld/小时", (long)count]];
        } else {
            [rewards addObject:[NSString stringWithFormat:@"%@*%ld", type, (long)count]];
        }
    }
    [self addLog:@"新村任务📅签到#获得[%@]",
           rewards.count ? [rewards componentsJoinedByString:@";"] : @"奖励"];
}

#pragma mark 任务

- (BOOL)claimTaskType:(NSString *)taskType title:(NSString *)title {
    NSDictionary *reply = [self callOperation:@"com.alipay.antiep.receiveTaskAward"
                                  jsonRequest:[AFAntStallRpcCall receiveTaskAwardWithTaskType:taskType]];
    if (!reply) return NO;
    NSInteger inc = ASInteger(reply[@"incAwardCount"]);
    [self addLog:@"新村任务🎖️领取[%@]奖励#获得[产速增加%ld/小时]", title, (long)inc];
    return YES;
}

- (BOOL)finishTaskType:(NSString *)taskType {
    NSDictionary *reply = [self callOperation:@"com.alipay.antiep.finishTask"
                                  jsonRequest:AStallFinishTaskBody(taskType)];
    return reply != nil;
}

/// One pass over the task list. Returns `YES` when something changed state.
- (BOOL)runTaskPass {
    if ([self isBlockedForToday:@"antStall.blockTask"]) {
        [self addLog:@"今日任务接口已被限流，跳过"];
        return NO;
    }

    NSError *error = nil;
    AFRpcResponse *response = [[AFRpc sharedClient]
                                  callOperationSync:@"com.alipay.antstall.task.list"
                                    jsonRequestData:AStallTaskListBody()
                                              error:&error];
    if (!response) {
        [self addLog:@"task.list 失败：%@", error.localizedDescription ?: @"未知错误"];
        return NO;
    }
    if (!response.success) {
        NSString *memo = response.message ?: @"";
        if ([memo isEqualToString:kAFAntStallBusyMemo]) {
            [self addLog:@"新村任务接口提示繁忙，今日不再尝试"];
            [self markBlockedForToday:@"antStall.blockTask"];
        } else {
            [self addLog:@"task.list 返回 %@ %@", response.resultCode, memo];
        }
        return NO;
    }

    NSDictionary *root = response.raw;

    NSDictionary *signModel = ASDict(root[@"signListModel"]);
    if (signModel && !ASBool(signModel[@"currentKeySigned"]) &&
        ![self isBlockedForToday:@"antStall.sign"]) {
        [self stepSignIn];
    }

    BOOL dirty = NO;
    NSInteger handled = 0;
    for (id entry in ASArray(root[@"taskModels"])) {
        if (handled >= kAFAntStallMaxTasksPerRun) break;
        NSDictionary *task = ASDict(entry);
        if (!task) continue;

        NSString *status = ASString(task[@"taskStatus"]) ?: @"";
        if ([status isEqualToString:@"RECEIVED"]) continue;

        NSString *taskType = ASString(task[@"taskType"]) ?: @"";
        if (taskType.length == 0) continue;

        NSDictionary *bizInfo = ASParseBizInfo(task);
        NSString *title = ASString(bizInfo[@"title"]) ?: taskType;
        NSInteger times = ASInteger(task[@"rightsTimes"]);
        NSInteger limit = ASInteger(task[@"rightsTimesLimit"]);

        // Step 1: anything no longer TODO can be claimed right away.
        if (![status isEqualToString:@"TODO"]) {
            handled += 1;
            if ([self claimTaskType:taskType title:title]) dirty = YES;
            if (limit > 0 && limit <= times) continue;
        }

        // Step 2: declare then claim, up to the remaining quota slots.
        NSInteger remaining = (limit > 0) ? MAX((NSInteger)0, limit - times) : 1;
        if (remaining <= 0) continue;

        for (NSInteger round = 0; round < remaining; round++) {
            if (![self finishTaskType:taskType]) break;
            [self addLog:@"新村任务🧾完成[%@]", title];
            handled += 1;
            [NSThread sleepForTimeInterval:1.0];
            if ([self claimTaskType:taskType title:title]) dirty = YES;
        }
    }
    return dirty;
}

- (void)stepTasks {
    if (![self.config boolForKey:@"autoTasks"]) return;
    for (NSInteger pass = 0; pass < 3; pass++) {
        if (![self runTaskPass]) break;
    }
}

#pragma mark 收肥料

- (void)stepCollectManure {
    if (![self.config boolForKey:@"autoCollectManure"]) return;
    if ([self isBlockedForToday:@"antStall.queryManureInfo"]) {
        [self addLog:@"今日肥料查询已被限流，跳过"];
        return;
    }

    NSError *error = nil;
    AFRpcResponse *response = [[AFRpc sharedClient]
                                  callOperationSync:@"com.alipay.antstall.manure.queryManureInfo"
                                    jsonRequestData:[AFAntStallRpcCall queryManureInfo]
                                              error:&error];
    if (!response) {
        [self addLog:@"queryManureInfo 失败：%@", error.localizedDescription ?: @"未知错误"];
        return;
    }
    if (!response.success) {
        NSString *memo = response.message ?: @"";
        if ([memo isEqualToString:kAFAntStallBusyMemo]) {
            [self addLog:@"新村 queryManureInfo 提示繁忙，今日不再尝试"];
            [self markBlockedForToday:@"antStall.queryManureInfo"];
        } else {
            [self addLog:@"queryManureInfo 返回 %@ %@", response.resultCode, memo];
        }
        return;
    }

    NSDictionary *info = ASDict(response.raw[@"astManureInfoVO"]);
    if (!ASBool(info[@"hasManure"])) {
        [self addLog:@"当前没有可收的肥料"];
        return;
    }

    NSInteger manure = ASInteger(info[@"manure"]);
    if ([self callOperation:@"com.alipay.antstall.manure.collectManure"
                jsonRequest:[AFAntStallRpcCall collectManure]]) {
        [self addLog:@"蚂蚁新村⛪收取[%ldg肥料]", (long)manure];
    }
}

#pragma mark Entry point

- (void)performRunWithCompletion:(AFRunCompletion)completion {
    NSDictionary *selfHome = [self stepSelfHome];
    if (!selfHome) {
        completion(AFRunOutcomeSkipped, @"新村不可用（未开启或查询失败）");
        return;
    }

    [self stepSignIn];
    [self stepTasks];
    [self stepCollectManure];

    completion(AFRunOutcomeSuccess, @"蚂蚁新村任务完成");
}

@end
