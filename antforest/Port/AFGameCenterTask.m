//
//  AFGameCenterTask.m
//  AntForestPort
//

#import "AFGameCenterTask.h"
#import "AFRpc.h"
#import "Rpc/AFGameCenterRpcCall.h"

/// The sign-in result is only treated as success when the toast says so and does
/// not advertise a failure. Upstream checks the same three things.
static NSString *const kAFGameCenterToastSuccess = @"SUCCESS";
static NSString *const kAFGameCenterFailureWord = @"失败";

#pragma mark - Tolerant JSON accessors

static NSDictionary *GCDict(id value) {
    return [value isKindOfClass:[NSDictionary class]] ? (NSDictionary *)value : nil;
}

static NSArray *GCArray(id value) {
    return [value isKindOfClass:[NSArray class]] ? (NSArray *)value : nil;
}

static NSString *GCString(id value) {
    if ([value isKindOfClass:[NSString class]]) return (NSString *)value;
    if ([value isKindOfClass:[NSNumber class]]) return [(NSNumber *)value stringValue];
    return nil;
}

static NSInteger GCInteger(id value) {
    if ([value isKindOfClass:[NSNumber class]]) return [(NSNumber *)value integerValue];
    if ([value isKindOfClass:[NSString class]]) return [(NSString *)value integerValue];
    return 0;
}

static BOOL GCBool(id value) {
    if ([value isKindOfClass:[NSNumber class]]) return [(NSNumber *)value boolValue];
    if ([value isKindOfClass:[NSString class]]) {
        NSString *s = [(NSString *)value lowercaseString];
        return [s isEqualToString:@"true"] || [s isEqualToString:@"1"];
    }
    return NO;
}

static id GCPath(id root, NSString *path) {
    id node = root;
    for (NSString *component in [path componentsSeparatedByString:@"."]) {
        NSDictionary *dict = GCDict(node);
        if (!dict) return nil;
        node = dict[component];
        if (node == (id)[NSNull null]) return nil;
    }
    return node;
}

@interface AFGameCenterTask ()
@end

@implementation AFGameCenterTask

+ (instancetype)task {
    static AFGameCenterTask *task = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        task = [[AFGameCenterTask alloc] init];
    });
    return task;
}

- (instancetype)init {
    self = [super initWithIdentifier:@"gameCenter"
                               title:@"游戏中心"
                             summary:@"游戏中心每日签到与乐豆一键领取"];
    if (self) {
        [self declareField:[AFField boolField:@"autoSignIn"
                                        title:@"自动签到"
                                       detail:@"每日在游戏中心签到领乐豆"
                                          def:YES]];
        [self declareField:[AFField boolField:@"autoPointBall"
                                        title:@"自动领乐豆"
                                       detail:@"有待领取乐豆时一键领取"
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

#pragma mark 签到

- (void)stepSignIn {
    if (![self.config boolForKey:@"autoSignIn"]) return;

    AFDailyLedger *ledger = [AFDailyLedger sharedLedger];
    if (![ledger shouldRunTodayForKey:@"gameCenter.signIn"]) {
        [self addLog:@"游戏中心今日已处理签到"];
        return;
    }

    NSDictionary *root = [self callOperation:@"com.alipay.gamecenteruprod.biz.rpc.v3.querySignInBall"
                                 jsonRequest:[AFGameCenterRpcCall querySignInBall]];
    if (!root) {
        [self addLog:@"游戏中心🎮[签到查询失败]"];
        return;
    }

    NSDictionary *data = GCDict(root[@"data"]);
    if (!data || data.count == 0) {
        [self addLog:@"游戏中心🎮[签到状态为空，跳过签到]"];
        [ledger markDoneTodayForKey:@"gameCenter.signIn"];
        return;
    }

    NSDictionary *signModule = GCDict(data[@"signInBallModule"]);
    if (!signModule) {
        [self addLog:@"游戏中心🎮[暂无签到模块]"];
        [ledger markDoneTodayForKey:@"gameCenter.signIn"];
        return;
    }
    if (GCBool(signModule[@"signInStatus"])) {
        [self addLog:@"游戏中心🎮[今日已签到]"];
        [ledger markDoneTodayForKey:@"gameCenter.signIn"];
        return;
    }

    NSDictionary *sign = [self callOperation:@"com.alipay.gamecenteruprod.biz.rpc.continueSignIn"
                                 jsonRequest:[AFGameCenterRpcCall continueSignIn]];
    if (!sign) {
        [self addLog:@"游戏中心🎮[签到失败]"];
        return;
    }

    NSDictionary *signData = GCDict(sign[@"data"]);
    NSDictionary *toast = signData ? GCDict(signData[@"autoSignInToastModule"]) : nil;
    NSString *title = GCString(toast[@"title"]) ?: @"";
    NSString *desc = GCString(toast[@"desc"]) ?: @"";
    NSString *type = GCString(toast[@"type"]) ?: @"";

    BOOL toastSuccess = [type caseInsensitiveCompare:kAFGameCenterToastSuccess] == NSOrderedSame &&
                        ![title containsString:kAFGameCenterFailureWord] &&
                        ![desc containsString:kAFGameCenterFailureWord];

    if (toastSuccess) {
        NSMutableString *line = [NSMutableString stringWithString:@"游戏中心🎮[每日签到成功]"];
        if (title.length) [line appendFormat:@"#%@", title];
        if (desc.length) [line appendFormat:@"#%@", desc];
        [self addLog:@"%@", line];
        [ledger markDoneTodayForKey:@"gameCenter.signIn"];
        return;
    }

    if (title.length == 0 && desc.length == 0) {
        [self addLog:@"游戏中心🎮[签到失败]#返回未包含签到提示]"];
    } else {
        [self addLog:@"游戏中心🎮[签到失败]#%@ %@", title, desc];
    }
}

#pragma mark 乐豆

- (void)stepPointBall {
    if (![self.config boolForKey:@"autoPointBall"]) return;

    NSDictionary *root = [self callOperation:@"com.alipay.gamecenteruprod.biz.rpc.v3.queryPointBallList"
                                 jsonRequest:[AFGameCenterRpcCall queryPointBallList]];
    if (!root) {
        [self addLog:@"游戏中心🎮[查询待收乐豆失败]"];
        return;
    }

    NSArray *list = GCArray(GCDict(root[@"data"])[@"pointBallList"]);
    if (list.count == 0) {
        [self addLog:@"游戏中心🎮[暂无可领取乐豆]"];
        return;
    }

    NSDictionary *batch = [self callOperation:@"com.alipay.gamecenteruprod.biz.rpc.v3.batchReceivePointBall"
                                  jsonRequest:[AFGameCenterRpcCall batchReceivePointBall]];
    if (!batch) {
        [self addLog:@"游戏中心🎮[一键领取乐豆失败]"];
        return;
    }

    NSDictionary *batchData = GCDict(batch[@"data"]);
    NSInteger receiveAmount = GCInteger(batchData[@"receiveAmount"]);
    NSInteger totalAmount = batchData ? GCInteger(batchData[@"totalAmount"]) : receiveAmount;

    if (receiveAmount > 0) {
        [self addLog:@"游戏中心🎮[一键领取乐豆成功]#本次领取%ld | 当前累计%ld玩乐豆",
               (long)receiveAmount, (long)totalAmount];
    } else {
        [self addLog:@"游戏中心🎮[暂无可领取乐豆]"];
    }
}

#pragma mark Entry point

- (void)performRunWithCompletion:(AFRunCompletion)completion {
    [self stepSignIn];
    [self stepPointBall];
    completion(AFRunOutcomeSuccess, @"游戏中心完成");
}

@end
