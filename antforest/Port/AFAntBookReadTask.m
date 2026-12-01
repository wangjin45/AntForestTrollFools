//
//  AFAntBookReadTask.m
//  AntForestPort
//

#import "AFAntBookReadTask.h"
#import "AFRpc.h"
#import "Rpc/AFAntBookReadRpcCall.h"

// arc4random_uniform lives in stdlib.h; include it explicitly rather than
// relying on Foundation to pull it in.
#include <stdlib.h>

/// Sesame-GR caps the reading loop at 17 sync rounds and stops once the reported
/// cumulative energy reaches the daily ceiling.
static NSInteger const kAFBookReadMaxSyncRounds = 17;
/// Below this many "今日听读时长" minutes the module still needs to read.
static NSInteger const kAFBookReadTargetMinutes = 450;
/// Recursion cap for the follow-up/jump task pass. The Android module recurses
/// unbounded; a bound keeps a misbehaving backend from looping forever.
static NSInteger const kAFBookReadMaxTaskPasses = 3;

#pragma mark - Tolerant JSON accessors

static NSDictionary *BRDict(id value) {
    return [value isKindOfClass:[NSDictionary class]] ? (NSDictionary *)value : nil;
}

static NSArray *BRArray(id value) {
    return [value isKindOfClass:[NSArray class]] ? (NSArray *)value : nil;
}

static NSString *BRString(id value) {
    if ([value isKindOfClass:[NSString class]]) return (NSString *)value;
    if ([value isKindOfClass:[NSNumber class]]) return [(NSNumber *)value stringValue];
    return nil;
}

static NSInteger BRInteger(id value) {
    if ([value isKindOfClass:[NSNumber class]]) return [(NSNumber *)value integerValue];
    if ([value isKindOfClass:[NSString class]]) return [(NSString *)value integerValue];
    return 0;
}

static BOOL BRBool(id value) {
    if ([value isKindOfClass:[NSNumber class]]) return [(NSNumber *)value boolValue];
    if ([value isKindOfClass:[NSString class]]) {
        NSString *s = [(NSString *)value lowercaseString];
        return [s isEqualToString:@"true"] || [s isEqualToString:@"1"];
    }
    return NO;
}

static id BRPath(id root, NSString *path) {
    id node = root;
    for (NSString *component in [path componentsSeparatedByString:@"."]) {
        NSDictionary *dict = BRDict(node);
        if (!dict) return nil;
        node = dict[component];
        if (node == (id)[NSNull null]) return nil;
    }
    return node;
}

/// Extract the text between `prefix` and `suffix`, mirroring
/// `StringUtil.getSubString(text, prefix, suffix)`. Returns nil when either
/// marker is missing or the order is wrong.
static NSString *BRSubstringBetween(NSString *text, NSString *prefix, NSString *suffix) {
    if (text.length == 0) return nil;
    NSRange from = [text rangeOfString:prefix];
    if (from.location == NSNotFound) return nil;
    NSUInteger start = NSMaxRange(from);
    NSRange tail = NSMakeRange(start, text.length - start);
    NSRange to = [text rangeOfString:suffix options:0 range:tail];
    if (to.location == NSNotFound) return nil;
    return [text substringWithRange:NSMakeRange(start, to.location - start)];
}

/// Integer parsed out of `text` between the given markers, or `fallback`.
static NSInteger BRIntegerBetween(NSString *text, NSString *prefix, NSString *suffix, NSInteger fallback) {
    NSString *slice = BRSubstringBetween(text, prefix, suffix);
    if (slice.length == 0) return fallback;
    NSScanner *scanner = [NSScanner scannerWithString:slice];
    NSInteger value = fallback;
    if ([scanner scanInteger:&value]) return value;
    return fallback;
}

/// `RandomUtil.nextInt(min, max)` equivalent, inclusive of both bounds.
static NSInteger BRRandomInt(NSInteger minimum, NSInteger maximum) {
    if (maximum <= minimum) return minimum;
    return minimum + (NSInteger)arc4random_uniform((uint32_t)(maximum - minimum + 1));
}

/// Hand-ported `AntBookReadRpcCall.syncUserReadInfo`, which the generator could
/// not emit because it needs randomness and a timestamp. The payload shape is
/// copied verbatim from the Java source.
static NSString *BRSyncUserReadInfoBody(NSString *bookId, NSString *chapterId) {
    NSInteger readCount = BRRandomInt(40, 200);
    NSInteger readTime = BRRandomInt(160, 170) * 10000;
    long long timestamp = (long long)([[NSDate date] timeIntervalSince1970] * 1000.0);
    return [NSString stringWithFormat:
            @"[{\"bookId\":\"%@\",\"chInfo\":\"ch_appcenter__chsub_9patch\",\"chapterId\":\"%@\","
             "\"miniClientVersion\":\"1.0.0\",\"readCount\":%ld,\"readTime\":%ld,"
             "\"timeStamp\":%lld,\"volumeId\":\"\",\"yuyanVersion\":\"%@\"}]",
            bookId ?: @"", chapterId ?: @"",
            (long)readCount, (long)readTime, timestamp,
            kAntBookReadRpcCall_VERSION];
}

@interface AFAntBookReadTask ()
@property (nonatomic, assign) NSInteger minEnergyPerRun;
@end

@implementation AFAntBookReadTask

+ (instancetype)task {
    static AFAntBookReadTask *task = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        task = [[AFAntBookReadTask alloc] init];
    });
    return task;
}

- (instancetype)init {
    self = [super initWithIdentifier:@"antBookRead"
                               title:@"读书听书"
                             summary:@"自动阅读书籍累积听读时长、领取阅读任务奖励与开启宝箱（对应芝麻粒「读书听书」）"];
    if (self) {
        [self declareField:[AFField integerField:@"startHour"
                                           title:@"每日开始时刻（小时）"
                                          detail:@"芝麻粒在 8 点后才执行"
                                             def:8 min:0 max:23]];
        [self declareField:[AFField integerField:@"minEnergyPerRun"
                                           title:@"本轮目标能量（g）"
                                          detail:@"累计能量达到该值即停止本轮阅读，芝麻粒为 150"
                                             def:150 min:0 max:1000]];
        // The Android module gates on a six-hour gap between runs.
        self.runInterval = 6 * 3600.0;
        _minEnergyPerRun = 150;
    }
    return self;
}

#pragma mark RPC helper

/// Call a generated builder and return the whole decoded reply.
///
/// AntBookRead checks `success` and then reads `data` itself, so the raw
/// dictionary is what callers need here.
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

#pragma mark 阅读

- (void)stepReadBook {
    NSDictionary *center = [self callOperation:@"com.alipay.antbookpromo.taskcenter.queryTaskCenterPage"
                                   jsonRequest:[AFAntBookReadRpcCall queryTaskCenterPage]];
    if (!center) return;

    NSString *durationText = BRString(BRPath(center, @"data.benefitAggBlock.todayPlayDurationText"));
    NSInteger minutes = BRIntegerBetween(durationText, @"今日听读时长", @"分钟", 0);
    if (minutes >= kAFBookReadTargetMinutes) {
        [self addLog:@"今日听读时长已达 %ld 分钟，跳过阅读", (long)minutes];
        return;
    }

    NSDictionary *home = [self callOperation:@"com.alipay.antbookread.biz.mgw.queryHomePage"
                                 jsonRequest:[AFAntBookReadRpcCall queryHomePage]];
    if (!home) return;

    NSArray *cards = BRArray(BRPath(home, @"data.dynamicCardList"));
    NSDictionary *firstCard = cards.count ? BRDict(cards.firstObject) : nil;
    NSArray *books = BRArray(BRPath(firstCard, @"data.bookList"));
    if (books.count == 0) {
        [self addLog:@"首页没有可阅读书籍"];
        return;
    }

    NSInteger position = BRRandomInt(0, (NSInteger)books.count - 1);
    NSString *bookId = BRString(BRDict(books[(NSUInteger)position])[@"bookId"]);
    if (bookId.length == 0) {
        [self addLog:@"随机书籍缺少 bookId"];
        return;
    }

    NSDictionary *content = [self callOperation:@"com.alipay.antbookread.biz.mgw.queryReaderContent"
                                    jsonRequest:[AFAntBookReadRpcCall queryReaderContentWithBookId:bookId]];
    if (!content) return;

    NSString *chapterId = BRString(BRPath(content, @"data.nextChapterId"));
    NSString *name = BRString(BRPath(content, @"data.readerHomePageVO.name")) ?: bookId;
    if (chapterId.length == 0) {
        [self addLog:@"书籍「%@」没有下一章节", name];
        return;
    }

    NSInteger targetEnergy = [self.config integerForKey:@"minEnergyPerRun"];
    if (targetEnergy <= 0) targetEnergy = self.minEnergyPerRun;

    for (NSInteger round = 0; round < kAFBookReadMaxSyncRounds; round++) {
        NSInteger energy = 0;

        NSString *syncBody = BRSyncUserReadInfoBody(bookId, chapterId);
        NSDictionary *sync = [self callOperation:@"com.alipay.antbookread.biz.mgw.syncUserReadInfo"
                                     jsonRequest:syncBody];
        if (sync) {
            NSDictionary *energyInfo = [self callOperation:@"com.alipay.antbookread.biz.mgw.queryReaderForestEnergyInfo"
                                               jsonRequest:[AFAntBookReadRpcCall queryReaderForestEnergyInfoWithBookId:bookId]];
            if (energyInfo) {
                NSString *tips = BRString(BRPath(energyInfo, @"data.tips")) ?: @"";
                if ([tips containsString:@"已得"]) {
                    energy = BRIntegerBetween(tips, @"已得", @"g", 0);
                }
                [self addLog:@"阅读书籍📚[%@]#累计能量%ldg", name, (long)energy];
            }
        }

        if (energy >= targetEnergy) break;
        [NSThread sleepForTimeInterval:1.5];
    }
}

#pragma mark 阅读任务

- (void)collectTaskPrize:(NSString *)taskId taskType:(NSString *)taskType title:(NSString *)title {
    if (taskId.length == 0) return;
    NSDictionary *reply = [self callOperation:@"com.alipay.antbookpromo.taskcenter.collectTaskPrize"
                                  jsonRequest:[AFAntBookReadRpcCall collectTaskPrizeWithTaskId:taskId
                                                                                       taskType:taskType]];
    if (!reply) return;
    NSInteger coin = BRInteger(BRPath(reply, @"data.coinNum"));
    [self addLog:@"阅读任务📖[%@]#%ld", title.length ? title : taskType, (long)coin];
}

- (void)finishTask:(NSString *)taskId taskType:(NSString *)taskType {
    if (taskId.length == 0) return;
    [self callOperation:@"com.alipay.antbookpromo.taskcenter.taskFinish"
            jsonRequest:[AFAntBookReadRpcCall taskFinishWithTaskId:taskId taskType:taskType]];
}

/// One pass over the task list. Returns `YES` when a follow-up/jump task was
/// finished, which is the signal the Android module uses to re-query.
- (BOOL)runTaskPass {
    NSDictionary *center = [self callOperation:@"com.alipay.antbookpromo.taskcenter.queryTaskCenterPage"
                                   jsonRequest:[AFAntBookReadRpcCall queryTaskCenterPage]];
    if (!center) return NO;

    NSArray *groups = BRArray(BRPath(center, @"data.userTaskListModuleVO.userTaskGroupList"));
    BOOL needsRecheck = NO;

    for (id groupEntry in groups) {
        NSArray *tasks = BRArray(BRDict(groupEntry)[@"userTaskList"]);
        for (id taskEntry in tasks) {
            NSDictionary *task = BRDict(taskEntry);
            if (!task) continue;

            NSString *status = BRString(task[@"taskStatus"]) ?: @"";
            NSString *taskType = BRString(task[@"taskType"]) ?: @"";
            NSString *title = BRString(task[@"title"]) ?: @"";
            NSString *taskId = BRString(task[@"taskId"]) ?: @"";

            if ([status isEqualToString:@"TO_RECEIVE"]) {
                if ([taskType isEqualToString:@"READ_MULTISTAGE"]) {
                    // Sub-tasks carry their own ids; taskType/title stay at the
                    // group level, matching the Android module.
                    NSArray *subTasks = BRArray(task[@"multiSubTaskList"]);
                    for (id subEntry in subTasks) {
                        NSDictionary *sub = BRDict(subEntry);
                        if (![BRString(sub[@"taskStatus"]) isEqualToString:@"TO_RECEIVE"]) continue;
                        [self collectTaskPrize:BRString(sub[@"taskId"]) taskType:taskType title:title];
                    }
                } else {
                    [self collectTaskPrize:taskId taskType:taskType title:title];
                }
                continue;
            }

            if (![status isEqualToString:@"NOT_DONE"]) continue;

            if ([taskType isEqualToString:@"AD_VIDEO_TASK"]) {
                for (NSInteger attempt = 0; attempt < 5; attempt++) {
                    [self finishTask:taskId taskType:taskType];
                    [NSThread sleepForTimeInterval:1.5];
                    [self collectTaskPrize:taskId taskType:taskType title:title];
                    [NSThread sleepForTimeInterval:1.5];
                }
            } else if ([taskType isEqualToString:@"FOLLOW_UP"] || [taskType isEqualToString:@"JUMP"]) {
                [self finishTask:taskId taskType:taskType];
                needsRecheck = YES;
            }
        }
    }
    return needsRecheck;
}

- (void)stepTasks {
    for (NSInteger pass = 0; pass < kAFBookReadMaxTaskPasses; pass++) {
        if (![self runTaskPass]) break;
        [self addLog:@"存在关注/跳转类任务，重新拉取任务列表（第 %ld 轮）", (long)(pass + 1)];
    }
}

#pragma mark 宝箱

- (void)stepTreasureBox {
    NSDictionary *reply = [self callOperation:@"com.alipay.antbookpromo.taskcenter.queryTreasureBox"
                                  jsonRequest:[AFAntBookReadRpcCall queryTreasureBox]];
    if (!reply) return;

    NSDictionary *box = BRDict(BRPath(reply, @"data.treasureBoxVo"));
    if (!box) return;
    if (box[@"countdown"] != nil) {
        [self addLog:@"宝箱倒计时中，暂不可开"];
        return;
    }
    if (![BRString(box[@"status"]) isEqualToString:@"CAN_OPEN"]) {
        [self addLog:@"宝箱状态 %@，暂不可开", BRString(box[@"status"]) ?: @"未知"];
        return;
    }

    NSDictionary *opened = [self callOperation:@"com.alipay.antbookpromo.taskcenter.openTreasureBox"
                                   jsonRequest:[AFAntBookReadRpcCall openTreasureBox]];
    if (!opened) return;
    NSInteger coin = BRInteger(BRPath(opened, @"data.coinNum"));
    [self addLog:@"阅读任务📖[打开宝箱]#%ld", (long)coin];
}

#pragma mark Entry point

- (BOOL)isPastStartHour {
    NSInteger hour = [[NSCalendar currentCalendar] component:NSCalendarUnitHour
                                                    fromDate:[NSDate date]];
    return hour >= [self.config integerForKey:@"startHour"];
}

- (void)performRunWithCompletion:(AFRunCompletion)completion {
    if (![self isPastStartHour]) {
        completion(AFRunOutcomeSkipped, @"未到每日开始时刻");
        return;
    }

    [self stepReadBook];
    [self stepTasks];
    [self stepTreasureBox];

    completion(AFRunOutcomeSuccess, @"读书听书完成");
}

@end
