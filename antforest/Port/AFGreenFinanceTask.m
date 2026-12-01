//
//  AFGreenFinanceTask.m
//  AntForestPort
//

#import "AFGreenFinanceTask.h"
#import "AFRpc.h"
#import "Rpc/AFGreenFinanceRpcCall.h"

/// Campaign whose weekly rating reward is collected. Copied verbatim from
/// GreenFinance.java.
static NSString *const kAFGreenCampId = @"CP14664674";

#pragma mark - Tolerant JSON accessors

static NSDictionary *GFDict(id value) {
    return [value isKindOfClass:[NSDictionary class]] ? (NSDictionary *)value : nil;
}

static NSArray *GFArray(id value) {
    return [value isKindOfClass:[NSArray class]] ? (NSArray *)value : nil;
}

static NSString *GFString(id value) {
    if ([value isKindOfClass:[NSString class]]) return (NSString *)value;
    if ([value isKindOfClass:[NSNumber class]]) return [(NSNumber *)value stringValue];
    return nil;
}

static BOOL GFBool(id value) {
    if ([value isKindOfClass:[NSNumber class]]) return [(NSNumber *)value boolValue];
    if ([value isKindOfClass:[NSString class]]) {
        NSString *s = [(NSString *)value lowercaseString];
        return [s isEqualToString:@"true"] || [s isEqualToString:@"1"];
    }
    return NO;
}

static id GFPath(id root, NSString *path) {
    id node = root;
    for (NSString *component in [path componentsSeparatedByString:@"."]) {
        NSDictionary *dict = GFDict(node);
        if (!dict) return nil;
        node = dict[component];
        if (node == (id)[NSNull null]) return nil;
    }
    return node;
}

/// Week-of-year in UTC for a date, used to answer "is this reward from the
/// current week?". Paired with a UTC calendar so both sides agree.
static NSInteger GFWeekNumber(NSDate *date) {
    if (!date) return NSNotFound;
    NSCalendar *calendar = [[NSCalendar alloc] initWithCalendarIdentifier:NSCalendarIdentifierISO8601];
    calendar.timeZone = [NSTimeZone timeZoneWithAbbreviation:@"UTC"];
    return [calendar component:NSCalendarUnitWeekOfYear fromDate:date];
}

/// Parse the ISO-8601-ish `bizTime` the campaign uses: `yyyy-MM-dd'T'HH:mm:ss.SSS'Z'`.
static NSDate *GFParseBizTime(NSString *text) {
    if (text.length == 0) return nil;
    static NSISO8601DateFormatter *withFractional = nil;
    static NSISO8601DateFormatter *plain = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        withFractional = [[NSISO8601DateFormatter alloc] init];
        withFractional.formatOptions = NSISO8601DateFormatWithInternetDateTime |
                                       NSISO8601DateFormatWithFractionalSeconds;
        plain = [[NSISO8601DateFormatter alloc] init];
        plain.formatOptions = NSISO8601DateFormatWithInternetDateTime;
    });
    return [withFractional dateFromString:text] ?: [plain dateFromString:text];
}

@interface AFGreenFinanceTask ()
@end

@implementation AFGreenFinanceTask

+ (instancetype)task {
    static AFGreenFinanceTask *task = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        task = [[AFGreenFinanceTask alloc] init];
    });
    return task;
}

- (instancetype)init {
    self = [super initWithIdentifier:@"greenFinance"
                               title:@"绿色经营"
                             summary:@"绿色经营开通状态判断与评级奖品领取（签到与任务因上游缺方法未移植）"];
    if (self) {
        [self declareField:[AFField boolField:@"autoPrizes"
                                        title:@"自动领取评级奖品"
                                       detail:@"本周未领过时领取营地评级奖品"
                                          def:YES]];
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

#pragma mark 评级奖品

- (void)stepPrizes {
    if (![self.config boolForKey:@"autoPrizes"]) return;

    AFDailyLedger *ledger = [AFDailyLedger sharedLedger];
    if (![ledger shouldRunTodayForKey:@"greenFinance.prizes"]) {
        [self addLog:@"今日评级奖品已处理"];
        return;
    }

    NSDictionary *list = [self callOperation:@"com.alipay.loanpromoweb.promo.camp.queryPrizes"
                                 jsonRequest:[AFGreenFinanceRpcCall queryPrizesWithCampId:kAFGreenCampId]];
    if (!list) return;

    // Any prize stamped in the current week means this week's rating was already
    // claimed; upstream returns early in that case.
    NSInteger currentWeek = GFWeekNumber([NSDate date]);
    for (id entry in GFArray(GFPath(list, @"result.prizes"))) {
        NSDictionary *prize = GFDict(entry);
        if (!prize) continue;
        NSDate *when = GFParseBizTime(GFString(prize[@"bizTime"]));
        if (when && GFWeekNumber(when) == currentWeek) {
            [self addLog:@"本周评级奖品已领取"];
            [ledger markDoneTodayForKey:@"greenFinance.prizes"];
            return;
        }
    }

    NSDictionary *triggered = [self callOperation:@"com.alipay.loanpromoweb.promo.camp.trigger"
                                      jsonRequest:[AFGreenFinanceRpcCall campTriggerWithCampId:kAFGreenCampId]];
    if (!triggered) return;

    NSArray *prizes = GFArray(GFPath(triggered, @"result.prizes"));
    NSDictionary *first = prizes.count ? GFDict(prizes.firstObject) : nil;
    if (!first) {
        [self addLog:@"评级奖品返回为空"];
        return;
    }

    NSString *name = GFString(first[@"prizeName"]) ?: @"奖品";
    NSString *price = GFString(first[@"price"]) ?: @"";
    [self addLog:@"绿色经营🍬评级奖品[%@]%@", name, price];
    [ledger markDoneTodayForKey:@"greenFinance.prizes"];
}

#pragma mark Entry point

- (void)performRunWithCompletion:(AFRunCompletion)completion {
    NSDictionary *index = [self callOperation:
                           @"com.alipay.mcaplatformunit.common.mobile.newservice.GreenFinancePageQueryService.indexV2"
                                       jsonRequest:[AFGreenFinanceRpcCall greenFinanceIndex]];
    if (!index) {
        completion(AFRunOutcomeFailed, @"绿色经营首页获取失败");
        return;
    }
    if (!GFBool(GFPath(index, @"result.greenFinanceSigned"))) {
        [self addLog:@"绿色经营📊未开通"];
        completion(AFRunOutcomeSkipped, @"绿色经营未开通");
        return;
    }

    [self stepPrizes];
    completion(AFRunOutcomeSuccess, @"绿色经营完成");
}

@end
