//
//  AFAntOceanTask.m
//  AntForestPort
//

#import "AFAntOceanTask.h"
#import "AFRpc.h"
#import "Rpc/AFAntOceanRpcCall.h"

/// Quiz task title that needs the getQuestion/submitAnswer flow instead of a
/// plain finishTask. Copied verbatim from AntOcean.java.
static NSString *const kAFOceanQuizTitle = @"每日任务：答题学海洋知识";

/// Task titles the upstream module completes with a direct finishTask call.
static NSArray<NSString *> *kAFOceanFinishPrefixes(void) {
    static NSArray<NSString *> *prefixes = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        prefixes = @[@"随机任务：", @"绿色任务："];
    });
    return prefixes;
}

static NSInteger const kAFOceanMaxTasksPerRun = 20;

#pragma mark - Tolerant JSON accessors

static NSDictionary *OCDict(id value) {
    return [value isKindOfClass:[NSDictionary class]] ? (NSDictionary *)value : nil;
}

static NSArray *OCArray(id value) {
    return [value isKindOfClass:[NSArray class]] ? (NSArray *)value : nil;
}

static NSString *OCString(id value) {
    if ([value isKindOfClass:[NSString class]]) return (NSString *)value;
    if ([value isKindOfClass:[NSNumber class]]) return [(NSNumber *)value stringValue];
    return nil;
}

static NSInteger OCInteger(id value) {
    if ([value isKindOfClass:[NSNumber class]]) return [(NSNumber *)value integerValue];
    if ([value isKindOfClass:[NSString class]]) return [(NSString *)value integerValue];
    return 0;
}

static BOOL OCBool(id value) {
    if ([value isKindOfClass:[NSNumber class]]) return [(NSNumber *)value boolValue];
    if ([value isKindOfClass:[NSString class]]) {
        NSString *s = [(NSString *)value lowercaseString];
        return [s isEqualToString:@"true"] || [s isEqualToString:@"1"];
    }
    return NO;
}

static id OCPath(id root, NSString *path) {
    id node = root;
    for (NSString *component in [path componentsSeparatedByString:@"."]) {
        NSDictionary *dict = OCDict(node);
        if (!dict) return nil;
        node = dict[component];
        if (node == (id)[NSNull null]) return nil;
    }
    return node;
}

/// `bizInfo` arrives as a nested JSON *string*, not an object.
static NSDictionary *OCParseBizInfo(NSDictionary *task) {
    id raw = task[@"bizInfo"];
    if ([raw isKindOfClass:[NSDictionary class]]) return (NSDictionary *)raw;
    if (![raw isKindOfClass:[NSString class]]) return nil;
    NSData *data = [(NSString *)raw dataUsingEncoding:NSUTF8StringEncoding];
    if (!data) return nil;
    id parsed = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
    return OCDict(parsed);
}

@interface AFAntOceanTask ()
@end

@implementation AFAntOceanTask

+ (instancetype)task {
    static AFAntOceanTask *task = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        task = [[AFAntOceanTask alloc] init];
    });
    return task;
}

- (instancetype)init {
    self = [super initWithIdentifier:@"antOcean.tasks"
                               title:@"神奇海洋·任务"
                             summary:@"海洋任务申报与已完成任务领奖，含海洋知识答题"];
    if (self) {
        [self declareField:[AFField boolField:@"autoTasks"
                                        title:@"自动做海洋任务"
                                       detail:@"已完成任务领奖、随机/绿色任务申报"
                                          def:YES]];
        [self declareField:[AFField boolField:@"autoQuiz"
                                        title:@"自动海洋答题"
                                       detail:@"每日答题任务自动选第一个选项"
                                          def:YES]];
        [self declareField:[AFField boolField:@"autoTouchfish"
                                        title:@"自动摸鱼"
                                       detail:@"神秘海洋摸鱼领能量，未开鱼时先随机画一条"
                                          def:NO]];
        [self declareField:[AFField boolField:@"autoExchangeCertificate"
                                        title:@"自动兑换证书"
                                       detail:@"摸鱼进度达标的证书自动兑换"
                                          def:YES]];
        [self declareField:[AFField boolField:@"autoReplica"
                                        title:@"复刻海域"
                                       detail:@"收潘多拉能量、解锁已完成阶段、领取复刻任务奖励"
                                          def:NO]];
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

#pragma mark 答题

/// Returns `YES` when the quiz was answered this round.
- (BOOL)answerOceanQuestion {
    if (![self.config boolForKey:@"autoQuiz"]) return NO;

    NSDictionary *question = [self callOperation:@"com.alipay.reading.game.dada.openDailyAnswer.getQuestion"
                                     jsonRequest:[AFAntOceanRpcCall getQuestion]];
    if (!question) return NO;

    if (OCBool(question[@"answered"])) {
        [self addLog:@"海洋答题今日已回答，跳过"];
        return NO;
    }

    NSString *questionId = OCString(question[@"questionId"]) ?: @"";
    NSArray *options = OCArray(question[@"options"]);
    NSString *answer = options.count ? OCString(options.firstObject) : nil;
    if (questionId.length == 0 || answer.length == 0) {
        [self addLog:@"答题数据缺少 questionId 或选项"];
        return NO;
    }

    [NSThread sleepForTimeInterval:0.5];
    NSDictionary *reply = [self callOperation:@"com.alipay.reading.game.dada.openDailyAnswer.submitAnswer"
                                  jsonRequest:[AFAntOceanRpcCall submitAnswerWithAnswer:answer
                                                                             questionId:questionId]];
    return reply != nil;
}

#pragma mark 领奖

- (BOOL)claimAwardSceneCode:(NSString *)sceneCode
                   taskType:(NSString *)taskType
                      title:(NSString *)title {
    if (sceneCode.length == 0 || taskType.length == 0) return NO;
    NSDictionary *reply = [self callOperation:@"com.alipay.antiep.receiveTaskAward"
                                  jsonRequest:[AFAntOceanRpcCall receiveTaskAwardWithSceneCode:sceneCode
                                                                                     taskType:taskType]];
    if (!reply) return NO;
    NSString *awardCount = OCString(reply[@"incAwardCount"]) ?: @"0";
    [self addLog:@"海洋任务🎖️领取[%@]奖励#获得[%@块拼图]", title, awardCount];
    return YES;
}

#pragma mark 申报

/// Returns `YES` when the task was declared successfully.
- (BOOL)finishTask:(NSDictionary *)task title:(NSString *)title {
    // Upstream refuses any task that already carries progress; the server treats
    // those as in-flight.
    if (task[@"taskProgress"] != nil) return NO;

    NSString *sceneCode = OCString(task[@"sceneCode"]) ?: @"";
    NSString *taskType = OCString(task[@"taskType"]) ?: @"";
    if (sceneCode.length == 0 || taskType.length == 0) return NO;

    if ([title isEqualToString:kAFOceanQuizTitle]) {
        if ([self answerOceanQuestion]) {
            [self addLog:@"海洋任务🧾完成[%@]", title];
            return YES;
        }
        return NO;
    }

    BOOL isDirectFinish = NO;
    for (NSString *prefix in kAFOceanFinishPrefixes()) {
        if ([title hasPrefix:prefix]) {
            isDirectFinish = YES;
            break;
        }
    }
    if (!isDirectFinish) return NO;

    NSDictionary *reply = [self callOperation:@"com.alipay.antiep.finishTask"
                                  jsonRequest:[AFAntOceanRpcCall finishTaskWithSceneCode:sceneCode
                                                                               taskType:taskType]];
    if (!reply) return NO;
    [self addLog:@"海洋任务🧾完成[%@]", title];
    return YES;
}

#pragma mark 神秘海洋摸鱼

/// The seven stock fish images upstream draws from, verbatim from
/// `AntOcean.drawFish()`. The image id is the path segment between `img/` and
/// `/original`.
static NSArray<NSString *> *AFAntfishImageUrls(void) {
    static NSArray<NSString *> *urls = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        urls = @[
            @"https://mdn.alipayobjects.com/afts/img/JNVwTJAPzqMAAAAAQOAAAAgA9KBtAQJr/original?bz=ai_fish",
            @"https://mdn.alipayobjects.com/afts/img/ZK3FTK8eQ-IAAAAAQIAAAAgA9KBtAQJr/original?bz=ai_fish",
            @"https://mdn.alipayobjects.com/afts/img/Se_RQ7215tsAAAAAQQAAAAgA9KBtAQJr/original?bz=ai_fish",
            @"https://mdn.alipayobjects.com/afts/img/n8yQSYH-lvgAAAAAQGAAAAgA9KBtAQJr/original?bz=ai_fish",
            @"https://mdn.alipayobjects.com/afts/img/_rKKT6IJRWcAAAAAQKAAAAgA9KBtAQJr/original?bz=ai_fish",
            @"https://mdn.alipayobjects.com/afts/img/_zy6QaSffRMAAAAAQGAAAAgA9KBtAQJr/original?bz=ai_fish",
            @"https://mdn.alipayobjects.com/afts/img/3tFWT43StnAAAAAAQHAAAAgA9KBtAQJr/original?bz=ai_fish",
        ];
    });
    return urls;
}

/// Draw a fish so the touch-fish feature is unlocked. Returns YES on success.
- (BOOL)drawAntfish {
    NSArray<NSString *> *urls = AFAntfishImageUrls();
    NSString *url = urls[arc4random_uniform((uint32_t)urls.count)];

    NSRange start = [url rangeOfString:@"img/"];
    NSRange end = [url rangeOfString:@"/original"];
    if (start.location == NSNotFound || end.location == NSNotFound ||
        end.location <= NSMaxRange(start)) {
        return NO;
    }
    NSString *imageId = [url substringWithRange:
                         NSMakeRange(NSMaxRange(start), end.location - NSMaxRange(start))];

    NSDictionary *reply = [self callOperation:@"alipay.antaifish.h5.drawFish"
                                  jsonRequest:[AFAntOceanRpcCall drawFishWithImgId:imageId imgUrl:url]];
    if (!reply) return NO;
    [self addLog:@"开通摸鱼🐟提交画鱼成功"];
    return YES;
}

- (void)stepAntfish {
    if (![self.config boolForKey:@"autoTouchfish"]) return;

    NSDictionary *status = [self callOperation:@"alipay.antaifish.h5.status"
                                   jsonRequest:[AFAntOceanRpcCall antfishStatus]];
    if (!status) return;

    NSString *fishStatus = OCString(status[@"fishStatus"]) ?: @"DEFAULT_AI_FISH";
    if ([fishStatus isEqualToString:@"DEFAULT_AI_FISH"]) {
        [self drawAntfish];
    }

    NSDictionary *home = [self callOperation:@"alipay.antaifish.h5.homepage"
                                 jsonRequest:[AFAntOceanRpcCall antfishHomepage]];
    if (!home) return;

    NSDictionary *myFish = OCDict(home[@"myFish"]);
    if (!myFish) {
        [self addLog:@"海洋摸鱼未获取到[我的鱼信息]"];
        return;
    }
    NSDictionary *interact = OCDict(myFish[@"interactVO"]);
    if (!interact) {
        [self addLog:@"海洋摸鱼🐟未获取到交互状态信息"];
        return;
    }

    NSInteger remain = OCInteger(interact[@"remainTouchChance"]);
    if (remain <= 0) {
        [self addLog:@"海洋摸鱼🐟今日没有剩余摸鱼次数"];
        return;
    }

    NSInteger touchCount = 0;
    NSInteger totalEnergy = 0;
    NSInteger guard = remain + 5;   // loop protection, as upstream

    while (remain > 0 && guard-- > 0) {
        NSDictionary *touch = [self callOperation:@"alipay.antaifish.h5.touchfish"
                                      jsonRequest:[AFAntOceanRpcCall antfishTouchfish]];
        if (!touch) {
            [self addLog:@"海洋摸鱼🐟摸鱼失败"];
            break;
        }
        touchCount += 1;

        NSString *touchType = OCString(touch[@"touchType"]) ?: @"";
        NSDictionary *capture = OCDict(touch[@"captureInfoVO"]);

        // energyGain accumulates across the reward list and is then added to the
        // total once per reward -- that is what upstream does, so the logged total
        // can exceed the real gain when a touch yields several rewards. Kept as-is
        // to stay faithful; it affects only the log line.
        NSInteger energyGain = 0;
        for (id entry in OCArray(touch[@"touchRewardList"])) {
            NSDictionary *reward = OCDict(entry);
            if (!reward) continue;
            NSDictionary *extInfo = OCDict(reward[@"extInfo"]);
            if (!extInfo) continue;
            NSDictionary *popup = OCDict(extInfo[@"popup"]);
            if (!popup) continue;

            NSInteger rights = OCInteger(popup[@"rightsNums"]);
            energyGain += rights;

            if (capture && [touchType isEqualToString:@"touchFish"]) {
                NSString *nickName = OCString(capture[@"nickName"]) ?: @"";
                NSString *userId = OCString(capture[@"userId"]) ?: @"未知ID";
                NSString *displayName = nickName.length ? nickName : userId;
                [self addLog:@"海洋摸鱼🐟摸到了[%@]的鱼获得%ldg能量", displayName, (long)rights];
            } else {
                [self addLog:@"海洋摸鱼🐟[%@]%ldg", OCString(popup[@"name"]) ?: @"", (long)rights];
            }
            totalEnergy += energyGain;
        }

        NSDictionary *myFishResult = OCDict(touch[@"myFish"]);
        NSDictionary *interactResult = myFishResult ? OCDict(myFishResult[@"interactVO"]) : nil;
        if (interactResult) {
            remain = OCInteger(interactResult[@"remainTouchChance"]);
        } else {
            remain -= 1;
        }
    }

    if (touchCount > 0) {
        [self addLog:@"海洋摸鱼🐟本次共摸鱼%ld次获得%ldg能量", (long)touchCount, (long)totalEnergy];
    }
}

#pragma mark 证书兑换

/// Port of `AntOcean.exchangeProject()`. Upstream walks the phase list and redeems
/// every phase that reports `canExchange`.
///
/// Upstream would throw on a nil `properties` (`properties.optString(...)` on null);
/// this returns early instead, since the redemption has already happened at that
/// point and only the log line would be lost.
- (void)stepExchangeCertificate {
    if (![self.config boolForKey:@"autoExchangeCertificate"]) return;

    NSDictionary *root = [self callOperation:@"alipay.antaifish.h5.queryProjectDetail"
                                 jsonRequest:[AFAntOceanRpcCall queryProjectDetail]];
    if (!root) return;

    NSArray *phases = OCArray(OCDict(root[@"project"])[@"phaseList"]);
    if (phases.count == 0) {
        [self addLog:@"海洋摸鱼未获取到证书记录"];
        return;
    }

    NSInteger exchanged = 0;
    for (id entry in phases) {
        NSDictionary *phase = OCDict(entry);
        if (!phase) continue;
        NSString *status = OCString(phase[@"exchangeStatus"]) ?: @"";
        // levelNotEnough means this phase is not reachable yet; anything else that
        // is not canExchange just waits.
        if (![status isEqualToString:@"canExchange"]) continue;

        NSDictionary *reply = [self callOperation:@"alipay.antaifish.h5.exchangeProject"
                                      jsonRequest:[AFAntOceanRpcCall exchangeProject]];
        if (!reply) {
            [self addLog:@"海洋摸鱼证书兑换失败"];
            continue;
        }

        NSDictionary *properties = OCDict(reply[@"properties"]);
        if (!properties) continue;
        NSString *region = OCString(properties[@"region"]) ?: @"";
        NSString *releasePoint = OCString(properties[@"releasePoint"]) ?: @"";
        NSString *protectContent = OCString(properties[@"protectContent"]) ?: @"";
        NSString *certificateName = OCString(properties[@"certificateName"]) ?: @"";
        exchanged += 1;
        [self addLog:@"海洋摸鱼🐟兑换证书#%@%@%@(%@)", region, releasePoint,
               protectContent, certificateName];
    }

    if (exchanged == 0) {
        [self addLog:@"海洋摸鱼没有可兑换的证书"];
    }
}

#pragma mark 复刻海域

/// Port of `AntOcean.queryReplicaHome` and its three helpers.
///
/// Order matters: upstream collects replica assets first, then unlocks a finished
/// phase, then claims finished replica tasks. All three sub-flows are guarded on
/// their own response shape, so a missing section just skips that part.
- (void)stepReplica {
    if (![self.config boolForKey:@"autoReplica"]) return;

    NSDictionary *home = [self callOperation:@"alipay.antocean.ocean.h5.queryReplicaHome"
                                 jsonRequest:[AFAntOceanRpcCall queryReplicaHome]];
    if (!home) return;

    NSDictionary *assetVO = OCDict(home[@"userReplicaAssetVO"]);
    NSInteger collectable = assetVO ? OCInteger(assetVO[@"canCollectAssetNum"]) : 0;
    NSInteger collected = 0;
    for (NSInteger index = 0; index < collectable; index++) {
        NSDictionary *reply = [self callOperation:@"alipay.antocean.ocean.h5.collectReplicaAsset"
                                      jsonRequest:[AFAntOceanRpcCall collectReplicaAsset]];
        if (!reply) break;
        collected += 1;
        [self addLog:@"神奇海洋🐳[学习海洋科普知识]#获得[潘多拉能量*1]"];
    }

    NSDictionary *phaseVO = OCDict(home[@"userCurrentPhaseVO"]);
    NSDictionary *replicaInfo = OCDict(home[@"userReplicaInfoVO"]);
    if (phaseVO && replicaInfo) {
        NSString *phaseStatus = OCString(phaseVO[@"phaseStatus"]) ?: @"";
        NSString *phaseCode = OCString(phaseVO[@"phaseCode"]) ?: @"";
        NSString *replicaCode = OCString(replicaInfo[@"code"]) ?: @"";
        if ([phaseStatus isEqualToString:@"COMPLETED"] &&
            phaseCode.length && replicaCode.length) {
            NSDictionary *reply = [self callOperation:@"alipay.antocean.ocean.h5.unLockReplicaPhase"
                                          jsonRequest:[AFAntOceanRpcCall unLockReplicaPhaseWithReplicaCode:replicaCode
                                                                                             replicaPhaseCode:phaseCode]];
            if (reply) {
                NSString *name = OCString(OCDict(OCDict(reply[@"currentPhaseInfo"])[@"extInfo"])[@"name"]);
                [self addLog:@"神奇海洋🐳迎回[%@]", name ?: @"未知"];
            }
        }
    }

    // The replica task list is the shared ocean task endpoint, so the payload has
    // the same `antOceanTaskVOList` shape as the main task step.
    NSDictionary *tasks = [self callOperation:@"alipay.antocean.ocean.h5.queryTaskList"
                                  jsonRequest:[AFAntOceanRpcCall queryReplicaTaskList]];
    NSInteger claimed = 0;
    for (id entry in (tasks ? OCArray(tasks[@"antOceanTaskVOList"]) : nil)) {
        NSDictionary *task = OCDict(entry);
        if (!task) continue;
        if (![OCString(task[@"taskStatus"]) isEqualToString:@"FINISHED"]) continue;

        NSString *taskType = OCString(task[@"taskType"]) ?: @"";
        if (taskType.length == 0) continue;
        NSString *title = OCString(OCParseBizInfo(task)[@"taskTitle"]) ?: taskType;

        NSDictionary *reply = [self callOperation:@"com.alipay.antiep.receiveTaskAward"
                                      jsonRequest:[AFAntOceanRpcCall receiveReplicaTaskAwardWithTaskType:taskType]];
        if (!reply) continue;
        claimed += 1;
        [self addLog:@"神奇海洋🐳领取[%@]奖励#获得[潘多拉能量*%ld]", title,
               (long)OCInteger(reply[@"incAwardCount"])];
    }

    if (collected == 0 && claimed == 0) {
        [self addLog:@"复刻海域本轮没有可领取的内容"];
    }
}

#pragma mark Entry point

- (void)performRunWithCompletion:(AFRunCompletion)completion {
    if (![self.config boolForKey:@"autoTasks"] && ![self.config boolForKey:@"autoQuiz"]) {
        completion(AFRunOutcomeSkipped, @"海洋任务未启用任何子功能");
        return;
    }

    NSDictionary *status = [self callOperation:@"alipay.antocean.ocean.h5.queryOceanStatus"
                                   jsonRequest:[AFAntOceanRpcCall queryOceanStatus]];
    if (!status) {
        completion(AFRunOutcomeFailed, @"海洋状态查询失败");
        return;
    }
    if (!OCBool(status[@"opened"])) {
        [self addLog:@"请先开启神奇海洋，并完成引导教程"];
        completion(AFRunOutcomeSkipped, @"神奇海洋未开启");
        return;
    }

    NSDictionary *root = [self callOperation:@"alipay.antocean.ocean.h5.queryTaskList"
                                 jsonRequest:[AFAntOceanRpcCall queryTaskList]];
    if (!root) {
        completion(AFRunOutcomeFailed, @"海洋任务列表获取失败");
        return;
    }

    NSArray *tasks = OCArray(root[@"antOceanTaskVOList"]);
    if (tasks.count == 0) {
        [self addLog:@"海洋任务列表为空"];
        completion(AFRunOutcomeSkipped, @"没有海洋任务");
        return;
    }

    NSInteger claimed = 0;
    NSInteger finished = 0;
    NSInteger handled = 0;

    for (id entry in tasks) {
        if (handled >= kAFOceanMaxTasksPerRun) break;
        NSDictionary *task = OCDict(entry);
        if (!task) continue;

        NSString *taskStatus = OCString(task[@"taskStatus"]) ?: @"";
        if ([taskStatus isEqualToString:@"RECEIVED"]) continue;

        NSString *sceneCode = OCString(task[@"sceneCode"]) ?: @"";
        NSString *taskType = OCString(task[@"taskType"]) ?: @"";
        NSDictionary *bizInfo = OCParseBizInfo(task);
        NSString *title = OCString(bizInfo[@"taskTitle"]) ?: taskType;

        NSInteger times = OCInteger(task[@"rightsTimes"]);
        NSInteger limit = OCInteger(task[@"rightsTimesLimit"]);

        handled += 1;

        // Anything no longer TODO can be collected first.
        if (![taskStatus isEqualToString:@"TODO"]) {
            if ([self claimAwardSceneCode:sceneCode taskType:taskType title:title]) claimed += 1;
            if (limit > 0 && limit <= times) continue;
        }

        NSInteger remaining = (limit > 0) ? MAX((NSInteger)0, limit - times) : 1;
        if (remaining <= 0) continue;

        for (NSInteger round = 0; round < remaining; round++) {
            if (![self finishTask:task title:title]) break;
            finished += 1;
            [NSThread sleepForTimeInterval:0.5];
            if ([self claimAwardSceneCode:sceneCode taskType:taskType title:title]) claimed += 1;
        }
    }

    if (claimed == 0 && finished == 0) {
        [self addLog:@"本轮没有可申报或可领取的海洋任务"];
    }
    [self stepAntfish];
    [self stepExchangeCertificate];
    [self stepReplica];
    completion(AFRunOutcomeSuccess, @"海洋任务完成");
}

@end
