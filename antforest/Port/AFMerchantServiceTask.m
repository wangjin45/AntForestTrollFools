//
//  AFMerchantServiceTask.m
//  AntForestPort
//

#import "AFMerchantServiceTask.h"
#import "AFRpc.h"
#import "Rpc/AFMerchantServiceRpcCall.h"

/// Only the "MORE" module carries the tasks this module is meant to advance.
static NSString *const kAFMerchantMorePlanCode = @"MORE";

/// Upstream paces action-producing requests five seconds apart because the
/// server settles them asynchronously.
static NSTimeInterval const kAFMerchantActionPace = 5.0;

static NSInteger const kAFMerchantMaxActionsPerTask = 20;

#pragma mark - Tolerant JSON accessors

static NSDictionary *MCDict(id value) {
    return [value isKindOfClass:[NSDictionary class]] ? (NSDictionary *)value : nil;
}

static NSArray *MCArray(id value) {
    return [value isKindOfClass:[NSArray class]] ? (NSArray *)value : nil;
}

static NSString *MCString(id value) {
    if ([value isKindOfClass:[NSString class]]) return (NSString *)value;
    if ([value isKindOfClass:[NSNumber class]]) return [(NSNumber *)value stringValue];
    return nil;
}

static NSInteger MCInteger(id value) {
    if ([value isKindOfClass:[NSNumber class]]) return [(NSNumber *)value integerValue];
    if ([value isKindOfClass:[NSString class]]) return [(NSString *)value integerValue];
    return 0;
}

static BOOL MCBool(id value) {
    if ([value isKindOfClass:[NSNumber class]]) return [(NSNumber *)value boolValue];
    if ([value isKindOfClass:[NSString class]]) {
        NSString *s = [(NSString *)value lowercaseString];
        return [s isEqualToString:@"true"] || [s isEqualToString:@"1"];
    }
    return NO;
}

@interface AFMerchantServiceTask ()
@end

@implementation AFMerchantServiceTask

+ (instancetype)task {
    static AFMerchantServiceTask *task = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        task = [[AFMerchantServiceTask alloc] init];
    });
    return task;
}

- (instancetype)init {
    self = [super initWithIdentifier:@"merchantService"
                               title:@"商家服务"
                             summary:@"商家任务推进与商家积分球领取（zcj 签到走原生通道，未移植）"];
    if (self) {
        [self declareField:[AFField boolField:@"autoTasks"
                                        title:@"自动做商家任务"
                                       detail:@"浏览任务自动领取并推进，达标后领奖励"
                                          def:YES]];
        [self declareField:[AFField boolField:@"autoBalls"
                                        title:@"自动领取积分球"
                                       detail:@"收取商家服务页的积分球"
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

#pragma mark 单个任务

/// `getActionCode`: prefer the button's extInfo actionCode, otherwise derive one
/// from the task code when the task pays immediately. Returns nil when neither
/// applies, which makes the caller skip the task.
- (nullable NSString *)actionCodeForTask:(NSDictionary *)task {
    id extInfo = nil;
    NSDictionary *button = MCDict(task[@"button"]);
    if (button) {
        extInfo = button[@"extInfo"];
        if (extInfo == [NSNull null]) extInfo = nil;
    }
    NSDictionary *extDict = MCDict(extInfo);
    NSString *actionCode = MCString(extDict[@"actionCode"]);
    if (actionCode.length) return [actionCode stringByAppendingString:@"_VIEWED"];

    if (task[@"sendPointImmediately"] != nil) {
        NSString *taskCode = MCString(task[@"taskCode"]);
        if (taskCode.length) return [taskCode stringByAppendingString:@"_VIEWED"];
    }
    return nil;
}

- (BOOL)finishTaskWithExtendLog:(NSDictionary *)task {
    id extendLog = task[@"extendLog"];
    NSDictionary *extend = MCDict(extendLog);
    if (!extend) return NO;
    NSString *bizId = MCString(MCDict(extend[@"bizExtMap"])[@"bizId"]);
    if (bizId.length == 0) return NO;

    NSDictionary *reply = [self callOperation:@"com.alipay.adtask.biz.mobilegw.service.task.finish"
                                  jsonRequest:[AFMerchantServiceRpcCall taskFinishWithBizId:bizId]];
    if (!reply) return NO;

    NSString *title = MCString(task[@"title"]) ?: @"商家任务";
    NSString *reward = MCString(task[@"reward"]) ?: @"0";
    [self addLog:@"商家服务🏪[%@]#获得[%@商家积分]", title, reward];
    return YES;
}

/// Drive one task from its current status to done.
- (void)advanceTask:(NSDictionary *)task {
    NSString *status = MCString(task[@"status"]) ?: @"";

    // NEED_RECEIVE means the reward is already waiting; upstream leaves it alone.
    if ([status isEqualToString:@"NEED_RECEIVE"]) return;

    if (task[@"extendLog"] != nil) {
        [self finishTaskWithExtendLog:task];
        return;
    }

    NSString *actionCode = [self actionCodeForTask:task];
    if (actionCode.length == 0) return;

    NSDictionary *query = [self callOperation:@"alipay.mrchservbase.task.query.by.actioncode"
                                  jsonRequest:[AFMerchantServiceRpcCall taskQueryByActionCodeWithActionCode:actionCode]];
    if (!query) return;

    if ([status isEqualToString:@"UNRECEIVED"]) {
        NSString *taskCode = MCString(task[@"taskCode"]);
        if (taskCode.length == 0) return;
        NSDictionary *received = [self callOperation:@"alipay.mrchservbase.sqyj.task.receive"
                                         jsonRequest:[AFMerchantServiceRpcCall taskReceiveWithTaskCode:taskCode]];
        if (!received) return;
    }

    NSInteger target = MCInteger(task[@"target"]);
    NSInteger current = MCInteger(task[@"current"]);
    NSInteger remaining = MAX((NSInteger)0, target - current);
    remaining = MIN(remaining, kAFMerchantMaxActionsPerTask);

    NSString *title = MCString(task[@"title"]) ?: @"商家任务";
    for (NSInteger i = 0; i < remaining; i++) {
        NSDictionary *reply = [self callOperation:@"alipay.mrchservbase.biz.task.action.produce"
                                      jsonRequest:[AFMerchantServiceRpcCall taskActionProduceWithActionCode:actionCode]];
        if (reply) {
            if (target > 1) {
                NSInteger done = MIN(target, current + i + 1);
                [self addLog:@"商家服务🏪完成[%@]（%ld/%ld）", title, (long)done, (long)target];
            } else {
                [self addLog:@"商家服务🏪完成[%@]", title];
            }
        }
        [NSThread sleepForTimeInterval:kAFMerchantActionPace];
    }
}

#pragma mark 积分球

- (void)stepBalls {
    if (![self.config boolForKey:@"autoBalls"]) return;

    NSDictionary *root = [self callOperation:@"alipay.mrchservbase.mrchpoint.ball.query.v1"
                                 jsonRequest:[AFMerchantServiceRpcCall ballQueryV1]];
    if (!root) return;

    NSArray *balls = MCArray(MCDict(root[@"data"])[@"pointBalls"]);
    if (balls.count == 0) {
        [self addLog:@"商家服务没有可领取的积分球"];
        return;
    }

    NSInteger received = 0;
    for (id entry in balls) {
        NSDictionary *ball = MCDict(entry);
        if (!ball) continue;
        NSString *ballId = MCString(ball[@"id"]);
        if (ballId.length == 0) continue;
        NSString *ballName = MCString(ball[@"name"]) ?: @"积分球";

        NSDictionary *reply = [self callOperation:@"alipay.mrchservbase.mrchpoint.ball.receive"
                                      jsonRequest:[AFMerchantServiceRpcCall ballReceiveWithBallIds:ballId]];
        if (!reply) continue;

        NSString *pointReceived = MCString(MCDict(reply[@"data"])[@"pointReceived"]) ?: @"0";
        received += 1;
        [self addLog:@"商家服务🏪领取[%@]#获得[%@商家积分]", ballName, pointReceived];
    }
    if (received == 0) {
        [self addLog:@"积分球一个都没领到"];
    }
}

#pragma mark Entry point

- (void)performRunWithCompletion:(AFRunCompletion)completion {
    NSDictionary *check = [self callOperation:@"alipay.mrchservbase.mrchbusiness.sign.transcode.check"
                                  jsonRequest:[AFMerchantServiceRpcCall transcodeCheck]];
    if (!check) {
        completion(AFRunOutcomeFailed, @"商家服务开通状态查询失败");
        return;
    }
    if (!MCBool(MCDict(check[@"data"])[@"isOpened"])) {
        [self addLog:@"商家服务🏪未开通"];
        completion(AFRunOutcomeSkipped, @"商家服务未开通");
        return;
    }

    if ([self.config boolForKey:@"autoTasks"]) {
        NSDictionary *root = [self callOperation:@"alipay.mrchservbase.zcj.taskList.query.v2"
                                     jsonRequest:[AFMerchantServiceRpcCall taskListQueryV2]];
        NSArray *modules = root ? MCArray(MCDict(root[@"data"])[@"moduleList"]) : nil;
        for (id entry in modules) {
            NSDictionary *module = MCDict(entry);
            if (!module) continue;
            if (![MCString(module[@"planCode"]) isEqualToString:kAFMerchantMorePlanCode]) continue;
            for (id taskEntry in MCArray(module[@"taskList"])) {
                NSDictionary *task = MCDict(taskEntry);
                if (!task) continue;
                [self advanceTask:task];
            }
        }
    }

    [self stepBalls];
    completion(AFRunOutcomeSuccess, @"商家服务完成");
}

@end
