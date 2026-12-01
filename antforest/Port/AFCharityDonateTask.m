//
//  AFCharityDonateTask.m
//  AntForestPort
//

#import "AFCharityDonateTask.h"
#import "AFRpc.h"
#import "Rpc/AFAntSportsRpcCall.h"

/// A project in this state cannot accept donations yet.
static NSInteger const kAFCharityStatusUnavailable = 0;

/// A project in this state is finished; upstream stops scanning at this point.
static NSString *const kAFCharityStatusCompleted = @"DONATE_COMPLETED";

#pragma mark - Tolerant JSON accessors

static NSDictionary *CDDict(id value) {
    return [value isKindOfClass:[NSDictionary class]] ? (NSDictionary *)value : nil;
}

static NSArray *CDArray(id value) {
    return [value isKindOfClass:[NSArray class]] ? (NSArray *)value : nil;
}

static NSString *CDString(id value) {
    if ([value isKindOfClass:[NSString class]]) return (NSString *)value;
    if ([value isKindOfClass:[NSNumber class]]) return [(NSNumber *)value stringValue];
    return nil;
}

static NSInteger CDInteger(id value) {
    if ([value isKindOfClass:[NSNumber class]]) return [(NSNumber *)value integerValue];
    if ([value isKindOfClass:[NSString class]]) return [(NSString *)value integerValue];
    return 0;
}

static long long CDLongLong(id value) {
    if ([value isKindOfClass:[NSNumber class]]) return [(NSNumber *)value longLongValue];
    if ([value isKindOfClass:[NSString class]]) return [(NSString *)value longLongValue];
    return 0;
}

/// Start of today in the local time zone, in milliseconds since the epoch.
static long long CDStartOfTodayMillis(void) {
    NSCalendar *calendar = [NSCalendar currentCalendar];
    NSDate *start = [calendar startOfDayForDate:[NSDate date]];
    return (long long)([start timeIntervalSince1970] * 1000.0);
}

@interface AFCharityDonateTask ()
@end

@implementation AFCharityDonateTask

+ (instancetype)task {
    static AFCharityDonateTask *task = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        task = [[AFCharityDonateTask alloc] init];
    });
    return task;
}

- (instancetype)init {
    self = [super initWithIdentifier:@"charityDonate"
                               title:@"公益捐赠"
                             summary:@"用运动币向公益项目捐赠（不含捐步）"];
    if (self) {
        [self declareField:[AFField boolField:@"autoDonate"
                                        title:@"自动捐赠运动币"
                                       detail:@"每日向可捐赠的公益项目捐一笔运动币"
                                          def:NO]];
        [self declareField:[AFField integerField:@"coinAmount"
                                           title:@"每次捐赠运动币数"
                                          detail:@"少于这个余额时不捐"
                                             def:100
                                             min:1
                                             max:100000]];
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

#pragma mark 今日是否可以捐

- (BOOL)canDonateToday {
    NSDictionary *record = [self callOperation:@"alipay.antsports.walk.charity.queryDonateRecord"
                                   jsonRequest:[AFAntSportsRpcCall queryDonateRecord]];
    if (!record) return NO;

    NSArray *fields = CDArray(record[@"footballFieldLongModel"]);
    if (fields.count == 0) return YES;

    NSDictionary *stats = CDDict(CDDict(fields.firstObject)[@"personStatModel"]);
    if (!stats) return YES;

    // Donated before today's midnight means today is still available.
    long long last = CDLongLong(stats[@"lastDonationTime"]);
    return last < CDStartOfTodayMillis();
}

#pragma mark Entry point

- (void)performRunWithCompletion:(AFRunCompletion)completion {
    if (![self.config boolForKey:@"autoDonate"]) {
        completion(AFRunOutcomeSkipped, @"公益捐赠未启用");
        return;
    }

    AFDailyLedger *ledger = [AFDailyLedger sharedLedger];
    if (![ledger shouldRunTodayForKey:@"charityDonate.done"]) {
        [self addLog:@"公益捐赠今日已完成"];
        completion(AFRunOutcomeSkipped, @"今日已捐");
        return;
    }

    if (![self canDonateToday]) {
        [self addLog:@"公益捐赠今日已捐过"];
        [ledger markDoneTodayForKey:@"charityDonate.done"];
        completion(AFRunOutcomeSkipped, @"今日已捐");
        return;
    }

    NSInteger amount = [self.config integerForKey:@"coinAmount"];
    if (amount <= 0) amount = 100;

    NSDictionary *list = [self callOperation:@"alipay.antsports.walk.charity.queryProjectList"
                                 jsonRequest:[AFAntSportsRpcCall queryProjectListWithIndex:0]];
    if (!list) {
        completion(AFRunOutcomeFailed, @"公益项目列表获取失败");
        return;
    }

    NSInteger balance = CDInteger(list[@"charityCoinCount"]);
    if (balance < amount) {
        [self addLog:@"运动币不足（%ld < %ld），今日不捐", (long)balance, (long)amount];
        completion(AFRunOutcomeSkipped, @"运动币不足");
        return;
    }

    for (id entry in CDArray(CDDict(list[@"projectPage"])[@"data"])) {
        NSDictionary *basic = CDDict(CDDict(entry)[@"basicModel"]);
        if (!basic) continue;

        if (CDInteger(basic[@"acwProjectStatus"]) == kAFCharityStatusUnavailable) continue;
        if ([CDString(basic[@"footballFieldStatus"]) isEqualToString:kAFCharityStatusCompleted]) break;

        NSString *projectId = CDString(basic[@"projectId"]) ?: @"";
        NSString *title = CDString(basic[@"title"]) ?: projectId;
        if (projectId.length == 0) continue;

        NSDictionary *reply = [self callOperation:@"alipay.antsports.walk.charity.donate"
                                      jsonRequest:[AFAntSportsRpcCall donateWithDonateCharityCoin:amount
                                                                                        projectId:projectId]];
        if (!reply) continue;

        [self addLog:@"公益捐赠❤️[捐赠运动币:%@]捐赠%ld运动币", title, (long)amount];
        [ledger markDoneTodayForKey:@"charityDonate.done"];
        // Upstream only continues to the next project in the "donate all" mode,
        // which this port does not expose: one project per run.
        completion(AFRunOutcomeSuccess, @"公益捐赠完成");
        return;
    }

    [self addLog:@"公益捐赠没有可捐的项目"];
    completion(AFRunOutcomeSkipped, @"没有可捐项目");
}

@end
