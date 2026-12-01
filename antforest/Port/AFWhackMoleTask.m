//
//  AFWhackMoleTask.m
//  AntForestPort
//

#import "AFWhackMoleTask.h"
#import "AFGenSupport.h"
#import "AFRpc.h"
#import "Rpc/AFAntForestRpcCall.h"

/// Copied verbatim from WhackMole.java.
static NSString *const kAFWhackSource = @"senlinguangchangdadishu";

/// Upstream waits until the round is close to six seconds old before settling,
/// leaving a 200 ms margin.
static NSTimeInterval const kAFWhackRoundDuration = 6.0;
static NSTimeInterval const kAFWhackSettleMargin = 0.2;

/// Gap between two hits, random within this range so the pattern is not uniform.
static NSTimeInterval const kAFWhackPaceMinimum = 0.100;
static NSTimeInterval const kAFWhackPaceMaximum = 0.300;

#pragma mark - Hand-ported request bodies
//
// Both mirror AntForestRpcCall.oldwhackMole / oldsettlementWhackMole exactly,
// including the version field, which is computed from the host app version.

static NSString *AFWhackBody(long long moleId, NSString *token) {
    return [NSString stringWithFormat:
            @"[{\"moleId\":%lld,\"source\":\"%@\",\"token\":\"%@\",\"version\":\"%@\"}]",
            moleId, kAFWhackSource, token ?: @"", AFGenForestApiVersion()];
}

static NSString *AFWhackSettlementBody(NSString *token, NSArray<NSNumber *> *moleIds) {
    NSMutableArray<NSString *> *parts = [NSMutableArray arrayWithCapacity:moleIds.count];
    for (NSNumber *identifier in moleIds) {
        [parts addObject:[NSString stringWithFormat:@"%lld", identifier.longLongValue]];
    }
    return [NSString stringWithFormat:
            @"[{\"moleIdList\":[%@],\"settlementScene\":\"NORMAL\",\"source\":\"%@\","
            @"\"token\":\"%@\",\"version\":\"%@\"}]",
            [parts componentsJoinedByString:@","], kAFWhackSource, token ?: @"",
            AFGenForestApiVersion()];
}

#pragma mark - Tolerant JSON accessors

static NSDictionary *WMDict(id value) {
    return [value isKindOfClass:[NSDictionary class]] ? (NSDictionary *)value : nil;
}

static NSArray *WMArray(id value) {
    return [value isKindOfClass:[NSArray class]] ? (NSArray *)value : nil;
}

static NSString *WMString(id value) {
    if ([value isKindOfClass:[NSString class]]) return (NSString *)value;
    if ([value isKindOfClass:[NSNumber class]]) return [(NSNumber *)value stringValue];
    return nil;
}

static long long WMLongLong(id value) {
    if ([value isKindOfClass:[NSNumber class]]) return [(NSNumber *)value longLongValue];
    if ([value isKindOfClass:[NSString class]]) return [(NSString *)value longLongValue];
    return 0;
}

static BOOL WMBool(id value) {
    if ([value isKindOfClass:[NSNumber class]]) return [(NSNumber *)value boolValue];
    if ([value isKindOfClass:[NSString class]]) {
        NSString *s = [(NSString *)value lowercaseString];
        return [s isEqualToString:@"true"] || [s isEqualToString:@"1"];
    }
    return NO;
}

@interface AFWhackMoleTask ()
@end

@implementation AFWhackMoleTask

+ (instancetype)task {
    static AFWhackMoleTask *task = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        task = [[AFWhackMoleTask alloc] init];
    });
    return task;
}

- (instancetype)init {
    self = [super initWithIdentifier:@"whackMole"
                               title:@"森林打地鼠"
                             summary:@"兼容模式：开始一局、打掉带能量球的地鼠、结算领能量"];
    if (self) {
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

#pragma mark Entry point

- (void)performRunWithCompletion:(AFRunCompletion)completion {
    AFDailyLedger *ledger = [AFDailyLedger sharedLedger];
    if (![ledger shouldRunTodayForKey:@"whackMole.round"]) {
        [self addLog:@"今日打地鼠次数已用完"];
        completion(AFRunOutcomeSkipped, @"今日已打过");
        return;
    }

    NSDate *roundStart = [NSDate date];

    NSDictionary *start = [self callOperation:@"alipay.antforest.forest.h5.startWhackMole"
                                  jsonRequest:[AFAntForestRpcCall oldstartWhackMoleWithSource:kAFWhackSource]];
    if (!start) {
        completion(AFRunOutcomeFailed, @"打地鼠开局失败");
        return;
    }
    if (!WMBool(start[@"canPlayToday"])) {
        [self addLog:@"今日打地鼠次数已达上限"];
        [ledger markDoneTodayForKey:@"whackMole.round"];
        completion(AFRunOutcomeSkipped, @"今日已达上限");
        return;
    }

    NSString *token = WMString(start[@"token"]) ?: @"";
    NSArray *moles = WMArray(start[@"moleInfo"]);
    if (token.length == 0 || moles.count == 0) {
        [self addLog:@"打地鼠开局返回缺少 token 或地鼠信息"];
        completion(AFRunOutcomeFailed, @"开局数据不完整");
        return;
    }

    NSMutableArray<NSNumber *> *allIds = [NSMutableArray array];
    NSMutableArray<NSNumber *> *bubbleIds = [NSMutableArray array];
    for (id entry in moles) {
        NSDictionary *mole = WMDict(entry);
        if (!mole) continue;
        long long identifier = WMLongLong(mole[@"id"]);
        if (identifier == 0) continue;
        [allIds addObject:@(identifier)];
        if (mole[@"bubbleId"] != nil) {
            [bubbleIds addObject:@(identifier)];
        }
    }

    // Hit only the moles that carry an energy bubble; the rest go into the
    // settlement list, which is what earns the round's total.
    NSInteger hitCount = 0;
    for (NSUInteger index = 0; index < bubbleIds.count; index++) {
        long long identifier = bubbleIds[index].longLongValue;
        NSDictionary *reply = [self callOperation:@"alipay.antforest.forest.h5.whackMole"
                                      jsonRequest:AFWhackBody(identifier, token)];
        if (reply) {
            NSInteger energy = [reply[@"energyAmount"] isKindOfClass:[NSNumber class]]
                ? [(NSNumber *)reply[@"energyAmount"] integerValue]
                : 0;
            hitCount += 1;
            [self addLog:@"森林能量⚡️[兼容打地鼠:%lld+%ldg]", identifier, (long)energy];
            if (index + 1 < bubbleIds.count) {
                NSTimeInterval span = kAFWhackPaceMaximum - kAFWhackPaceMinimum;
                NSTimeInterval pause = kAFWhackPaceMinimum + span * (double)arc4random() / 4294967296.0;
                [NSThread sleepForTimeInterval:pause];
            }
        }
    }

    NSMutableArray<NSNumber *> *remaining = [NSMutableArray array];
    for (NSNumber *identifier in allIds) {
        if ([bubbleIds containsObject:identifier]) continue;
        [remaining addObject:identifier];
        if (remaining.count >= 10) break;   // upstream caps this at moleCount
    }

    // Settle close to six seconds into the round, as upstream does.
    NSTimeInterval elapsed = -[roundStart timeIntervalSinceNow];
    NSTimeInterval wait = kAFWhackRoundDuration - elapsed - kAFWhackSettleMargin;
    if (wait > 0) {
        [NSThread sleepForTimeInterval:wait];
    }

    NSDictionary *settled = [self callOperation:@"alipay.antforest.forest.h5.settlementWhackMole"
                                    jsonRequest:AFWhackSettlementBody(token, remaining)];
    if (!settled) {
        completion(AFRunOutcomeFailed, @"打地鼠结算失败");
        return;
    }

    NSInteger total = [settled[@"totalEnergy"] isKindOfClass:[NSNumber class]]
        ? [(NSNumber *)settled[@"totalEnergy"] integerValue]
        : 0;
    [self addLog:@"森林能量⚡️[兼容模式完成(打%ld个)总能量+%ldg]",
           (long)(remaining.count + hitCount), (long)total];
    [ledger markDoneTodayForKey:@"whackMole.round"];
    completion(AFRunOutcomeSuccess, @"打地鼠完成");
}

@end
