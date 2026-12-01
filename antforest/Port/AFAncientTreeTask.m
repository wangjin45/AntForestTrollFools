//
//  AFAncientTreeTask.m
//  AntForestPort
//

#import "AFAncientTreeTask.h"
#import "AFRpc.h"
#import "Rpc/AFAncientTreeRpcCall.h"

/// Pause between per-tree operations, mirroring the Android module's pacing.
/// Keep these: the backend throttles aggressive protect calls.
static NSTimeInterval const kAFAncientTreeDistrictPause = 1.0;
static NSTimeInterval const kAFAncientTreeDetailPause = 0.5;
static NSTimeInterval const kAFAncientTreeProtectPause = 0.2;

#pragma mark - Tolerant JSON accessors

static NSDictionary *ATDict(id value) {
    return [value isKindOfClass:[NSDictionary class]] ? (NSDictionary *)value : nil;
}

static NSArray *ATArray(id value) {
    return [value isKindOfClass:[NSArray class]] ? (NSArray *)value : nil;
}

static NSString *ATString(id value) {
    if ([value isKindOfClass:[NSString class]]) return (NSString *)value;
    if ([value isKindOfClass:[NSNumber class]]) return [(NSNumber *)value stringValue];
    return nil;
}

static NSInteger ATInteger(id value) {
    if ([value isKindOfClass:[NSNumber class]]) return [(NSNumber *)value integerValue];
    if ([value isKindOfClass:[NSString class]]) return [(NSString *)value integerValue];
    return 0;
}

static BOOL ATBool(id value) {
    if ([value isKindOfClass:[NSNumber class]]) return [(NSNumber *)value boolValue];
    if ([value isKindOfClass:[NSString class]]) {
        NSString *s = [(NSString *)value lowercaseString];
        return [s isEqualToString:@"true"] || [s isEqualToString:@"1"];
    }
    return NO;
}

@interface AFAncientTreeTask ()
@property (nonatomic, assign) NSInteger startHour;
@end

@implementation AFAncientTreeTask

+ (instancetype)task {
    static AFAncientTreeTask *task = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        task = [[AFAncientTreeTask alloc] init];
    });
    return task;
}

- (instancetype)init {
    self = [super initWithIdentifier:@"ancientTree"
                               title:@"古树保护"
                             summary:@"按区划代码巡检古树并消耗能量保护（对应芝麻粒「古树」模块）"];
    if (self) {
        [self declareField:[AFField boolField:@"onlyWeek"
                                        title:@"仅星期一、三、五运行"
                                       detail:@"对应芝麻粒的 ancientTreeOnlyWeek"
                                          def:NO]];
        [self declareField:[AFField stringField:@"cityCodes"
                                          title:@"古树区划代码列表"
                                         detail:@"英文逗号分隔，例如 330100,110100；留空则不执行"
                                            def:@""]];
        [self declareField:[AFField integerField:@"startHour"
                                           title:@"每日开始时刻（小时）"
                                          detail:@"芝麻粒在 8 点后才执行"
                                             def:8 min:0 max:23]];
        self.runInterval = 3600.0;   // hourly; the daily ledger gates repeats
        _startHour = 8;
    }
    return self;
}

#pragma mark Gating

- (BOOL)isWeekdayAllowed {
    if (![self.config boolForKey:@"onlyWeek"]) return YES;
    NSCalendar *calendar = [NSCalendar currentCalendar];
    NSInteger weekday = [calendar component:NSCalendarUnitWeekday fromDate:[NSDate date]];
    // 1 = Sunday. Monday(2), Wednesday(4), Friday(6).
    return weekday == 2 || weekday == 4 || weekday == 6;
}

- (BOOL)isPastStartHour {
    NSInteger hour = [[NSCalendar currentCalendar] component:NSCalendarUnitHour
                                                    fromDate:[NSDate date]];
    return hour >= [self.config integerForKey:@"startHour"];
}

- (NSArray<NSString *> *)cityCodes {
    NSString *raw = [self.config stringForKey:@"cityCodes"];
    if (raw.length == 0) return @[];
    NSArray<NSString *> *parts = [raw componentsSeparatedByString:@","];
    NSMutableArray<NSString *> *codes = [NSMutableArray array];
    for (NSString *part in parts) {
        NSString *trimmed = [part stringByTrimmingCharactersInSet:
                                [NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if (trimmed.length) [codes addObject:trimmed];
    }
    return codes;
}

#pragma mark RPC helpers

- (nullable NSDictionary *)callOperation:(NSString *)operationType
                             jsonRequest:(NSString *)jsonRequest {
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
    return [response dataDictionary];
}

#pragma mark Steps

- (void)protectDistrict:(NSString *)districtCode cityName:(NSString *)cityName {
    NSString *json = [AFAncientTreeRpcCall districtDetailWithDistrictCode:districtCode];
    NSDictionary *data = [self callOperation:@"alipay.greenmatrix.rpc.h5.ancienttree.districtDetail"
                                 jsonRequest:json];
    if (!data) return;

    NSArray *trees = ATArray(data[@"ancientTreeList"]);
    if (!trees) return;

    NSDictionary *districtInfo = ATDict(data[@"districtInfo"]);
    NSString *cityCode = ATString(districtInfo[@"cityCode"]) ?: @"";
    NSString *districtName = ATString(districtInfo[@"districtName"]) ?: districtCode;

    for (id entry in trees) {
        NSDictionary *tree = ATDict(entry);
        if (!tree) continue;
        if (ATBool(tree[@"hasProtected"])) continue;

        NSDictionary *control = ATDict(tree[@"ancientTreeControlInfo"]);
        NSInteger quota = ATInteger(control[@"quota"]);
        NSInteger used = ATInteger(control[@"useQuota"]);
        if (quota <= used) continue;

        NSString *projectId = ATString(tree[@"projectId"]);
        if (projectId.length == 0) continue;

        NSString *detailJson = [AFAncientTreeRpcCall projectDetailWithAncientTreeProjectId:projectId
                                                                                  cityCode:cityCode];
        NSDictionary *detail = [self callOperation:@"alipay.greenmatrix.rpc.h5.ancienttree.projectDetail"
                                       jsonRequest:detailJson];
        if (detail) {
            if (ATBool(detail[@"canProtect"])) {
                NSInteger currentEnergy = ATInteger(detail[@"currentEnergy"]);
                NSDictionary *ancientTree = ATDict(detail[@"ancientTree"]);
                NSDictionary *info = ATDict(ancientTree[@"ancientTreeInfo"]);

                NSString *activityId = ATString(ancientTree[@"activityId"]);
                NSString *realProjectId = ATString(ancientTree[@"projectId"]) ?: projectId;
                NSString *treeCityCode = ATString(info[@"cityCode"]) ?: cityCode;
                NSString *name = ATString(info[@"name"]) ?: @"";
                NSInteger age = ATInteger(info[@"age"]);
                NSInteger expense = ATInteger(info[@"protectExpense"]);

                if (expense > 0 && currentEnergy < expense) {
                    [self addLog:@"能量不足（%ld < %ldg），停止本区继续保护",
                           (long)currentEnergy, (long)expense];
                    break;
                }
                if (activityId.length == 0) continue;

                [NSThread sleepForTimeInterval:kAFAncientTreeProtectPause];

                NSString *protectJson = [AFAncientTreeRpcCall protectWithActivityId:activityId
                                                              ancientTreeProjectId:realProjectId
                                                                         cityCode:treeCityCode];
                if ([self callOperation:@"alipay.greenmatrix.rpc.h5.ancienttree.protect"
                            jsonRequest:protectJson]) {
                    [self addLog:@"保护古树🎐[%@-%@]#%ld年%@，消耗能量%ldg",
                           cityName.length ? cityName : treeCityCode,
                           districtName, (long)age, name, (long)expense];
                }
            }
        }
        [NSThread sleepForTimeInterval:kAFAncientTreeDetailPause];
    }
}

- (void)protectCity:(NSString *)cityCode {
    NSString *json = [AFAncientTreeRpcCall homePageWithSelectCityCode:cityCode];
    NSDictionary *data = [self callOperation:@"alipay.greenmatrix.rpc.h5.ancienttree.homePage"
                                 jsonRequest:json];
    if (!data) return;

    NSArray *districts = ATArray(data[@"districtBriefInfoList"]);
    if (!districts) return;

    for (id entry in districts) {
        NSDictionary *district = ATDict(entry);
        if (!district) continue;
        if (ATInteger(district[@"userCanProtectTreeNum"]) < 1) continue;

        NSDictionary *districtInfo = ATDict(district[@"districtInfo"]);
        NSString *districtCode = ATString(districtInfo[@"districtCode"]);
        if (districtCode.length == 0) continue;

        [self protectDistrict:districtCode cityName:ATString(districtInfo[@"cityName"]) ?: @""];
        [NSThread sleepForTimeInterval:kAFAncientTreeDistrictPause];
    }

    [[AFDailyLedger sharedLedger] markDoneTodayForKey:
        [NSString stringWithFormat:@"ancientTree.%@", cityCode]];
}

#pragma mark Entry point

- (void)performRunWithCompletion:(AFRunCompletion)completion {
    if (![self isWeekdayAllowed]) {
        completion(AFRunOutcomeSkipped, @"今天不是允许保护古树的星期");
        return;
    }
    if (![self isPastStartHour]) {
        completion(AFRunOutcomeSkipped, @"未到每日开始时刻");
        return;
    }

    NSArray<NSString *> *codes = [self cityCodes];
    if (codes.count == 0) {
        completion(AFRunOutcomeSkipped, @"未配置古树区划代码（设置 → 古树保护）");
        return;
    }

    AFDailyLedger *ledger = [AFDailyLedger sharedLedger];
    NSInteger handled = 0;
    for (NSString *cityCode in codes) {
        NSString *ledgerKey = [NSString stringWithFormat:@"ancientTree.%@", cityCode];
        if (![ledger shouldRunTodayForKey:ledgerKey]) {
            [self addLog:@"区划 %@ 今日已处理，跳过", cityCode];
            continue;
        }
        [self protectCity:cityCode];
        handled += 1;
        [NSThread sleepForTimeInterval:kAFAncientTreeDistrictPause];
    }

    if (handled == 0) {
        completion(AFRunOutcomeSkipped, @"本次没有需要处理的区划");
        return;
    }
    completion(AFRunOutcomeSuccess, [NSString stringWithFormat:@"古树巡检完成，处理 %ld 个区划", (long)handled]);
}

@end
