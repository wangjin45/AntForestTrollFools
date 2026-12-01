//
//  AFOmegakoiTownTask.m
//  AntForestPort
//

#import "AFOmegakoiTownTask.h"
#import "AFRpc.h"
#import "Rpc/AFOmegakoiTownRpcCall.h"

/// Buildings only produce something worth collecting once the pending amount
/// reaches this threshold; below it the upstream module waits.
static double const kAFKoiHouseCollectThreshold = 500.0;

/// `taskId` that must never be auto-claimed: the upstream module skips it
/// because the reward needs a real in-game action.
static NSString *const kAFKoiSkipTaskId = @"dailyBuild";

#pragma mark - Enum tables (copied verbatim from OmegakoiTown.java)

/// `RewardType` ids, in declaration order.
static NSArray<NSString *> *AFKoiRewardIds(void) {
    static NSArray<NSString *> *ids = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        ids = @[@"gold", @"diamond", @"dyestuff", @"rubber", @"glass", @"certificate",
                @"shipping", @"tpuPhoneCaseCertificate", @"glassPhoneCaseCertificate",
                @"canvasBagCertificate", @"notebookCertificate", @"box", @"paper", @"cotton"];
    });
    return ids;
}

/// `RewardType.rewardNames`, positionally matched to `AFKoiRewardIds()`.
static NSArray<NSString *> *AFKoiRewardNames(void) {
    static NSArray<NSString *> *names = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        names = @[@"金币", @"钻石", @"颜料", @"橡胶", @"玻璃", @"合格证", @"包邮券",
                  @"TPU手机壳合格证", @"玻璃手机壳合格证", @"帆布袋合格证", @"记事本合格证",
                  @"快递包装盒", @"纸张", @"棉花"];
    });
    return names;
}

/// `HouseType` ids, in declaration order.
static NSArray<NSString *> *AFKoiHouseIds(void) {
    static NSArray<NSString *> *ids = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        ids = @[@"houseTrainStation", @"houseStop", @"houseBusStation", @"houseGas", @"houseSchool",
                @"houseService", @"houseHospital", @"housePolice", @"houseBank", @"houseRecycle",
                @"houseWasteTreatmentPlant", @"houseMetro", @"houseKfc", @"houseManicureShop",
                @"housePhoto", @"house5g", @"houseGame", @"houseLucky", @"housePrint", @"houseBook",
                @"houseGrocery", @"houseScience", @"housemarket1", @"houseMcd", @"houseStarbucks",
                @"houseRestaurant", @"houseFruit", @"houseDessert", @"houseClothes", @"zhiketang",
                @"houseFlower", @"houseMedicine", @"housePet", @"houseChick", @"houseFamilyMart",
                @"houseHouse", @"houseFlat", @"houseVilla", @"houseResident", @"housePowerPlant",
                @"houseWaterPlant", @"houseDailyChemicalFactory", @"houseToyFactory",
                @"houseSewageTreatmentPlant", @"houseSports", @"houseCinema", @"houseCotton",
                @"houseMarket", @"houseStadium", @"houseHotel", @"housebusiness", @"houseOrchard",
                @"housePark", @"houseFurnitureFactory", @"houseChipFactory", @"houseChemicalPlant",
                @"houseThermalPowerPlant", @"houseExpressStation", @"houseDormitory", @"houseCanteen",
                @"houseAdministrationBuilding", @"houseGourmetPalace", @"housePaperMill",
                @"houseAuctionHouse", @"houseCatHouse", @"houseStarPickingPavilion"];
    });
    return ids;
}

/// `HouseType.houseNames`, positionally matched to `AFKoiHouseIds()`.
static NSArray<NSString *> *AFKoiHouseNames(void) {
    static NSArray<NSString *> *names = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        names = @[@"火车站", @"停车场", @"公交站", @"加油站", @"学校", @"服务大厅", @"医院", @"警察局",
                  @"银行", @"回收站", @"垃圾处理厂", @"地铁站", @"快餐店", @"美甲店", @"照相馆",
                  @"移动营业厅", @"游戏厅", @"运气屋", @"打印店", @"书店", @"杂货店", @"科普馆",
                  @"菜场", @"汉堡店", @"咖啡厅", @"餐馆", @"水果店", @"甜品店", @"服装店", @"支课堂",
                  @"花店", @"药店", @"宠物店", @"庄园", @"全家便利店", @"平房", @"公寓", @"别墅",
                  @"居民楼", @"风力发电站", @"自来水厂", @"日化厂", @"玩具厂", @"污水处理厂",
                  @"体育馆", @"电影院", @"新疆棉花厂", @"超市", @"游泳馆", @"酒店", @"商场", @"果园",
                  @"公园", @"家具厂", @"芯片厂", @"化工厂", @"火电站", @"快递驿站", @"宿舍楼",
                  @"食堂", @"行政楼", @"美食城", @"造纸厂", @"拍卖行", @"喵小馆", @"神秘研究所"];
    });
    return names;
}

/// Look an id up in a parallel id/name pair. Returns the id itself when unknown,
/// where upstream would throw on an unmapped enum constant.
static NSString *AFKoiName(NSArray<NSString *> *ids, NSArray<NSString *> *names, NSString *identifier) {
    if (identifier.length == 0) return @"未知";
    NSUInteger index = [ids indexOfObject:identifier];
    if (index == NSNotFound || index >= names.count) return identifier;
    return names[index];
}

static NSString *AFKoiRewardName(NSString *itemId) {
    return AFKoiName(AFKoiRewardIds(), AFKoiRewardNames(), itemId);
}

static NSString *AFKoiHouseName(NSString *houseId) {
    return AFKoiName(AFKoiHouseIds(), AFKoiHouseNames(), houseId);
}

#pragma mark - Tolerant JSON accessors

static NSDictionary *KTDict(id value) {
    return [value isKindOfClass:[NSDictionary class]] ? (NSDictionary *)value : nil;
}

static NSArray *KTArray(id value) {
    return [value isKindOfClass:[NSArray class]] ? (NSArray *)value : nil;
}

static NSString *KTString(id value) {
    if ([value isKindOfClass:[NSString class]]) return (NSString *)value;
    if ([value isKindOfClass:[NSNumber class]]) return [(NSNumber *)value stringValue];
    return nil;
}

static NSInteger KTInteger(id value) {
    if ([value isKindOfClass:[NSNumber class]]) return [(NSNumber *)value integerValue];
    if ([value isKindOfClass:[NSString class]]) return [(NSString *)value integerValue];
    return 0;
}

static long long KTLongLong(id value) {
    if ([value isKindOfClass:[NSNumber class]]) return [(NSNumber *)value longLongValue];
    if ([value isKindOfClass:[NSString class]]) return [(NSString *)value longLongValue];
    return 0;
}

static double KTDouble(id value) {
    if ([value isKindOfClass:[NSNumber class]]) return [(NSNumber *)value doubleValue];
    if ([value isKindOfClass:[NSString class]]) return [(NSString *)value doubleValue];
    return 0;
}

static BOOL KTBool(id value) {
    if ([value isKindOfClass:[NSNumber class]]) return [(NSNumber *)value boolValue];
    if ([value isKindOfClass:[NSString class]]) {
        NSString *s = [(NSString *)value lowercaseString];
        return [s isEqualToString:@"true"] || [s isEqualToString:@"1"];
    }
    return NO;
}

static id KTPath(id root, NSString *path) {
    id node = root;
    for (NSString *component in [path componentsSeparatedByString:@"."]) {
        NSDictionary *dict = KTDict(node);
        if (!dict) return nil;
        node = dict[component];
        if (node == (id)[NSNull null]) return nil;
    }
    return node;
}

@interface AFOmegakoiTownTask ()
@end

@implementation AFOmegakoiTownTask

+ (instancetype)task {
    static AFOmegakoiTownTask *task = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        task = [[AFOmegakoiTownTask alloc] init];
    });
    return task;
}

- (instancetype)init {
    self = [super initWithIdentifier:@"omegakoiTown"
                               title:@"小镇"
                             summary:@"小镇任务领奖、每日签到、收取房屋产出"];
    if (self) {
        [self declareField:[AFField boolField:@"autoTasks"
                                        title:@"自动领取小镇任务"
                                       detail:@"已完成未领奖的小镇任务自动领奖"
                                          def:YES]];
        [self declareField:[AFField boolField:@"autoSignIn"
                                        title:@"自动签到"
                                       detail:@"当日未签到时自动签到"
                                          def:YES]];
        [self declareField:[AFField boolField:@"autoCollect"
                                        title:@"自动收取房屋产出"
                                       detail:@"待收金额达到 500 时自动收取"
                                          def:YES]];
        // The Android module gates on a six-hour gap between runs.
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

#pragma mark 任务领奖

- (void)stepTasks {
    if (![self.config boolForKey:@"autoTasks"]) return;

    NSDictionary *root = [self callOperation:@"com.alipay.omegakoi.town.v2.task.getUserTasks"
                                 jsonRequest:[AFOmegakoiTownRpcCall getUserTasks]];
    if (!root) return;

    NSArray *tasks = KTArray(KTPath(root, @"result.tasks"));
    if (tasks.count == 0) {
        [self addLog:@"小镇任务列表为空"];
        return;
    }

    NSInteger claimed = 0;
    for (id entry in tasks) {
        NSDictionary *node = KTDict(entry);
        if (!node) continue;
        if (!KTBool(node[@"done"]) || KTBool(node[@"hasRewarded"])) continue;

        NSDictionary *task = KTDict(node[@"task"]);
        NSString *taskId = KTString(task[@"taskId"]) ?: @"";
        if (taskId.length == 0) continue;
        if ([taskId isEqualToString:kAFKoiSkipTaskId]) continue;

        NSString *name = KTString(task[@"name"]) ?: taskId;
        NSDictionary *reward = KTDict(task[@"reward"]);
        NSInteger amount = KTInteger(reward[@"amount"]);
        NSString *itemId = KTString(reward[@"itemId"]) ?: @"";

        if ([self callOperation:@"com.alipay.omegakoi.town.v2.task.triggerTaskReward"
                    jsonRequest:[AFOmegakoiTownRpcCall triggerTaskRewardWithTaskId:taskId]]) {
            claimed += 1;
            [self addLog:@"小镇任务🌇[%@]#%ld[%@]", name, (long)amount, AFKoiRewardName(itemId)];
        }
    }

    if (claimed == 0) {
        [self addLog:@"小镇没有可领取的任务奖励"];
    }
}

#pragma mark 签到

- (void)stepSignIn {
    if (![self.config boolForKey:@"autoSignIn"]) return;

    AFDailyLedger *ledger = [AFDailyLedger sharedLedger];
    if (![ledger shouldRunTodayForKey:@"koi.signIn"]) {
        [self addLog:@"小镇今日已签到"];
        return;
    }

    NSDictionary *status = [self callOperation:@"com.alipay.omegakoi.town.v2.signIn.getSignInStatus"
                                   jsonRequest:[AFOmegakoiTownRpcCall getSignInStatus]];
    if (!status) return;

    if (KTBool(KTPath(status, @"result.signed"))) {
        [self addLog:@"小镇今日已签到"];
        [ledger markDoneTodayForKey:@"koi.signIn"];
        return;
    }

    NSDictionary *reply = [self callOperation:@"com.alipay.omegakoi.town.v2.signIn.signIn"
                                  jsonRequest:[AFOmegakoiTownRpcCall signIn]];
    if (!reply) return;

    NSArray *diffItems = KTArray(KTPath(reply, @"result.diffItems"));
    NSDictionary *first = diffItems.count ? KTDict(diffItems.firstObject) : nil;
    NSInteger amount = KTInteger(first[@"amount"]);
    NSString *itemId = KTString(first[@"itemId"]) ?: @"";
    [self addLog:@"小镇签到[%@]#%ld", AFKoiRewardName(itemId), (long)amount];
    [ledger markDoneTodayForKey:@"koi.signIn"];
}

#pragma mark 收取房屋产出

- (void)stepHouses {
    if (![self.config boolForKey:@"autoCollect"]) return;

    NSDictionary *root = [self callOperation:@"com.alipay.omegakoi.town.v2.house.product"
                                 jsonRequest:[AFOmegakoiTownRpcCall houseProduct]];
    if (!root) return;

    NSArray *houses = KTArray(KTPath(root, @"result.userHouses"));
    if (houses.count == 0) {
        [self addLog:@"小镇没有可收取的房屋"];
        return;
    }

    NSInteger collected = 0;
    for (id entry in houses) {
        NSDictionary *house = KTDict(entry);
        if (!house) continue;

        NSArray *pending = KTArray(KTPath(house, @"extraInfo.toBeCollected"));
        if (pending.count == 0) continue;

        double amount = KTDouble(KTDict(pending.firstObject)[@"amount"]);
        if (amount < kAFKoiHouseCollectThreshold) continue;

        NSString *houseId = KTString(house[@"houseId"]) ?: @"";
        long long houseRowId = KTLongLong(house[@"id"]);
        if (houseId.length == 0) continue;

        NSDictionary *reply = [self callOperation:@"com.alipay.omegakoi.town.v2.house.collect"
                                      jsonRequest:[AFOmegakoiTownRpcCall collectWithHouseId:houseId
                                                                                        anId:houseRowId]];
        if (!reply) continue;

        NSArray *rewards = KTArray(KTPath(reply, @"result.rewards"));
        NSString *itemId = rewards.count ? (KTString(KTDict(rewards.firstObject)[@"itemId"]) ?: @"") : @"";
        collected += 1;
        [self addLog:@"小镇收金🌇[%@]#%.2f%@", AFKoiHouseName(houseId), amount, AFKoiRewardName(itemId)];
    }

    if (collected == 0) {
        [self addLog:@"没有达到收取门槛的房屋产出"];
    }
}

#pragma mark Entry point

- (void)performRunWithCompletion:(AFRunCompletion)completion {
    [self stepTasks];
    [self stepSignIn];
    [self stepHouses];
    completion(AFRunOutcomeSuccess, @"小镇任务完成");
}

@end
