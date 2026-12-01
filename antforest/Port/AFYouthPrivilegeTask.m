//
//  AFYouthPrivilegeTask.m
//  AntForestPort
//

#import "AFYouthPrivilegeTask.h"
#import "AFGenSupport.h"
#import "AFRpc.h"
#import "Rpc/AFAntForestRpcCall.h"

/// The three youth-privilege items, copied verbatim from Privilege.YOUTH_TASKS:
/// queryParam / receiveParam / displayName, positionally matched.
static NSArray<NSString *> *AFYouthQueryParams(void) {
    static NSArray<NSString *> *values = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        values = @[@"DNHZ_SL_college", @"DXS_BHZ", @"DXS_JSQ"];
    });
    return values;
}

static NSArray<NSString *> *AFYouthReceiveParams(void) {
    static NSArray<NSString *> *values = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        values = @[@"DAXUESHENG_SJK", @"NENGLIANGZHAO_20230807", @"JIASUQI_20230808"];
    });
    return values;
}

static NSArray<NSString *> *AFYouthTaskNames(void) {
    static NSArray<NSString *> *values = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        values = @[@"双击卡", @"保护罩", @"加速器"];
    });
    return values;
}

/// Upstream only attempts the student check-in from 05:00 onwards, and labels the
/// result "double" before 10:00 and "single" after.
static NSInteger const kAFYouthSignStartHour = 5;
static NSInteger const kAFYouthSignEndHour = 10;

static NSString *const kAFYouthPrefixTask = @"青春特权🌸";
static NSString *const kAFYouthTaskReceived = @"RECEIVED";
static NSString *const kAFYouthTaskFinished = @"FINISHED";
static NSString *const kAFYouthRpcSuccess = @"SUCCESS";
static NSString *const kAFYouthResultOK = @"处理成功";

#pragma mark - Tolerant JSON accessors

static NSDictionary *YPDict(id value) {
    return [value isKindOfClass:[NSDictionary class]] ? (NSDictionary *)value : nil;
}

static NSArray *YPArray(id value) {
    return [value isKindOfClass:[NSArray class]] ? (NSArray *)value : nil;
}

static NSString *YPString(id value) {
    if ([value isKindOfClass:[NSString class]]) return (NSString *)value;
    if ([value isKindOfClass:[NSNumber class]]) return [(NSNumber *)value stringValue];
    return nil;
}

/// `taskBaseInfo.bizInfo` is a nested JSON *string*.
static NSDictionary *YPParseBizInfo(NSDictionary *baseInfo) {
    id raw = baseInfo[@"bizInfo"];
    if ([raw isKindOfClass:[NSDictionary class]]) return (NSDictionary *)raw;
    if (![raw isKindOfClass:[NSString class]]) return nil;
    NSData *data = [(NSString *)raw dataUsingEncoding:NSUTF8StringEncoding];
    if (!data) return nil;
    return YPDict([NSJSONSerialization JSONObjectWithData:data options:0 error:nil]);
}

static NSInteger YPCurrentHour(void) {
    NSCalendar *calendar = [NSCalendar currentCalendar];
    return [calendar component:NSCalendarUnitHour fromDate:[NSDate date]];
}

@interface AFYouthPrivilegeTask ()
@end

@implementation AFYouthPrivilegeTask

+ (instancetype)task {
    static AFYouthPrivilegeTask *task = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        task = [[AFYouthPrivilegeTask alloc] init];
    });
    return task;
}

- (instancetype)init {
    self = [super initWithIdentifier:@"youthPrivilege"
                               title:@"青春特权"
                             summary:@"青春特权道具任务领奖与学生认证签到红包"];
    if (self) {
        [self declareField:[AFField boolField:@"autoTasks"
                                        title:@"自动领青春特权"
                                       detail:@"双击卡 / 保护罩 / 加速器 三档任务领奖"
                                          def:YES]];
        [self declareField:[AFField boolField:@"autoStudentSignIn"
                                        title:@"自动学生签到"
                                       detail:@"5 点后按服务端 action 判断是否签到"
                                          def:YES]];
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

#pragma mark 青春特权任务

/// Returns YES when the award call reported 处理成功, NO otherwise (including
/// "nothing to do"), matching upstream's notion of success.
- (BOOL)claimAwardForTaskType:(NSString *)taskType taskName:(NSString *)taskName {
    NSDictionary *reply = [self callOperation:@"com.alipay.antiep.receiveTaskAward"
                                  jsonRequest:[AFAntForestRpcCall receiveTaskAwardV2WithTaskType:taskType]];
    if (!reply) return NO;

    NSString *desc = YPString(reply[@"desc"]) ?: @"";
    NSString *message = [desc isEqualToString:kAFYouthResultOK]
        ? @"领取成功"
        : [NSString stringWithFormat:@"领取结果：%@", desc];
    [self addLog:@"%@[%@]%@[%@]", kAFYouthPrefixTask, taskName, message, AFGenCurrentUserId()];
    return [desc isEqualToString:kAFYouthResultOK];
}

- (BOOL)processYouthTaskAtIndex:(NSUInteger)index {
    NSString *queryParam = AFYouthQueryParams()[index];
    NSString *receiveParam = AFYouthReceiveParams()[index];
    NSString *taskName = AFYouthTaskNames()[index];

    NSDictionary *root = [self callOperation:@"com.alipay.antieptask.listTaskopengreen"
                                 jsonRequest:[AFAntForestRpcCall queryTaskListV2WithFirstTaskType:queryParam]];
    if (!root) return NO;

    NSArray *tasks = YPArray(root[@"taskInfoList"]);
    if (tasks.count == 0) return NO;

    BOOL allSucceeded = YES;
    BOOL sawAnything = NO;

    for (id entry in tasks) {
        NSDictionary *task = YPDict(entry);
        if (!task) continue;
        NSDictionary *baseInfo = YPDict(task[@"taskBaseInfo"]);
        if (!baseInfo) continue;
        if (![YPString(baseInfo[@"taskType"]) isEqualToString:receiveParam]) continue;

        sawAnything = YES;
        NSDictionary *bizInfo = YPParseBizInfo(baseInfo);
        NSString *title = YPString(bizInfo[@"taskTitle"]) ?: taskName;
        NSString *status = YPString(baseInfo[@"taskStatus"]) ?: @"";

        if ([status isEqualToString:kAFYouthTaskReceived]) {
            [self addLog:@"%@[%@]已领取[%@]", kAFYouthPrefixTask, title, AFGenCurrentUserId()];
        } else if ([status isEqualToString:kAFYouthTaskFinished]) {
            if (![self claimAwardForTaskType:receiveParam taskName:title]) {
                allSucceeded = NO;
            }
        }
    }

    return sawAnything && allSucceeded;
}

- (void)stepYouthTasks {
    if (![self.config boolForKey:@"autoTasks"]) return;

    AFDailyLedger *ledger = [AFDailyLedger sharedLedger];
    if (![ledger shouldRunTodayForKey:@"youthPrivilege.tasks"]) {
        [self addLog:@"青春特权今日已处理"];
        return;
    }

    // Upstream only sets the daily flag when every task reported 处理成功.
    BOOL allSucceeded = YES;
    NSInteger handled = 0;
    for (NSUInteger index = 0; index < 3; index++) {
        if ([self processYouthTaskAtIndex:index]) {
            handled += 1;
        } else {
            allSucceeded = NO;
        }
    }

    if (handled == 0 && allSucceeded == NO) {
        [self addLog:@"青春特权本轮没有可领取的任务"];
    }
    if (allSucceeded) {
        [ledger markDoneTodayForKey:@"youthPrivilege.tasks"];
    }
}

#pragma mark 学生签到

- (void)stepStudentSignIn {
    if (![self.config boolForKey:@"autoStudentSignIn"]) return;

    if (YPCurrentHour() < kAFYouthSignStartHour) {
        [self addLog:@"青春特权🧧5点前不执行签到"];
        return;
    }

    AFDailyLedger *ledger = [AFDailyLedger sharedLedger];
    if (![ledger shouldRunTodayForKey:@"youthPrivilege.studentSignIn"]) {
        [self addLog:@"青春特权🧧今日已完成签到"];
        return;
    }

    NSDictionary *model = [self callOperation:@"alipay.membertangram.biz.rpc.student.queryCheckInModel"
                                  jsonRequest:[AFAntForestRpcCall studentQqueryCheckInModel]];
    if (!model) return;

    if (![YPString(model[@"resultCode"]) isEqualToString:kAFYouthRpcSuccess]) {
        [self addLog:@"青春特权🧧 查询失败：%@", YPString(model[@"resultDesc"]) ?: @""];
        return;
    }

    NSDictionary *checkInInfo = YPDict(model[@"studentCheckInInfo"]);
    if (!checkInInfo || [YPString(checkInInfo[@"action"]) isEqualToString:@"DO_TASK"]) {
        [self addLog:@"青春特权🧧需要先完成任务才能签到，跳过"];
        [ledger markDoneTodayForKey:@"youthPrivilege.studentSignIn"];
        return;
    }

    // "double" before 10:00, "single" after -- only affects the log label.
    NSString *tag = YPCurrentHour() < kAFYouthSignEndHour ? @"double" : @"single";

    NSDictionary *result = [self callOperation:@"alipay.membertangram.biz.rpc.student.checkIn"
                                   jsonRequest:[AFAntForestRpcCall studentCheckin]];
    if (!result) return;

    NSString *code = YPString(result[@"resultCode"]) ?: @"";
    NSString *desc = YPString(result[@"resultDesc"]) ?: @"";
    if ([code isEqualToString:kAFYouthRpcSuccess]) {
        [self addLog:@"青春特权🧧%@%@", tag, desc];
        [ledger markDoneTodayForKey:@"youthPrivilege.studentSignIn"];
        return;
    }

    // Upstream appends this hint when the message says 不匹配, which usually means
    // the account is not an eligible student.
    NSString *errorMessage = desc;
    if ([desc containsString:@"不匹配"]) {
        errorMessage = [desc stringByAppendingString:@"可能账户不符合条件"];
    }
    [self addLog:@"青春特权🧧%@ 失败：%@", tag, errorMessage];
}

#pragma mark Entry point

- (void)performRunWithCompletion:(AFRunCompletion)completion {
    [self stepYouthTasks];
    [self stepStudentSignIn];
    completion(AFRunOutcomeSuccess, @"青春特权完成");
}

@end
