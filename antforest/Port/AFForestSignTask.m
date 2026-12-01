//
//  AFForestSignTask.m
//  AntForestPort
//

#import "AFForestSignTask.h"
#import "AFGenSupport.h"
#import "AFRpc.h"
#import "Rpc/AFAntForestRpcCall.h"

/// The seven-day sign campaign id, copied verbatim from AntForestV2.queryCommonSign.
static NSString *const kAFForestCommonSignScene = @"ANTFOREST_GIFT7TH_SIGN_202506";

#pragma mark - Tolerant JSON accessors

static NSDictionary *FSDict(id value) {
    return [value isKindOfClass:[NSDictionary class]] ? (NSDictionary *)value : nil;
}

static NSArray *FSArray(id value) {
    return [value isKindOfClass:[NSArray class]] ? (NSArray *)value : nil;
}

static NSString *FSString(id value) {
    if ([value isKindOfClass:[NSString class]]) return (NSString *)value;
    if ([value isKindOfClass:[NSNumber class]]) return [(NSNumber *)value stringValue];
    return nil;
}

static NSInteger FSInteger(id value) {
    if ([value isKindOfClass:[NSNumber class]]) return [(NSNumber *)value integerValue];
    if ([value isKindOfClass:[NSString class]]) return [(NSString *)value integerValue];
    return 0;
}

static BOOL FSBool(id value) {
    if ([value isKindOfClass:[NSNumber class]]) return [(NSNumber *)value boolValue];
    if ([value isKindOfClass:[NSString class]]) {
        NSString *s = [(NSString *)value lowercaseString];
        return [s isEqualToString:@"true"] || [s isEqualToString:@"1"];
    }
    return NO;
}

@interface AFForestSignTask ()
@end

@implementation AFForestSignTask

+ (instancetype)task {
    static AFForestSignTask *task = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        task = [[AFForestSignTask alloc] init];
    });
    return task;
}

- (instancetype)init {
    self = [super initWithIdentifier:@"forestSign"
                               title:@"森林签到"
                             summary:@"活力值签到与森林七日签到"];
    if (self) {
        [self declareField:[AFField boolField:@"autoVitalitySign"
                                        title:@"自动活力值签到"
                                       detail:@"每日活力值签到"
                                          def:YES]];
        [self declareField:[AFField boolField:@"autoCommonSign"
                                        title:@"自动七日签到"
                                       detail:@"森林七日签到（ANTFOREST_GIFT7TH_SIGN）"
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

#pragma mark 活力值签到

- (void)stepVitalitySign {
    if (![self.config boolForKey:@"autoVitalitySign"]) return;

    AFDailyLedger *ledger = [AFDailyLedger sharedLedger];
    if (![ledger shouldRunTodayForKey:@"forestSign.vitality"]) {
        [self addLog:@"森林任务今日已签到"];
        return;
    }

    NSDictionary *reply = [self callOperation:@"alipay.antforest.forest.h5.vitalitySign"
                                  jsonRequest:[AFAntForestRpcCall vitalitySign]];
    if (!reply) return;

    NSInteger continuous = FSInteger(reply[@"continuousCount"]);
    NSInteger award = FSInteger(reply[@"signAwardCount"]);
    [self addLog:@"森林任务📆签到[%ld天]奖励[%ld活力值]", (long)continuous, (long)award];
    [ledger markDoneTodayForKey:@"forestSign.vitality"];
}

#pragma mark 森林七日签到

- (void)stepCommonSign {
    if (![self.config boolForKey:@"autoCommonSign"]) return;

    AFDailyLedger *ledger = [AFDailyLedger sharedLedger];
    if (![ledger shouldRunTodayForKey:@"forestSign.common"]) {
        [self addLog:@"森林七日签到今日已处理"];
        return;
    }

    NSDictionary *root = [self callOperation:@"alipay.antforest.forest.h5.queryCommonSign"
                                 jsonRequest:[AFAntForestRpcCall queryCommonSignWithSceneCode:kAFForestCommonSignScene]];
    if (!root) return;

    NSDictionary *signVO = FSDict(root[@"forestSignVO"]);
    if (!signVO) {
        // Upstream keeps retrying on later runs by not flagging the day; doing the
        // same would re-query every hour for a campaign that is not running, so the
        // day is closed here as well as logged.
        [self addLog:@"森林签到📆尚未检测到[森林7日签到数据]若出现数据立马为大人领取"];
        [ledger markDoneTodayForKey:@"forestSign.common"];
        return;
    }

    NSString *currentSignKey = FSString(signVO[@"currentSignKey"]) ?: @"";
    NSString *signId = FSString(signVO[@"signId"]) ?: @"";
    NSString *sceneCode = FSString(signVO[@"sceneCode"]) ?: @"";
    NSArray *records = FSArray(signVO[@"signRecords"]);

    for (id entry in records) {
        NSDictionary *record = FSDict(entry);
        if (!record) continue;

        NSString *signKey = FSString(record[@"signKey"]) ?: @"";
        if (![signKey isEqualToString:currentSignKey]) continue;
        if (FSBool(record[@"signed"])) continue;

        NSInteger awardCount = FSInteger(record[@"awardCount"]);
        NSDictionary *extInfo = FSDict(record[@"extInfo"]);
        NSString *awardName = FSString(extInfo[@"awardName"]) ?: @"";

        if (signId.length == 0) {
            [self addLog:@"森林七日签到缺少 signId，跳过"];
            return;
        }

        NSDictionary *reply = [self callOperation:@"com.alipay.antiep.sign"
                                      jsonRequest:[AFAntForestRpcCall antiepSignWithEntityId:signId
                                                                                       userId:AFGenCurrentUserId()
                                                                                    sceneCode:sceneCode]];
        if (!reply) return;

        NSInteger continuous = FSInteger(reply[@"continuousCount"]);
        [self addLog:@"森林签到📆第%ld天#7日签到[%@*%ld]#[%@]", (long)continuous, awardName,
               (long)awardCount, AFGenCurrentUserId()];
        [ledger markDoneTodayForKey:@"forestSign.common"];
        return;   // upstream breaks after the first matching record
    }

    [self addLog:@"森林七日签到今日无可签记录"];
    [ledger markDoneTodayForKey:@"forestSign.common"];
}

#pragma mark Entry point

- (void)performRunWithCompletion:(AFRunCompletion)completion {
    [self stepVitalitySign];
    [self stepCommonSign];
    completion(AFRunOutcomeSuccess, @"森林签到完成");
}

@end
