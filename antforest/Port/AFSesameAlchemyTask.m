//
//  AFSesameAlchemyTask.m
//  AntForestPort
//

#import "AFSesameAlchemyTask.h"
#import "AFRpc.h"
#import "Rpc/AFAntMemberRpcCall.h"
#import "Rpc/AFAlchemyRpcCall.h"

/// The check-in RPC is shared with the member module; the scene code selects the
/// alchemy flavour. Copied verbatim from SesameAlchemy.java.
static NSString *const kAFAlchemySceneCode = @"alchemy";

/// Only a task in this state can be completed on our side.
static NSString *const kAFAlchemyCheckInReady = @"CAN_COMPLETE";

/// Treasure box states that are worth opening.
static NSString *const kAFAlchemyBoxWaiting = @"WAIT_CLAIM";

#pragma mark - Tolerant JSON accessors

static NSDictionary *SADict(id value) {
    return [value isKindOfClass:[NSDictionary class]] ? (NSDictionary *)value : nil;
}

static NSString *SAString(id value) {
    if ([value isKindOfClass:[NSString class]]) return (NSString *)value;
    if ([value isKindOfClass:[NSNumber class]]) return [(NSNumber *)value stringValue];
    return nil;
}

static NSInteger SAInteger(id value) {
    if ([value isKindOfClass:[NSNumber class]]) return [(NSNumber *)value integerValue];
    if ([value isKindOfClass:[NSString class]]) return [(NSString *)value integerValue];
    return 0;
}

static BOOL SABool(id value) {
    if ([value isKindOfClass:[NSNumber class]]) return [(NSNumber *)value boolValue];
    if ([value isKindOfClass:[NSString class]]) {
        NSString *s = [(NSString *)value lowercaseString];
        return [s isEqualToString:@"true"] || [s isEqualToString:@"1"];
    }
    return NO;
}

static id SAPath(id root, NSString *path) {
    id node = root;
    for (NSString *component in [path componentsSeparatedByString:@"."]) {
        NSDictionary *dict = SADict(node);
        if (!dict) return nil;
        node = dict[component];
        if (node == (id)[NSNull null]) return nil;
    }
    return node;
}

@interface AFSesameAlchemyTask ()
@end

@implementation AFSesameAlchemyTask

+ (instancetype)task {
    static AFSesameAlchemyTask *task = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        task = [[AFSesameAlchemyTask alloc] init];
    });
    return task;
}

- (instancetype)init {
    self = [super initWithIdentifier:@"sesameAlchemy"
                               title:@"芝麻炼金"
                             summary:@"炼金场景每日签到与芝麻积分宝箱（不含自动炼金循环）"];
    if (self) {
        [self declareField:[AFField boolField:@"autoSign"
                                        title:@"自动签到"
                                       detail:@"炼金场景当日未签到时自动签到"
                                          def:YES]];
        [self declareField:[AFField boolField:@"autoPointBox"
                                        title:@"自动开积分宝箱"
                                       detail:@"有待开启的芝麻积分宝箱时自动开启"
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

#pragma mark 签到

- (void)stepSignIn {
    if (![self.config boolForKey:@"autoSign"]) return;

    AFDailyLedger *ledger = [AFDailyLedger sharedLedger];
    if (![ledger shouldRunTodayForKey:@"sesameAlchemy.signIn"]) {
        [self addLog:@"芝麻炼金今日已签到"];
        return;
    }

    NSDictionary *checkIn = [self callOperation:
                             @"com.antgroup.zmxy.zmmemberop.biz.rpc.pointtask.CheckInTaskRpcManager.queryTaskLists"
                                    jsonRequest:[AFAntMemberRpcCall alchemyQueryCheckInWithScenecode:kAFAlchemySceneCode]];
    if (!checkIn) return;

    NSDictionary *currentDay = SADict(SAPath(checkIn, @"data.currentDateCheckInTaskVO"));
    if (!currentDay) {
        [self addLog:@"芝麻炼金今日没有签到任务"];
        [ledger markDoneTodayForKey:@"sesameAlchemy.signIn"];
        return;
    }

    NSString *status = SAString(currentDay[@"status"]) ?: @"";
    if (![status isEqualToString:kAFAlchemyCheckInReady]) {
        [self addLog:@"芝麻炼金签到状态为 %@，跳过", status];
        [ledger markDoneTodayForKey:@"sesameAlchemy.signIn"];
        return;
    }

    NSString *checkInDate = SAString(currentDay[@"checkInDate"]) ?: @"";
    if (checkInDate.length == 0) {
        [self addLog:@"芝麻炼金签到缺少 checkInDate，跳过"];
        return;
    }

    NSDictionary *reply = [self callOperation:
                           @"com.antgroup.zmxy.zmmemberop.biz.rpc.pointtask.CheckInTaskRpcManager.completeTask"
                                 jsonRequest:[AFAntMemberRpcCall zmCheckInCompleteTaskWithCheckInDate:checkInDate
                                                                                            sceneCode:kAFAlchemySceneCode]];
    if (!reply) return;

    NSDictionary *prize = SADict(reply[@"data"]);
    NSInteger amount = SAInteger(prize[@"zmlNum"]);
    if (amount == 0) {
        amount = SAInteger(SADict(prize[@"prize"])[@"num"]);
    }
    if (amount == 0) {
        amount = SAInteger(prize[@"awardPoint"]);
    }
    [self addLog:@"芝麻炼金📅签到#获得[%ld]", (long)amount];
    [ledger markDoneTodayForKey:@"sesameAlchemy.signIn"];
}

#pragma mark 积分宝箱

- (void)stepPointTreasureBox {
    if (![self.config boolForKey:@"autoPointBox"]) return;

    NSDictionary *box = [self callOperation:
                         @"com.antgroup.zmxy.zmmemberop.biz.rpc.PointHomeRpcManager.queryTreasureBox"
                                   jsonRequest:[AFAlchemyRpcCall queryPointTreasureBox]];
    if (!box) return;

    NSDictionary *data = SADict(box[@"data"]);
    if (!data || !SABool(data[@"hasBox"])) {
        [self addLog:@"芝麻积分没有待开启的宝箱"];
        return;
    }
    if (![SAString(data[@"status"]) isEqualToString:kAFAlchemyBoxWaiting]) {
        [self addLog:@"芝麻积分宝箱状态为 %@，暂不开启", SAString(data[@"status"]) ?: @"未知"];
        return;
    }

    NSInteger fallback = SAInteger(data[@"rewardAmount"]);
    NSDictionary *opened = [self callOperation:
                            @"com.antgroup.zmxy.zmmemberop.biz.rpc.PointHomeRpcManager.openTreasureBox"
                                      jsonRequest:[AFAlchemyRpcCall openPointTreasureBox]];
    if (!opened) return;

    NSDictionary *openData = SADict(opened[@"data"]);
    NSInteger amount = openData ? SAInteger(openData[@"rewardAmount"]) : fallback;
    if (amount == 0) amount = fallback;
    [self addLog:@"芝麻积分🎁宝箱#获得[%ld芝麻粒]", (long)amount];
}

#pragma mark Entry point

- (void)performRunWithCompletion:(AFRunCompletion)completion {
    [self stepSignIn];
    [self stepPointTreasureBox];
    completion(AFRunOutcomeSuccess, @"芝麻炼金完成");
}

@end
