//
//  AFAntDodoTask.m
//  AntForestPort
//

#import "AFAntDodoTask.h"
#import "AFRpc.h"
#import "Rpc/AFAntDodoRpcCall.h"

// arc4random_uniform lives in stdlib.h; include it explicitly rather than
// relying on Foundation to pull it in.
#include <stdlib.h>

/// The daily free-draw quota is advertised under this action code.
static NSString *const kAFDodoDailyCollectAction = @"DAILY_COLLECT";

static NSInteger const kAFDodoMaxTasksPerRun = 20;

#pragma mark - Tolerant JSON accessors

static NSDictionary *DDDict(id value) {
    return [value isKindOfClass:[NSDictionary class]] ? (NSDictionary *)value : nil;
}

static NSArray *DDArray(id value) {
    return [value isKindOfClass:[NSArray class]] ? (NSArray *)value : nil;
}

static NSString *DDString(id value) {
    if ([value isKindOfClass:[NSString class]]) return (NSString *)value;
    if ([value isKindOfClass:[NSNumber class]]) return [(NSNumber *)value stringValue];
    return nil;
}

static NSInteger DDInteger(id value) {
    if ([value isKindOfClass:[NSNumber class]]) return [(NSNumber *)value integerValue];
    if ([value isKindOfClass:[NSString class]]) return [(NSString *)value integerValue];
    return 0;
}

static BOOL DDBool(id value) {
    if ([value isKindOfClass:[NSNumber class]]) return [(NSNumber *)value boolValue];
    if ([value isKindOfClass:[NSString class]]) {
        NSString *s = [(NSString *)value lowercaseString];
        return [s isEqualToString:@"true"] || [s isEqualToString:@"1"];
    }
    return NO;
}

static id DDPath(id root, NSString *path) {
    id node = root;
    for (NSString *component in [path componentsSeparatedByString:@"."]) {
        NSDictionary *dict = DDDict(node);
        if (!dict) return nil;
        node = dict[component];
        if (node == (id)[NSNull null]) return nil;
    }
    return node;
}

/// `bizInfo` arrives as a nested JSON *string*, not an object.
static NSDictionary *DDParseBizInfo(NSDictionary *taskBaseInfo) {
    id raw = taskBaseInfo[@"bizInfo"];
    if ([raw isKindOfClass:[NSDictionary class]]) return (NSDictionary *)raw;
    if (![raw isKindOfClass:[NSString class]]) return nil;
    NSData *data = [(NSString *)raw dataUsingEncoding:NSUTF8StringEncoding];
    if (!data) return nil;
    id parsed = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
    return DDDict(parsed);
}

/// `AntDodoRpcCall.getUniqueId()`: current time in milliseconds concatenated with
/// a random 64-bit value. Both halves are joined as text, exactly like Java's
/// `String.valueOf(millis) + randomLong`.
static NSString *DDUniqueId(void) {
    long long millis = (long long)([[NSDate date] timeIntervalSince1970] * 1000.0);
    long long random = (long long)arc4random() << 32 | (long long)arc4random();
    return [NSString stringWithFormat:@"%lld%lld", millis, random];
}

/// `AntDodoRpcCall.finishTask(sceneCode, taskType)`.
///
/// Hand-ported: the generator skips it because the body needs a fresh unique id.
/// Note the upstream body sends `requestType` in lower case and has no `version`
/// field -- that is not a typo, it is what the running client sends.
static NSString *DDFinishTaskBody(NSString *sceneCode, NSString *taskType) {
    NSString *uniqueId = DDUniqueId();
    return [NSString stringWithFormat:
            @"[{\"outBizNo\":\"%@\",\"requestType\":\"rpc\",\"sceneCode\":\"%@\","
             "\"source\":\"af-biodiversity\",\"taskType\":\"%@\",\"uniqueId\":\"%@\"}]",
            uniqueId, sceneCode ?: @"", taskType ?: @"", uniqueId];
}

@interface AFAntDodoTask ()
@end

@implementation AFAntDodoTask

+ (instancetype)task {
    static AFAntDodoTask *task = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        task = [[AFAntDodoTask alloc] init];
    });
    return task;
}

- (instancetype)init {
    self = [super initWithIdentifier:@"antDodo"
                               title:@"神奇物种"
                             summary:@"每日抽卡、任务申报与已完成任务领奖"];
    if (self) {
        [self declareField:[AFField boolField:@"autoCollect"
                                        title:@"每日抽卡"
                                       detail:@"用当日免费次数抽取物种卡"
                                          def:YES]];
        [self declareField:[AFField boolField:@"autoTasks"
                                        title:@"自动做任务"
                                       detail:@"已完成任务领奖、未完成任务申报"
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

#pragma mark 每日抽卡

/// Format one animal node. Mirrors `AntDodo.getAnimalInfo`, except that the
/// upstream code maps `fantasticLevel` through an enum nickname; the raw level
/// string is printed here instead so no enum needs porting.
- (NSString *)animalDescription:(NSDictionary *)animal {
    if (!animal) return @"";
    NSString *ecosystem = DDString(animal[@"ecosystem"]) ?: @"未知专辑";
    NSString *name = DDString(animal[@"name"]) ?: @"未知动物";
    NSString *level = DDString(animal[@"fantasticLevel"]) ?: @"Unknown";
    return [NSString stringWithFormat:@"#[%@]%@[%@]", ecosystem, name, level];
}

- (void)collectAnimalCards {
    NSDictionary *home = [self callOperation:@"alipay.antdodo.rpc.h5.homePage"
                                 jsonRequest:[AFAntDodoRpcCall homePage]];
    if (!home) return;

    NSArray *limits = DDArray(DDPath(home, @"data.limit"));
    NSInteger quota = 0;
    for (id entry in limits) {
        NSDictionary *item = DDDict(entry);
        if (!item) continue;
        if (![DDString(item[@"actionCode"]) isEqualToString:kAFDodoDailyCollectAction]) continue;
        quota = DDInteger(item[@"leftFreeQuota"]);
        break;
    }

    if (quota <= 0) {
        [self addLog:@"今日没有免费抽卡次数"];
        return;
    }

    NSInteger drawn = 0;
    for (NSInteger i = 0; i < quota; i++) {
        NSDictionary *reply = [self callOperation:@"alipay.antdodo.rpc.h5.collect"
                                      jsonRequest:[AFAntDodoRpcCall collect]];
        if (!reply) break;
        NSDictionary *animal = DDDict(DDPath(reply, @"data.animal"));
        [self addLog:@"神奇物种🦕每日抽卡%@", [self animalDescription:animal]];
        drawn += 1;
    }
    if (drawn > 0) {
        [self addLog:@"本轮抽卡完成：%ld 次", (long)drawn];
    }
}

- (void)stepCollect {
    if (![self.config boolForKey:@"autoCollect"]) return;

    AFDailyLedger *ledger = [AFDailyLedger sharedLedger];
    if (![ledger shouldRunTodayForKey:@"dodo.collect"]) {
        [self addLog:@"今日抽卡已处理"];
        return;
    }

    NSDictionary *status = [self callOperation:@"alipay.antdodo.rpc.h5.queryAnimalStatus"
                                   jsonRequest:[AFAntDodoRpcCall queryAnimalStatus]];
    if (!status) return;

    if (DDBool(DDPath(status, @"data.collect"))) {
        [self addLog:@"神奇物种卡片今日收集完成！"];
    } else {
        [self collectAnimalCards];
    }
    [ledger markDoneTodayForKey:@"dodo.collect"];
}

#pragma mark 任务

- (BOOL)claimAwardSceneCode:(NSString *)sceneCode
                   taskType:(NSString *)taskType
                      title:(NSString *)title {
    if (sceneCode.length == 0 || taskType.length == 0) return NO;
    NSDictionary *reply = [self callOperation:@"com.alipay.antiep.receiveTaskAward"
                                  jsonRequest:[AFAntDodoRpcCall receiveTaskAwardWithSceneCode:sceneCode
                                                                                     taskType:taskType]];
    if (!reply) return NO;
    [self addLog:@"神奇物种🦕领取[%@]奖励", title];
    return YES;
}

- (BOOL)finishTaskSceneCode:(NSString *)sceneCode
                   taskType:(NSString *)taskType
                      title:(NSString *)title {
    if (sceneCode.length == 0 || taskType.length == 0) return NO;
    NSDictionary *reply = [self callOperation:@"com.alipay.antiep.finishTask"
                                  jsonRequest:DDFinishTaskBody(sceneCode, taskType)];
    if (!reply) return NO;
    [self addLog:@"神奇物种🦕完成[%@]", title];
    return YES;
}

- (void)stepTasks {
    if (![self.config boolForKey:@"autoTasks"]) return;

    NSDictionary *root = [self callOperation:@"alipay.antdodo.rpc.h5.taskList"
                                 jsonRequest:[AFAntDodoRpcCall taskList]];
    if (!root) return;

    NSArray *groups = DDArray(DDPath(root, @"data.taskGroupInfoList"));
    if (groups.count == 0) {
        [self addLog:@"物种任务列表为空"];
        return;
    }

    NSInteger claimed = 0;
    NSInteger finished = 0;
    NSInteger handled = 0;

    for (id groupEntry in groups) {
        NSDictionary *group = DDDict(groupEntry);
        NSArray *tasks = DDArray(group[@"taskInfoList"]);

        for (id taskEntry in tasks) {
            if (handled >= kAFDodoMaxTasksPerRun) break;
            NSDictionary *task = DDDict(taskEntry);
            NSDictionary *base = DDDict(task[@"taskBaseInfo"]);
            if (!base) continue;

            NSString *status = DDString(base[@"taskStatus"]) ?: @"";
            if ([status isEqualToString:@"RECEIVED"]) continue;

            NSString *sceneCode = DDString(base[@"sceneCode"]) ?: @"";
            NSString *taskType = DDString(base[@"taskType"]) ?: @"";
            NSDictionary *bizInfo = DDParseBizInfo(base);
            NSString *title = DDString(bizInfo[@"taskTitle"]) ?: taskType;

            NSDictionary *rights = DDDict(task[@"taskRights"]);
            NSInteger times = rights ? DDInteger(rights[@"rightsTimes"]) : 0;
            NSInteger limit = rights ? DDInteger(rights[@"rightsTimesLimit"]) : 1;
            if (limit <= 0) limit = 1;

            handled += 1;

            if ([status isEqualToString:@"FINISHED"]) {
                if ([self claimAwardSceneCode:sceneCode taskType:taskType title:title]) claimed += 1;
                if (limit <= times) continue;
            } else if (![status isEqualToString:@"TODO"]) {
                continue;
            }

            // Declare, then claim, once per remaining quota slot.
            NSInteger remaining = MAX((NSInteger)0, limit - times);
            if (remaining <= 0) remaining = 1;
            for (NSInteger round = 0; round < remaining; round++) {
                if (![self finishTaskSceneCode:sceneCode taskType:taskType title:title]) break;
                finished += 1;
                [NSThread sleepForTimeInterval:0.8];
                if ([self claimAwardSceneCode:sceneCode taskType:taskType title:title]) claimed += 1;
            }
        }
    }

    if (claimed == 0 && finished == 0) {
        [self addLog:@"本轮没有可领奖或可申报的物种任务"];
    }
}

#pragma mark Entry point

- (void)performRunWithCompletion:(AFRunCompletion)completion {
    [self stepCollect];
    [self stepTasks];
    completion(AFRunOutcomeSuccess, @"神奇物种任务完成");
}

@end
