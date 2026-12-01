//
//  AFAntSportsTask.m
//  AntForestPort
//

#import "AFAntSportsTask.h"
#import "AFRpc.h"
#import "Rpc/AFAntSportsRpcCall.h"

/// Hard-coded upstream: `AntSportsRpcCall` pins the city code to Hangzhou and
/// never updates it, so the port does the same rather than inventing a setting.
static NSString *const kAFSportsCityCode = @"330100";

/// Task groups the module walks, in the upstream order.
static NSArray<NSString *> *kAFSportsGroups(void) {
    static NSArray<NSString *> *groups = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        groups = @[@"SPORTS_DAILY_SIGN_GROUP", @"SPORTS_DAILY_GROUP"];
    });
    return groups;
}

/// The group whose COMPLETED tasks are collected for rewards.
static NSString *const kAFSportsRewardGroup = @"SPORTS_DAILY_GROUP";

static NSInteger const kAFSportsMaxTasksPerRun = 20;

#pragma mark - Tolerant JSON accessors

static NSDictionary *SPDict(id value) {
    return [value isKindOfClass:[NSDictionary class]] ? (NSDictionary *)value : nil;
}

static NSArray *SPArray(id value) {
    return [value isKindOfClass:[NSArray class]] ? (NSArray *)value : nil;
}

static NSString *SPString(id value) {
    if ([value isKindOfClass:[NSString class]]) return (NSString *)value;
    if ([value isKindOfClass:[NSNumber class]]) return [(NSNumber *)value stringValue];
    return nil;
}

static NSInteger SPInteger(id value) {
    if ([value isKindOfClass:[NSNumber class]]) return [(NSNumber *)value integerValue];
    if ([value isKindOfClass:[NSString class]]) return [(NSString *)value integerValue];
    return 0;
}

static id SPPath(id root, NSString *path) {
    id node = root;
    for (NSString *component in [path componentsSeparatedByString:@"."]) {
        NSDictionary *dict = SPDict(node);
        if (!dict) return nil;
        node = dict[component];
        if (node == (id)[NSNull null]) return nil;
    }
    return node;
}

#pragma mark - Hand-ported request bodies
//
// Both bodies read the module-level `cityCode` constant, which the generator does
// not model, so they are reproduced here verbatim from AntSportsRpcCall.java.

static NSString *ASportsUserTaskGroupQueryBody(NSString *groupId) {
    return [NSString stringWithFormat:@"[{\"cityCode\":\"%@\",\"groupId\":\"%@\"}]",
            kAFSportsCityCode, groupId ?: @""];
}

static NSString *ASportsUserTaskCompleteBody(NSString *bizType, NSString *taskId) {
    long long millis = (long long)([[NSDate date] timeIntervalSince1970] * 1000.0);
    return [NSString stringWithFormat:
            @"[{\"bizType\":\"%@\",\"cityCode\":\"%@\",\"completedTime\":%lld,"
             "\"taskId\":\"%@\"}]",
            bizType ?: @"", kAFSportsCityCode, millis, taskId ?: @""];
}

@interface AFAntSportsTask ()
@end

@implementation AFAntSportsTask

+ (instancetype)task {
    static AFAntSportsTask *task = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        task = [[AFAntSportsTask alloc] init];
    });
    return task;
}

- (instancetype)init {
    self = [super initWithIdentifier:@"antSports"
                               title:@"蚂蚁运动·文体中心"
                             summary:@"每日任务组申报与已完成任务领奖（不含同步步数与公益捐步）"];
    if (self) {
        [self declareField:[AFField boolField:@"autoTasks"
                                        title:@"自动申报每日任务"
                                       detail:@"对每日任务组中 TODO 状态的任务发起申报"
                                          def:YES]];
        [self declareField:[AFField boolField:@"autoReceive"
                                        title:@"自动领取任务奖励"
                                       detail:@"领取已完成的文体任务奖励"
                                          def:YES]];
        [self declareField:[AFField boolField:@"autoCoinAsset"
                                        title:@"自动收运动能量"
                                       detail:@"收取运动中心气泡里的运动能量并捡起能量球"
                                          def:YES]];
        self.runInterval = 3600.0;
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

/// Fetch one task group and return its `group.userTaskList` array.
- (nullable NSArray *)taskListForGroup:(NSString *)groupId {
    NSDictionary *root = [self callOperation:@"alipay.tiyubiz.sports.userTaskGroup.query"
                                 jsonRequest:ASportsUserTaskGroupQueryBody(groupId)];
    if (!root) return nil;
    return SPArray(SPPath(root, @"group.userTaskList"));
}

#pragma mark 申报

- (void)stepCompleteTasks {
    if (![self.config boolForKey:@"autoTasks"]) return;

    NSInteger handled = 0;
    NSInteger completed = 0;

    for (NSString *groupId in kAFSportsGroups()) {
        NSArray *tasks = [self taskListForGroup:groupId];
        if (!tasks) continue;

        for (id entry in tasks) {
            if (handled >= kAFSportsMaxTasksPerRun) break;
            NSDictionary *task = SPDict(entry);
            NSDictionary *info = SPDict(task[@"taskInfo"]);
            if (!info) continue;
            if (![SPString(task[@"status"]) isEqualToString:@"TODO"]) continue;

            NSString *bizType = SPString(info[@"bizType"]) ?: @"";
            NSString *taskId = SPString(info[@"taskId"]) ?: @"";
            if (bizType.length == 0 || taskId.length == 0) continue;

            handled += 1;
            if ([self callOperation:@"alipay.tiyubiz.sports.userTask.complete"
                        jsonRequest:ASportsUserTaskCompleteBody(bizType, taskId)]) {
                completed += 1;
                NSString *name = SPString(info[@"taskName"]) ?: taskId;
                [self addLog:@"文体中心🧾完成任务[%@]", name];
            }
        }
    }

    if (handled == 0) {
        [self addLog:@"文体中心没有待申报任务"];
    } else {
        [self addLog:@"文体中心本轮申报 %ld 个，成功 %ld 个", (long)handled, (long)completed];
    }
}

#pragma mark 领奖

- (void)stepReceiveRights {
    if (![self.config boolForKey:@"autoReceive"]) return;

    NSArray *tasks = [self taskListForGroup:kAFSportsRewardGroup];
    if (!tasks) return;

    NSInteger claimed = 0;
    for (id entry in tasks) {
        NSDictionary *task = SPDict(entry);
        NSDictionary *info = SPDict(task[@"taskInfo"]);
        if (!info) continue;
        if (![SPString(task[@"status"]) isEqualToString:@"COMPLETED"]) continue;

        NSString *taskId = SPString(info[@"taskId"]) ?: @"";
        NSString *userTaskId = SPString(task[@"userTaskId"]) ?: @"";
        if (taskId.length == 0 || userTaskId.length == 0) continue;

        NSDictionary *reply = [self callOperation:@"alipay.tiyubiz.sports.userTaskRights.receive"
                                      jsonRequest:[AFAntSportsRpcCall userTaskRightsReceiveWithTaskId:taskId
                                                                                           userTaskId:userTaskId]];
        if (!reply) continue;

        claimed += 1;
        NSString *name = SPString(info[@"taskName"]) ?: taskId;

        // Right names and counts make the log useful; upstream builds the same list.
        NSMutableArray<NSString *> *awards = [NSMutableArray array];
        for (id rule in SPArray(info[@"rightsRuleList"])) {
            NSDictionary *node = SPDict(rule);
            if (!node) continue;
            NSString *rightsName = SPString(node[@"rightsName"]) ?: @"奖励";
            NSInteger count = SPInteger(node[@"baseAwardCount"]);
            [awards addObject:[NSString stringWithFormat:@"%@*%ld", rightsName, (long)count]];
        }
        [self addLog:@"领取奖励🎖️[%@]#%@", name,
               awards.count ? [awards componentsJoinedByString:@" "] : @"奖励"];
    }

    if (claimed == 0) {
        [self addLog:@"文体中心没有可领取的奖励"];
    }
}

#pragma mark 收运动能量

/// Collect the coin bubbles and then sweep up the energy balls.
///
/// DELIBERATE DEVIATION from upstream: `AntSports.receiveCoinAsset()` guards the
/// loop with `if (!data.has("assetId")) return;` -- but `data` is the *parent*
/// object, not the bubble, so the guard is essentially always true (the parent
/// rarely carries an `assetId`) and the method returns without collecting
/// anything. The evident intent is to skip a bubble that has no assetId, which is
/// what this does. Without the fix the whole step is a no-op.
- (void)stepReceiveCoinAssets {
    if (![self.config boolForKey:@"autoCoinAsset"]) return;

    NSDictionary *root = [self callOperation:
                          @"com.alipay.sportshealth.biz.rpc.sportsHealthHomeRpc.queryEnergyBubbleModule"
                                      jsonRequest:[AFAntSportsRpcCall queryCoinBubbleModule]];
    if (!root) return;

    NSArray *bubbles = SPArray(SPPath(root, @"data.recBubbleList"));
    if (bubbles.count == 0) {
        [self addLog:@"运动中心没有可收的能量气泡"];
    } else {
        NSInteger collected = 0;
        for (id entry in bubbles) {
            NSDictionary *bubble = SPDict(entry);
            if (!bubble) continue;

            NSString *assetId = SPString(bubble[@"assetId"]);
            if (assetId.length == 0) continue;   // see the deviation note above

            NSInteger amount = SPInteger(bubble[@"coinAmount"]);
            NSString *title = SPString(bubble[@"simpleSourceName"]) ?: @"运动能量";

            NSDictionary *reply = [self callOperation:@"com.alipay.neverland.biz.rpc.pickBubbleTaskEnergy"
                                          jsonRequest:[AFAntSportsRpcCall receiveCoinAssetWithAssetId:assetId]];
            if (!reply) continue;
            collected += 1;
            [self addLog:@"运动中心🧊领取[%@]奖励[%ld运动能量]", title, (long)amount];
            [NSThread sleepForTimeInterval:0.5];
        }
        if (collected == 0) {
            [self addLog:@"能量气泡都缺少 assetId，未收取"];
        }
    }

    // Upstream sweeps the energy balls unconditionally after the bubbles. Same
    // RPC as above; the request body's `pickAllEnergyBall` flag differs.
    [self callOperation:@"com.alipay.neverland.biz.rpc.pickBubbleTaskEnergy"
            jsonRequest:[AFAntSportsRpcCall pickAllEnergyBall]];
}

#pragma mark Entry point

- (void)performRunWithCompletion:(AFRunCompletion)completion {
    [self stepCompleteTasks];
    [self stepReceiveRights];
    [self stepReceiveCoinAssets];
    completion(AFRunOutcomeSuccess, @"文体中心任务完成");
}

@end
