//
//  AFConsumeGoldTask.m
//  AntForestPort
//

#import "AFConsumeGoldTask.h"
#import "AFRpc.h"
#import "Rpc/AFConsumeGoldRpcCall.h"

/// Task scenes the Android module walks, in order.
static NSArray<NSString *> *kAFConsumeGoldScenes(void) {
    static NSArray<NSString *> *scenes = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        scenes = @[@"CG_TASK_LIST", @"HOME_NAVIGATION", @"CG_SIGNIN_AD_FEEDS",
                   @"SURPRISE_TASK", @"CG_BROWSER_AD_FEEDS"];
    });
    return scenes;
}

/// The Android module re-queries a scene whenever it signed up or submitted a
/// task, without a bound. Capping it keeps a misbehaving backend from looping.
static NSInteger const kAFConsumeGoldMaxTaskPasses = 3;

/// Guard for the coin-draw loop so a bad token count cannot spin for long.
static NSInteger const kAFConsumeGoldMaxDraws = 50;

#pragma mark - Tolerant JSON accessors

static NSDictionary *CGDict(id value) {
    return [value isKindOfClass:[NSDictionary class]] ? (NSDictionary *)value : nil;
}

static NSArray *CGArray(id value) {
    return [value isKindOfClass:[NSArray class]] ? (NSArray *)value : nil;
}

static NSString *CGString(id value) {
    if ([value isKindOfClass:[NSString class]]) return (NSString *)value;
    if ([value isKindOfClass:[NSNumber class]]) return [(NSNumber *)value stringValue];
    return nil;
}

static NSInteger CGInteger(id value) {
    if ([value isKindOfClass:[NSNumber class]]) return [(NSNumber *)value integerValue];
    if ([value isKindOfClass:[NSString class]]) return [(NSString *)value integerValue];
    return 0;
}

static BOOL CGBool(id value) {
    if ([value isKindOfClass:[NSNumber class]]) return [(NSNumber *)value boolValue];
    if ([value isKindOfClass:[NSString class]]) {
        NSString *s = [(NSString *)value lowercaseString];
        return [s isEqualToString:@"true"] || [s isEqualToString:@"1"];
    }
    return NO;
}

static NSString *CGUUID(void) {
    // Java's UUID.toString() is lower-case; keep the same shape.
    return [[[NSUUID UUID] UUIDString] lowercaseString];
}

/// Hand-ported `ConsumeGoldRpcCall.getRequestId`: concatenate the second half of
/// each UUID group and upper-case the result.
static NSString *CGRequestId(void) {
    NSString *uuid = CGUUID();
    NSMutableString *out = [NSMutableString string];
    for (NSString *part in [uuid componentsSeparatedByString:@"-"]) {
        NSUInteger half = part.length / 2;
        if (half < part.length) [out appendString:[part substringFromIndex:half]];
    }
    return [out uppercaseString];
}

#pragma mark - Hand-ported request bodies
//
// Four operations could not be generated because they need a fresh UUID per
// call. The payloads are copied verbatim from ConsumeGoldRpcCall.java.

static NSString *CGBodyTaskV2Index(NSString *sceneCode) {
    return [NSString stringWithFormat:
            @"[{\"alipayAppVersion\":\"10.5.36.8100\",\"appClient\":\"Android\","
             "\"appSource\":\"consumeGold\",\"cacheMap\":{},\"clientTraceId\":\"%@\","
             "\"clientVersion\":\"6.3.0\",\"favoriteStatus\":\"LowVersion\","
             "\"taskSceneCode\":\"%@\",\"userType\":\"new\"}]",
            CGUUID(), sceneCode ?: @""];
}

static NSString *CGBodyIndex(void) {
    return [NSString stringWithFormat:
            @"[{\"appSource\":\"consumeGold\",\"cacheMap\":{},\"clientTraceId\":\"%@\","
             "\"clientVersion\":\"6.3.0\",\"favoriteStatus\":\"LowVersion\"}]",
            CGUUID()];
}

static NSString *CGBodyPromoTrigger(void) {
    return [NSString stringWithFormat:
            @"[{\"appSource\":\"consumeGold\",\"cacheMap\":{},\"clientTraceId\":\"%@\","
             "\"clientVersion\":\"6.3.0\",\"favoriteStatus\":\"UnFavorite\",\"requestId\":\"%@\"}]",
            CGUUID(), CGRequestId()];
}

static NSString *CGBodyAdvertisement(NSString *outBizNo) {
    return [NSString stringWithFormat:
            @"[{\"appSource\":\"consumeGold\",\"cacheMap\":{},\"clientTraceId\":\"%@\","
             "\"clientVersion\":\"6.3.0\",\"favoriteStatus\":\"UnFavorite\",\"outBizNo\":\"%@\","
             "\"type\":\"HOME_PROMO_ADVERTISEMENT\",\"userType\":\"new\"}]",
            CGUUID(), outBizNo ?: @""];
}

@interface AFConsumeGoldTask ()
@end

@implementation AFConsumeGoldTask

+ (instancetype)task {
    static AFConsumeGoldTask *task = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        task = [[AFConsumeGoldTask alloc] init];
    });
    return task;
}

- (instancetype)init {
    self = [super initWithIdentifier:@"consumeGold"
                               title:@"消费金"
                             summary:@"消费金签到开箱、五组任务场景申报与领奖、投币抽奖"];
    if (self) {
        [self declareField:[AFField boolField:@"autoSignIn"
                                        title:@"自动签到开箱"
                                       detail:@"当日未签到时自动开箱领取金币"
                                          def:YES]];
        [self declareField:[AFField boolField:@"autoTasks"
                                        title:@"自动做任务"
                                       detail:@"申报 / 提交 / 领取各组任务奖励"
                                          def:YES]];
        [self declareField:[AFField boolField:@"autoDraw"
                                        title:@"自动投币抽奖"
                                       detail:@"有剩余消费金代币时自动投币并上报广告"
                                          def:YES]];
        // The Android module gates on a six-hour gap between runs.
        self.runInterval = 6 * 3600.0;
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
    if (![self.config boolForKey:@"autoSignIn"]) return;

    NSDictionary *calendar = [self callOperation:@"alipay.mobile.ipsponsorprod.consume.gold.task.signin.calendar"
                                     jsonRequest:[AFConsumeGoldRpcCall signinCalendar]];
    if (!calendar) return;

    if (CGBool(calendar[@"isSignInToday"])) {
        [self addLog:@"消费金今日已签到"];
        return;
    }

    NSDictionary *award = [self callOperation:@"alipay.mobile.ipsponsorprod.consume.gold.task.openBoxAward"
                                  jsonRequest:[AFConsumeGoldRpcCall openBoxAward]];
    if (!award) return;

    NSInteger amount = CGInteger(award[@"amount"]);
    [self addLog:@"消费金签到💰[%ld金币]", (long)amount];
}

#pragma mark 任务

- (void)triggerReceiveForTaskId:(NSString *)taskId title:(NSString *)title {
    NSDictionary *reply = [self callOperation:@"alipay.mobile.ipsponsorprod.consume.gold.taskV2.trigger"
                                  jsonRequest:[AFConsumeGoldRpcCall taskV2TriggerReceiveWithTaskId:taskId]];
    if (!reply) return;
    NSInteger amount = CGInteger(reply[@"receiveAmount"]);
    [self addLog:@"赚消费金💰[%@]#%ld", title.length ? title : taskId, (long)amount];
}

- (void)triggerSignUpForTaskId:(NSString *)taskId {
    [self callOperation:@"alipay.mobile.ipsponsorprod.consume.gold.taskV2.trigger"
            jsonRequest:[AFConsumeGoldRpcCall taskV2TriggerSignUpWithTaskId:taskId]];
}

- (void)triggerSendForTaskId:(NSString *)taskId {
    [self callOperation:@"alipay.mobile.ipsponsorprod.consume.gold.taskV2.trigger"
            jsonRequest:[AFConsumeGoldRpcCall taskV2TriggerSendWithTaskId:taskId]];
}

/// One pass over one scene. Returns `YES` when a task changed state and the
/// scene is worth re-querying.
- (BOOL)runTaskPassForScene:(NSString *)sceneCode {
    NSDictionary *root = [self callOperation:@"alipay.mobile.ipsponsorprod.consume.gold.taskV2.index"
                                 jsonRequest:CGBodyTaskV2Index(sceneCode)];
    if (!root) return NO;

    NSArray *taskList = CGArray(root[@"taskList"]);
    BOOL dirty = NO;

    for (id entry in taskList) {
        NSDictionary *task = CGDict(entry);
        NSDictionary *ext = CGDict(task[@"extInfo"]);
        if (!ext) continue;

        NSString *status = CGString(ext[@"taskStatus"]) ?: @"";
        NSString *title = CGString(ext[@"title"]) ?: @"";
        NSString *taskId = CGString(ext[@"actionBizId"]) ?: @"";
        if (taskId.length == 0) continue;

        if ([status isEqualToString:@"TO_RECEIVE"]) {
            [self triggerReceiveForTaskId:taskId title:title];
        } else if ([status isEqualToString:@"NONE_SIGNUP"]) {
            [self triggerSignUpForTaskId:taskId];
            [NSThread sleepForTimeInterval:1.0];
            [self triggerSendForTaskId:taskId];
            dirty = YES;
        } else if ([status isEqualToString:@"SIGNUP_COMPLETE"]) {
            [self triggerSendForTaskId:taskId];
            dirty = YES;
        }
    }
    return dirty;
}

- (void)stepTasks {
    if (![self.config boolForKey:@"autoTasks"]) return;

    for (NSString *sceneCode in kAFConsumeGoldScenes()) {
        for (NSInteger pass = 0; pass < kAFConsumeGoldMaxTaskPasses; pass++) {
            if (![self runTaskPassForScene:sceneCode]) break;
            [self addLog:@"场景 %@ 有任务状态变化，重新拉取（第 %ld 轮）",
                   sceneCode, (long)(pass + 1)];
        }
    }
}

#pragma mark 投币抽奖

- (void)stepDraw {
    if (![self.config boolForKey:@"autoDraw"]) return;

    NSDictionary *root = [self callOperation:@"alipay.mobile.ipsponsorprod.consume.gold.index"
                                 jsonRequest:CGBodyIndex()];
    if (!root) return;

    NSDictionary *homePromo = CGDict(root[@"homePromoInfoDTO"]);
    NSArray *tokens = CGArray(homePromo[@"homePromoTokenDTOList"]);
    if (!tokens) tokens = CGArray(root[@"homePromoTokenDTOList"]);

    NSInteger left = 0;
    for (id entry in tokens) {
        NSDictionary *token = CGDict(entry);
        if (!token) continue;
        if (![CGString(token[@"tokenType"]) isEqualToString:@"CONSUME_GOLD"]) continue;
        left = CGInteger(token[@"tokenLeftAmount"]);
        break;
    }

    if (left <= 0) {
        [self addLog:@"没有剩余的消费金代币"];
        return;
    }

    NSInteger draws = MIN(left, kAFConsumeGoldMaxDraws);
    NSInteger total = 0;
    for (NSInteger i = 0; i < draws; i++) {
        NSDictionary *prize = [self callOperation:@"alipay.mobile.ipsponsorprod.consume.gold.index.promo.trigger"
                                      jsonRequest:CGBodyPromoTrigger()];
        if (!prize) break;

        NSDictionary *info = CGDict(prize[@"homePromoPrizeInfoDTO"]);
        NSInteger quantity = CGInteger(info[@"quantity"]);
        total += quantity;
        [self addLog:@"赚消费金💰[投5币抽]#%ld", (long)quantity];

        NSDictionary *ad = CGDict(info[@"promoAdvertisementInfo"]);
        NSString *outBizNo = CGString(ad[@"outBizNo"]);
        if (outBizNo.length) {
            [self callOperation:@"alipay.mobile.ipsponsorprod.consume.gold.send.promo.advertisement"
                    jsonRequest:CGBodyAdvertisement(outBizNo)];
        }
    }
    if (draws > 0) {
        [self addLog:@"投币抽奖完成：%ld 次，合计 %ld", (long)draws, (long)total];
    }
}

#pragma mark Entry point

- (void)performRunWithCompletion:(AFRunCompletion)completion {
    [self stepSignIn];
    [self stepTasks];
    [self stepDraw];
    completion(AFRunOutcomeSuccess, @"消费金任务完成");
}

@end
