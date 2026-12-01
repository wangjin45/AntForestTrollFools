//
//  AFAntInsuranceTask.m
//  AntForestPort
//

#import "AFAntInsuranceTask.h"
#import "AFRpc.h"
#import "Rpc/AFAntInsuranceRpcCall.h"

/// Exchange item ids, verbatim from AntInsurance.java.
static NSString *const kAFInsuranceBubbleBoostItemId  = @"IT20230214000700069722";
static NSString *const kAFInsuranceGoldenTicketItemId = @"IT20240322000100086304";

/// 安心豆 account product code.
static NSString *const kAFInsuranceBeanProdCode = @"INS_BLUE_BEAN";

/// Entrance tag stamped onto each claim payload, from AntInsurance.java.
static NSString *const kAFInsuranceEntrance = @"jkj_zhima_dairy66";

#pragma mark - Tolerant JSON accessors

static NSDictionary *AIDict(id value) {
    return [value isKindOfClass:[NSDictionary class]] ? (NSDictionary *)value : nil;
}

static NSArray *AIArray(id value) {
    return [value isKindOfClass:[NSArray class]] ? (NSArray *)value : nil;
}

static NSString *AIString(id value) {
    if ([value isKindOfClass:[NSString class]]) return (NSString *)value;
    if ([value isKindOfClass:[NSNumber class]]) return [(NSNumber *)value stringValue];
    return nil;
}

static NSInteger AIInteger(id value) {
    if ([value isKindOfClass:[NSNumber class]]) return [(NSNumber *)value integerValue];
    if ([value isKindOfClass:[NSString class]]) return [(NSString *)value integerValue];
    return 0;
}

static BOOL AIBool(id value) {
    if ([value isKindOfClass:[NSNumber class]]) return [(NSNumber *)value boolValue];
    if ([value isKindOfClass:[NSString class]]) {
        NSString *s = [(NSString *)value lowercaseString];
        return [s isEqualToString:@"true"] || [s isEqualToString:@"1"];
    }
    return NO;
}

/// Walk a dotted path through nested dictionaries.
static id AIPath(id root, NSString *path) {
    id node = root;
    for (NSString *component in [path componentsSeparatedByString:@"."]) {
        NSDictionary *dict = AIDict(node);
        if (!dict) return nil;
        node = dict[component];
        if (node == (id)[NSNull null]) return nil;
    }
    return node;
}

/// Serialise a dictionary to the JSON text the generated builder expects for a
/// `JSONObject` parameter. Returns nil when serialisation fails.
static NSString *AIJSONString(NSDictionary *dict) {
    if (!dict) return nil;
    NSError *error = nil;
    NSData *data = [NSJSONSerialization dataWithJSONObject:dict options:0 error:&error];
    if (!data) return nil;
    return [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
}

@interface AFAntInsuranceTask ()
@end

@implementation AFAntInsuranceTask

+ (instancetype)task {
    static AFAntInsuranceTask *task = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        task = [[AFAntInsuranceTask alloc] init];
    });
    return task;
}

- (instancetype)init {
    self = [super initWithIdentifier:@"antMember.insurance"
                               title:@"蚂蚁保障"
                             summary:@"安心豆签到与兑换、天天领保障福利、保障金领取（对应芝麻粒「蚂蚁保障」）"];
    if (self) {
        [self declareField:[AFField boolField:@"beanSignIn"
                                        title:@"安心豆签到"
                                       detail:@"每日签到领取安心豆奖励"
                                          def:YES]];
        [self declareField:[AFField boolField:@"beanExchangeBubbleBoost"
                                        title:@"兑换能量保护罩"
                                       detail:@"消耗安心豆兑换 IT20230214000700069722"
                                          def:NO]];
        [self declareField:[AFField boolField:@"beanExchangeGoldenTicket"
                                        title:@"兑换金票"
                                       detail:@"消耗安心豆兑换 IT20240322000100086304"
                                          def:NO]];
        [self declareField:[AFField boolField:@"gainSumInsured"
                                        title:@"领保障金与天天福利"
                                       detail:@"领取待领保障金并抽取天天福利"
                                          def:YES]];
        self.runInterval = 3600.0;
    }
    return self;
}

#pragma mark RPC helpers

/// Call a generated builder and return the response root.
///
/// Sesame-GR reads some replies from `result` and others from `data`, so both
/// shapes are normalised here instead of at each call site.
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

    NSDictionary *raw = response.raw;
    NSDictionary *root = AIDict(raw[@"result"]) ?: AIDict(raw[@"data"]);
    return root ?: raw;
}

#pragma mark 安心豆签到

- (void)stepBeanSignIn {
    if (![self.config boolForKey:@"beanSignIn"]) return;

    NSString *json = [AFAntInsuranceRpcCall beanQuerySignInProcess];
    NSDictionary *root = [self callOperation:@"com.alipay.insmarketingbff.bean.querySignInProcess"
                                 jsonRequest:json];
    if (!root) return;

    if (!AIBool(root[@"canPush"])) {
        [self addLog:@"安心豆今日已签到"];
        return;
    }

    NSString *triggerJson = [AFAntInsuranceRpcCall beanSignInTrigger];
    NSDictionary *trigger = [self callOperation:@"com.alipay.insmarketingbff.bean.signInTrigger"
                                    jsonRequest:triggerJson];
    if (!trigger) return;

    NSString *prizeName = @"";
    NSArray *orders = AIArray(trigger[@"prizeSendOrderDTOList"]);
    if (orders.count) {
        prizeName = AIString(AIDict(orders.firstObject)[@"prizeName"]) ?: @"";
    }
    [self addLog:@"蚂蚁保障🛡️安心豆签到#获得[%@]", prizeName.length ? prizeName : @"奖励"];
}

#pragma mark 安心豆兑换

- (void)stepBeanExchangeWithItemId:(NSString *)itemId label:(NSString *)label {
    NSString *accountJson = [AFAntInsuranceRpcCall queryUserAccountInfoWithPointProdCode:kAFInsuranceBeanProdCode];
    NSDictionary *account = [self callOperation:@"com.alipay.insmarketingbff.point.queryUserAccountInfo"
                                    jsonRequest:accountJson];
    if (!account) return;
    NSInteger currentPoint = AIInteger(account[@"userCurrentPoint"]);

    NSString *detailJson = [AFAntInsuranceRpcCall beanExchangeDetailWithItemId:itemId];
    NSDictionary *detailRoot = [self callOperation:@"com.alipay.insmarketingbff.onestop.planTrigger"
                                       jsonRequest:detailJson];
    if (!detailRoot) return;

    NSDictionary *exchangeDetail = AIDict(AIPath(detailRoot, @"rspContext.params.exchangeDetail"));
    if (!exchangeDetail) {
        [self addLog:@"%@：兑换详情字段缺失", label];
        return;
    }

    NSString *itemName = AIString(exchangeDetail[@"itemName"]) ?: itemId;
    NSDictionary *consult = AIDict(exchangeDetail[@"itemExchangeConsultDTO"]);
    NSInteger cost = AIInteger(consult[@"realConsumePointAmount"]);
    BOOL canExchange = AIBool(consult[@"canExchange"]);

    if (!canExchange || cost > currentPoint) {
        [self addLog:@"%@：不可兑换（可兑=%@，需 %ld，现有 %ld）",
               label, canExchange ? @"是" : @"否", (long)cost, (long)currentPoint];
        return;
    }

    NSString *exchangeJson = [AFAntInsuranceRpcCall beanExchangeWithItemId:itemId pointAmount:cost];
    if ([self callOperation:@"com.alipay.insmarketingbff.onestop.planTrigger"
                jsonRequest:exchangeJson]) {
        [self addLog:@"蚂蚁保障🛡️安心豆兑换[%@]#消耗[%ld安心豆]", itemName, (long)cost];
    }
}

#pragma mark 天天领保障福利

- (void)stepLotteryDraw {
    AFDailyLedger *ledger = [AFDailyLedger sharedLedger];
    if (![ledger shouldRunTodayForKey:@"insurance.lotteryDraw"]) {
        [self addLog:@"今日已领取天天保障福利"];
        return;
    }

    NSString *json = [AFAntInsuranceRpcCall queryAvailableNum];
    NSDictionary *root = [self callOperation:@"com.alipay.insmarketingbff.lottery.queryAvailableNum"
                                 jsonRequest:json];
    if (!root) return;

    // The Android module only draws when the counter has reached 3.
    NSInteger num = AIInteger(root[@"num"]);
    if (num != 3) {
        [self addLog:@"天天福利进度 %ld/3，暂不抽取", (long)num];
        return;
    }

    NSString *drawJson = [AFAntInsuranceRpcCall lotteryDraw];
    NSError *error = nil;
    AFRpcResponse *response = [[AFRpc sharedClient] callOperationSync:@"com.alipay.insmarketingbff.lottery.draw"
                                                      jsonRequestData:drawJson
                                                                error:&error];
    if (!response || !response.success) {
        [self addLog:@"天天福利抽取失败：%@", response.message ?: error.localizedDescription ?: @"未知错误"];
        return;
    }

    NSArray *prizes = AIArray(response.raw[@"result"]);
    if (!prizes) prizes = AIArray(AIPath(response.raw, @"result.prizeList"));
    for (id entry in prizes) {
        NSString *prizeName = AIString(AIDict(entry)[@"prizeName"]);
        if (prizeName.length) {
            [self addLog:@"蚂蚁保障🛡️天天领取保障福利#获得[%@]", prizeName];
        }
    }
    [ledger markDoneTodayForKey:@"insurance.lotteryDraw"];
}

#pragma mark 保障金领取

/// Claim one gift node. The Android module only acts when `sendType == 1`
/// (default 2), which marks the node as claimable. Returns `YES` when a claim
/// was actually issued.
- (BOOL)claimGiftNode:(NSDictionary *)gift {
    if (!gift) return NO;
    if (AIInteger(gift[@"sendType"] ?: @2) != 1) return NO;

    NSMutableDictionary *payload = [gift mutableCopy];
    payload[@"entrance"] = kAFInsuranceEntrance;

    NSString *json = AIJSONString(payload);
    if (json.length == 0) {
        [self addLog:@"保障金请求体序列化失败，跳过"];
        return NO;
    }

    NSString *requestJson = [AFAntInsuranceRpcCall gainMyAndFamilySumInsuredWithData:json];
    NSDictionary *root = [self callOperation:@"com.alipay.insgiftbff.insgiftMain.gainMyAndFamilySumInsured"
                                 jsonRequest:requestJson];
    if (!root) return NO;

    NSString *yuan = AIString(AIPath(root, @"gainSumInsuredDTO.gainSumInsuredYuan"));
    if (yuan.length) {
        [self addLog:@"蚂蚁保障🛡️领取保障金#获得[%@元保额]", yuan];
    }
    return YES;
}

- (void)stepGainSumInsured {
    if (![self.config boolForKey:@"gainSumInsured"]) return;

    NSString *json = [AFAntInsuranceRpcCall queryMultiSceneWaitToGainList];
    NSError *error = nil;
    AFRpcResponse *response = [[AFRpc sharedClient] callOperationSync:
                                    @"com.alipay.insgiftbff.insgiftMain.queryMultiSceneWaitToGainList"
                                                      jsonRequestData:json
                                                                error:&error];
    if (!response || !response.success) {
        [self addLog:@"待领保障金查询失败：%@", response.message ?: error.localizedDescription ?: @"未知错误"];
        return;
    }

    NSDictionary *data = AIDict(response.data) ?: AIDict(response.raw[@"data"]);
    if (!data) {
        [self addLog:@"待领保障金：响应缺少 data"];
        return;
    }

    // Each value is either a list of claimable gifts or a single gift object.
    NSInteger claimed = 0;
    for (id key in data) {
        id node = data[key];
        NSArray *list = AIArray(node);
        if (list) {
            for (id entry in list) {
                if ([self claimGiftNode:AIDict(entry)]) claimed += 1;
            }
            continue;
        }
        NSDictionary *dict = AIDict(node);
        if (dict.count > 0 && [self claimGiftNode:dict]) {
            claimed += 1;
        }
    }
    if (claimed == 0) {
        [self addLog:@"没有待领取的保障金"];
    }
}

#pragma mark Entry point

- (void)performRunWithCompletion:(AFRunCompletion)completion {
    BOOL any = NO;
    for (NSString *key in @[@"beanSignIn", @"beanExchangeBubbleBoost",
                            @"beanExchangeGoldenTicket", @"gainSumInsured"]) {
        if ([self.config boolForKey:key]) {
            any = YES;
            break;
        }
    }
    if (!any) {
        completion(AFRunOutcomeSkipped, @"蚂蚁保障未启用任何子功能");
        return;
    }

    [self stepBeanSignIn];

    if ([self.config boolForKey:@"beanExchangeBubbleBoost"]) {
        [self stepBeanExchangeWithItemId:kAFInsuranceBubbleBoostItemId label:@"兑换能量保护罩"];
    }
    if ([self.config boolForKey:@"beanExchangeGoldenTicket"]) {
        [self stepBeanExchangeWithItemId:kAFInsuranceGoldenTicketItemId label:@"兑换金票"];
    }
    if ([self.config boolForKey:@"gainSumInsured"]) {
        [self stepLotteryDraw];
        [self stepGainSumInsured];
    }

    completion(AFRunOutcomeSuccess, @"蚂蚁保障完成");
}

@end
