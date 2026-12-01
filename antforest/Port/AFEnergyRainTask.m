//
//  AFEnergyRainTask.m
//  AntForestPort
//

#import "AFEnergyRainTask.h"
#import "AFGenSupport.h"
#import "AFRpc.h"
#import "Rpc/AFAntForestRpcCall.h"

/// Upstream waits five seconds between starting the rain and settling it, because
/// the round is timed server-side.
static NSTimeInterval const kAFEnergyRainPlayDuration = 5.0;

/// A perfect round yields exactly this much energy; upstream only marks the daily
/// "played" flag in that case.
static NSInteger const kAFEnergyRainPerfectScore = 50;

#pragma mark - Tolerant JSON accessors

static NSDictionary *ERDict(id value) {
    return [value isKindOfClass:[NSDictionary class]] ? (NSDictionary *)value : nil;
}

static NSArray *ERArray(id value) {
    return [value isKindOfClass:[NSArray class]] ? (NSArray *)value : nil;
}

static NSString *ERString(id value) {
    if ([value isKindOfClass:[NSString class]]) return (NSString *)value;
    if ([value isKindOfClass:[NSNumber class]]) return [(NSNumber *)value stringValue];
    return nil;
}

static NSInteger ERInteger(id value) {
    if ([value isKindOfClass:[NSNumber class]]) return [(NSNumber *)value integerValue];
    if ([value isKindOfClass:[NSString class]]) return [(NSString *)value integerValue];
    return 0;
}

static BOOL ERBool(id value) {
    if ([value isKindOfClass:[NSNumber class]]) return [(NSNumber *)value boolValue];
    if ([value isKindOfClass:[NSString class]]) {
        NSString *s = [(NSString *)value lowercaseString];
        return [s isEqualToString:@"true"] || [s isEqualToString:@"1"];
    }
    return NO;
}

@interface AFEnergyRainTask ()
@end

@implementation AFEnergyRainTask

+ (instancetype)task {
    static AFEnergyRainTask *task = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        task = [[AFEnergyRainTask alloc] init];
    });
    return task;
}

- (instancetype)init {
    self = [super initWithIdentifier:@"energyRain"
                               title:@"能量雨"
                             summary:@"能量雨开局与结算（不含赠送好友与结束游戏任务）"];
    if (self) {
        self.runInterval = 2 * 3600.0;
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

#pragma mark 能量雨

/// Returns YES when a round was played and settled.
- (BOOL)playEnergyRain {
    NSDictionary *start = [self callOperation:@"alipay.antforest.forest.h5.startEnergyRain"
                                  jsonRequest:[AFAntForestRpcCall startEnergyRain]];
    if (!start) return NO;

    NSString *token = ERString(start[@"token"]) ?: @"";
    NSDictionary *difficulty = ERDict(start[@"difficultyInfo"]);
    NSArray *bubbles = difficulty ? ERArray(difficulty[@"bubbleEnergyList"]) : nil;
    if (token.length == 0 || bubbles.count == 0) {
        [self addLog:@"能量雨开局返回缺少 token 或气泡列表"];
        return NO;
    }

    NSInteger sum = 0;
    for (id entry in bubbles) {
        sum += ERInteger(entry);
    }

    [NSThread sleepForTimeInterval:kAFEnergyRainPlayDuration];

    // A perfect 50 is the only outcome upstream treats as "game actually played".
    if (sum == kAFEnergyRainPerfectScore) {
        [[AFDailyLedger sharedLedger] markDoneTodayForKey:@"energyRain.play"];
    }

    NSDictionary *settled = [self callOperation:@"alipay.antforest.forest.h5.energyRainSettlement"
                                    jsonRequest:[AFAntForestRpcCall energyRainSettlementWithSaveEnergy:sum
                                                                                                   token:token]];
    if (!settled) return NO;

    [self addLog:@"收能量雨🌧️[%ldg]#[%@]", (long)sum, AFGenCurrentUserId()];
    return YES;
}

#pragma mark Entry point

- (void)performRunWithCompletion:(AFRunCompletion)completion {
    NSDictionary *home = [self callOperation:@"alipay.antforest.forest.h5.queryEnergyRainHome"
                                 jsonRequest:[AFAntForestRpcCall queryEnergyRainHome]];
    if (!home) {
        completion(AFRunOutcomeFailed, @"能量雨状态查询失败");
        return;
    }

    if (!ERBool(home[@"canPlayToday"])) {
        [self addLog:@"今天不能再玩能量雨"];
        completion(AFRunOutcomeSkipped, @"今日不可玩");
        return;
    }

    if (![self playEnergyRain]) {
        completion(AFRunOutcomeFailed, @"能量雨开局失败");
        return;
    }
    completion(AFRunOutcomeSuccess, @"能量雨完成");
}

@end
