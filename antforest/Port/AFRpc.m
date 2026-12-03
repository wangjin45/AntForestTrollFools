//
//  AFRpc.m
//  AntForestPort
//

#import "AFRpc.h"
#import "AntForestManager.h"

NSString *const AFRpcErrorDomain = @"AFRpcErrorDomain";

#pragma mark - Scenes

NSString *const AFSceneForest     = @"forest";
NSString *const AFSceneFarm       = @"farm";
NSString *const AFSceneManor      = @"manor";
NSString *const AFSceneOcean      = @"ocean";
NSString *const AFSceneLottery    = @"lottery";
NSString *const AFSceneMonopoly   = @"monopoly";
NSString *const AFSceneAIFish     = @"aifish";
NSString *const AFSceneGoldenBean = @"goldenbean";

@interface AFRpcScene ()
@property (nonatomic, copy, readwrite) NSString *key;
@property (nonatomic, copy, readwrite) NSString *displayName;
@property (nonatomic, copy, readwrite) NSString *canonicalURL;
@property (nonatomic, copy, readwrite) NSArray<NSString *> *urlMatchers;
/// Private factory: the public header only exposes lookup by key.
+ (instancetype)sceneWithKey:(NSString *)key
                 displayName:(NSString *)displayName
                canonicalURL:(NSString *)canonicalURL
                 urlMatchers:(NSArray<NSString *> *)urlMatchers;
@end

@implementation AFRpcScene

+ (instancetype)sceneWithKey:(NSString *)key
                 displayName:(NSString *)displayName
                canonicalURL:(NSString *)canonicalURL
                 urlMatchers:(NSArray<NSString *> *)urlMatchers {
    AFRpcScene *scene = [[AFRpcScene alloc] init];
    scene.key = key ?: @"";
    scene.displayName = displayName ?: key ?: @"";
    scene.canonicalURL = canonicalURL ?: @"";
    scene.urlMatchers = urlMatchers ?: @[];
    return scene;
}

+ (NSArray<AFRpcScene *> *)knownScenes {
    static NSArray<AFRpcScene *> *scenes = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        scenes = @[
            [AFRpcScene sceneWithKey:AFSceneForest
                         displayName:@"蚂蚁森林首页"
                        canonicalURL:@"https://render.alipay.com/p/yuyan/180020010001247580/home.html"
                         urlMatchers:@[@"180020010001247580"]],
            [AFRpcScene sceneWithKey:AFSceneFarm
                         displayName:@"芭芭农场"
                        canonicalURL:@"https://render.alipay.com/p/yuyan/180020010001263018/game.html?caprMode=sync"
                         urlMatchers:@[@"180020010001263018"]],
            [AFRpcScene sceneWithKey:AFSceneManor
                         displayName:@"蚂蚁庄园"
                        canonicalURL:@"https://66666674.h5app.alipay.com/www/index.html"
                         urlMatchers:@[@"66666674"]],
            [AFRpcScene sceneWithKey:AFSceneOcean
                         displayName:@"神奇海洋"
                        canonicalURL:@"https://2021003115672468.h5app.alipay.com/www/index.html?source=ANT_FOREST&showTaskPanel=yes"
                         urlMatchers:@[@"2021003115672468"]],
            [AFRpcScene sceneWithKey:AFSceneLottery
                         displayName:@"森林抽奖机"
                        canonicalURL:@"https://render.alipay.com/p/yuyan/180020010001279274/lotteryMachine.html?caprMode=sync"
                         urlMatchers:@[@"180020010001279274"]],
            [AFRpcScene sceneWithKey:AFSceneMonopoly
                         displayName:@"保护地"
                        canonicalURL:@"https://render.alipay.com/p/yuyan/180020010001293606/index.html?caprMode=sync"
                         urlMatchers:@[@"180020010001293606"]],
            [AFRpcScene sceneWithKey:AFSceneAIFish
                         displayName:@"AI 摸鱼"
                        canonicalURL:@"https://render.alipay.com/p/yuyan/180020010001290531/index.html?caprMode=sync&source=ANT_OCEAN"
                         urlMatchers:@[@"180020010001290531"]],
            [AFRpcScene sceneWithKey:AFSceneGoldenBean
                         displayName:@"金豆页面"
                        canonicalURL:@"https://render.alipay.com/p/yuyan/180020010001291350/index.html"
                         urlMatchers:@[@"180020010001291350", @"180020010001263018"]],
        ];
    });
    return scenes;
}

+ (nullable instancetype)sceneWithKey:(NSString *)key {
    if (![key isKindOfClass:[NSString class]] || key.length == 0) return nil;
    for (AFRpcScene *scene in [AFRpcScene knownScenes]) {
        if ([scene.key isEqualToString:key]) return scene;
    }
    return nil;
}

/// Map a `sceneCode` (the authoritative business marker carried inside the
/// request body) onto a scene. Order matters: check the narrower markers first.
static AFRpcScene *AFRpcSceneForSceneCode(NSString *code) {
    if (![code isKindOfClass:[NSString class]] || code.length == 0) return nil;
    NSString *upper = [code uppercaseString];

    if ([upper containsString:@"AIFISH"]) return [AFRpcScene sceneWithKey:AFSceneAIFish];
    if ([upper containsString:@"DRAW"] || [upper containsString:@"LOTTERY"] ||
        [upper containsString:@"VITALITY_EXCHANGE"]) {
        return [AFRpcScene sceneWithKey:AFSceneLottery];
    }
    if ([upper containsString:@"ANTOCEAN"] || [upper containsString:@"OCEAN"]) {
        return [AFRpcScene sceneWithKey:AFSceneOcean];
    }
    if ([upper containsString:@"MONOPOLY"] || [upper containsString:@"HSDWY"] ||
        [upper containsString:@"PROTECTECOLOGY"]) {
        return [AFRpcScene sceneWithKey:AFSceneMonopoly];
    }
    if ([upper containsString:@"GOLDEN_BEAN"] || [upper containsString:@"GOLDENBEAN"]) {
        return [AFRpcScene sceneWithKey:AFSceneGoldenBean];
    }
    if ([upper containsString:@"ANTFARM"] || [upper containsString:@"BABA_FARM"] ||
        [upper containsString:@"ORCHARD"] || [upper containsString:@"MANOR"] ||
        [upper containsString:@"ANTFARM_FOOD"]) {
        return [AFRpcScene sceneWithKey:AFSceneFarm];
    }
    if ([upper containsString:@"ANTFOREST"] || [upper containsString:@"ANT_FOREST"]) {
        return [AFRpcScene sceneWithKey:AFSceneForest];
    }
    return nil;
}

/// Best-effort scene for an operation name, used when the body carries no
/// recognisable `sceneCode`. Substring based on purpose: these prefixes are
/// stable app ids, and a wrong answer here only costs a cross-scene attempt,
/// not a wrong request.
static AFRpcScene *AFRpcSceneForOperationName(NSString *operationType) {
    if (operationType.length == 0) return nil;
    NSString *lower = [operationType lowercaseString];

    // Businesses with their own H5 entry that this port has no URL for. They must
    // be answered *before* the keyword scan below, because their own operation
    // names contain words that belong to other scenes: `insmarketingbff.lottery.
    // queryAvailableNum` matched `lottery` and was routed to the forest lottery
    // machine, which has nothing to do with it (2026-12-03 15:15 log).
    //
    // Returning nil is deliberate: the transport then fails immediately and says
    // which page is missing, instead of spending the timeout in a page that cannot
    // answer. When a canonical URL for one of these is known, add it as a scene
    // and remove the prefix here.
    if ([lower containsString:@"insmarketingbff"] ||
        [lower containsString:@"insgiftbff"] ||
        [lower containsString:@"zmmemberop"] ||
        [lower containsString:@"gamecenter"] ||
        [lower containsString:@"antdodo"] ||
        [lower containsString:@"antbookpromo"] ||
        [lower containsString:@"antstall"] ||
        [lower containsString:@"omegakoi"] ||
        [lower containsString:@"antlion"]) {
        return nil;
    }

    if ([lower containsString:@"aifish"]) return [AFRpcScene sceneWithKey:AFSceneAIFish];
    if ([lower containsString:@"antocean"] || [lower containsString:@"ocean"]) {
        return [AFRpcScene sceneWithKey:AFSceneOcean];
    }
    if ([lower containsString:@"monopoly"] || [lower containsString:@"hsdwy"]) {
        return [AFRpcScene sceneWithKey:AFSceneMonopoly];
    }
    if ([lower containsString:@"goldenbean"]) return [AFRpcScene sceneWithKey:AFSceneGoldenBean];
    if ([lower containsString:@"antfarm"] || [lower containsString:@"orchard"] ||
        [lower containsString:@"babafarm"] || [lower containsString:@"farm"]) {
        return [AFRpcScene sceneWithKey:AFSceneFarm];
    }
    if ([lower containsString:@"omanor"] || [lower containsString:@"manor"]) {
        return [AFRpcScene sceneWithKey:AFSceneManor];
    }
    if ([lower containsString:@"lottery"] || [lower containsString:@"exchangevitality"]) {
        return [AFRpcScene sceneWithKey:AFSceneLottery];
    }
    // Only operations that genuinely live on the forest home page default there.
    //
    // The upstream plugin can send everything to the forest home because it talks
    // to MTop directly. Here the request rides on one page's JS queue, and a page
    // that does not know the operation drops the message without a word. The
    // 2026-12-03 device log is the proof: `insmarketingbff.bean.querySignInProcess`
    // took the forest default and burned 8 s per attempt.
    if ([lower containsString:@"antforest"] ||
        [lower containsString:@"greenmatrix"] ||
        [lower containsString:@"antiep"]) {
        return [AFRpcScene sceneWithKey:AFSceneForest];
    }
    // Unknown: no page can carry it, so the transport fails immediately instead of
    // guessing. This is the honest answer, and it does not trip any breaker.
    return nil;
}

+ (nullable instancetype)sceneForOperation:(NSString *)operationType
                               requestData:(nullable NSArray *)requestData {
    NSString *code = nil;
    if ([requestData isKindOfClass:[NSArray class]]) {
        for (id entry in (NSArray *)requestData) {
            if (![entry isKindOfClass:[NSDictionary class]]) continue;
            id value = ((NSDictionary *)entry)[@"sceneCode"];
            if ([value isKindOfClass:[NSString class]] && [(NSString *)value length]) {
                code = (NSString *)value;
                break;
            }
        }
    }
    AFRpcScene *scene = AFRpcSceneForSceneCode(code);
    if (scene) return scene;
    return AFRpcSceneForOperationName(operationType);
}

- (NSString *)description {
    return [NSString stringWithFormat:@"<AFRpcScene %@ (%@)>", self.key, self.displayName];
}

@end


#pragma mark - Response envelope probing helpers

/// Return the first non-empty string among `keys` in `dict`.
static NSString *AFRpcFirstString(NSDictionary *dict, NSArray<NSString *> *keys) {
    for (NSString *key in keys) {
        id value = dict[key];
        if ([value isKindOfClass:[NSString class]] && [(NSString *)value length] > 0) {
            return (NSString *)value;
        }
        if ([value isKindOfClass:[NSNumber class]]) {
            return [(NSNumber *)value stringValue];
        }
    }
    return @"";
}

/// Interpret a loosely-typed truthiness value (`YES`, `1`, `"true"`, `"1"`).
static BOOL AFRpcTruthy(id value, BOOL defaultValue) {
    if (value == nil || value == (id)[NSNull null]) return defaultValue;
    if ([value isKindOfClass:[NSNumber class]]) return [(NSNumber *)value boolValue];
    if ([value isKindOfClass:[NSString class]]) {
        NSString *s = [(NSString *)value lowercaseString];
        if ([s isEqualToString:@"true"] || [s isEqualToString:@"1"] ||
            [s isEqualToString:@"yes"] || [s isEqualToString:@"success"]) {
            return YES;
        }
        if ([s isEqualToString:@"false"] || [s isEqualToString:@"0"] ||
            [s isEqualToString:@"no"] || [s isEqualToString:@"fail"]) {
            return NO;
        }
    }
    return defaultValue;
}

/// Business codes that MTop uses for "you already did this / quota exhausted".
/// Task loops want to stop rather than retry against these.
static BOOL AFRpcCodeIsSoftFailure(NSString *code, NSString *message) {
    static NSSet<NSString *> *softCodes = nil;
    static NSArray<NSString *> *softMarkers = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        softCodes = [NSSet setWithArray:@[
            @"100",   // generic "already done" style result
            @"1000",
            @"2001",
            @"40004", // rate limited
            @"6001",  // logic rejected
        ]];
        softMarkers = @[
            @"次数已用完", @"已达上限", @"已领取", @"已签到", @"已经领取",
            @"今日已完成", @"已参与", @"已捐", @"无剩余", @"已完成",
        ];
    });
    if (code.length && [softCodes containsObject:code]) return YES;

    for (NSString *marker in softMarkers) {
        if ([message rangeOfString:marker].location != NSNotFound) return YES;
    }
    return NO;
}

#pragma mark - AFRpcResponse

@interface AFRpcResponse ()
@property (nonatomic, copy, readwrite) NSDictionary *raw;
@property (nonatomic, assign, readwrite) BOOL success;
@property (nonatomic, copy, readwrite) NSString *resultCode;
@property (nonatomic, copy, readwrite) NSString *message;
@property (nonatomic, strong, readwrite, nullable) id data;
@property (nonatomic, assign, readwrite) BOOL isSoftFailure;
@end

@implementation AFRpcResponse

+ (nullable instancetype)responseWithRaw:(nullable id)raw {
    if (![raw isKindOfClass:[NSDictionary class]]) return nil;

    NSDictionary *dict = (NSDictionary *)raw;
    AFRpcResponse *response = [[AFRpcResponse alloc] init];
    response.raw = dict;

    // Alipay nests the MTop reply under `result` on some container versions and
    // returns it flat on others; normalise once here.
    NSDictionary *node = dict;
    id nested = dict[@"result"];
    if ([nested isKindOfClass:[NSDictionary class]]) {
        node = (NSDictionary *)nested;
    }
    if (node == dict) {
        id nestedData = dict[@"data"];
        if ([nestedData isKindOfClass:[NSDictionary class]] &&
            (((NSDictionary *)nestedData)[@"success"] || ((NSDictionary *)nestedData)[@"resultCode"])) {
            // leave as-is, `data` will be unwrapped below
        }
    }

    NSString *code = AFRpcFirstString(node, @[@"resultCode", @"code", @"result_code"]);
    if (!code.length) code = AFRpcFirstString(dict, @[@"resultCode", @"code", @"result_code"]);

    NSString *message = AFRpcFirstString(node, @[@"memo", @"errorMsg", @"errorMessage", @"msg", @"tips", @"message"]);
    if (!message.length) {
        message = AFRpcFirstString(dict, @[@"memo", @"errorMsg", @"errorMessage", @"msg", @"tips", @"message"]);
    }

    // Success is reported inconsistently; prefer an explicit flag, then a
    // success-ish code, then "no error at all".
    BOOL success;
    id successFlag = node[@"success"];
    if (successFlag == nil) successFlag = dict[@"success"];
    if (successFlag != nil) {
        success = AFRpcTruthy(successFlag, NO);
    } else if (code.length) {
        success = [code isEqualToString:@"100"] || [code isEqualToString:@"0"] ||
                  [code isEqualToString:@"200"] || [code isEqualToString:@"1000"];
    } else {
        success = (node[@"error"] == nil && node[@"errorCode"] == nil);
    }

    id payload = node[@"data"];
    if (payload == nil || payload == (id)[NSNull null]) payload = dict[@"data"];
    if (payload == (id)[NSNull null]) payload = nil;

    response.resultCode = code ?: @"";
    response.message = message ?: @"";
    response.success = success;
    response.data = payload;
    response.isSoftFailure = AFRpcCodeIsSoftFailure(response.resultCode, response.message);
    return response;
}

- (nullable NSDictionary *)dataDictionary {
    id payload = self.data;
    if ([payload isKindOfClass:[NSDictionary class]]) return (NSDictionary *)payload;
    if ([payload isKindOfClass:[NSArray class]]) {
        for (id item in (NSArray *)payload) {
            if ([item isKindOfClass:[NSDictionary class]]) return (NSDictionary *)item;
        }
    }
    return nil;
}

- (nullable NSArray *)dataArray {
    id payload = self.data;
    if ([payload isKindOfClass:[NSArray class]]) return (NSArray *)payload;
    if ([payload isKindOfClass:[NSDictionary class]]) return @[(NSDictionary *)payload];
    return nil;
}

- (NSString *)description {
    return [NSString stringWithFormat:@"<AFRpcResponse success=%d code=%@ msg=%@>",
            self.success, self.resultCode, self.message];
}

@end

#pragma mark - Native dispatch protocol

/// Subset of `RVKJsBridge` we depend on. Declaring it locally keeps us honest
/// about not using any other Alipay internal API by accident.
@protocol AFRpcNativeDispatch <NSObject>
- (void)callHandler:(id)handlerName data:(id)data responseCallback:(id)callback;
@end

/// The legacy JS-queue entry the upstream plugin uses. Needed as the fallback
/// when `callHandler:` is unavailable on the running Alipay build.
@protocol AFRpcLegacyFlush <NSObject>
- (void)_doFlushMessageQueue:(id)message url:(id)url;
@end

#pragma mark - AFRpc

@interface AFRpc ()
@property (nonatomic, strong) dispatch_queue_t throttleQueue;
@property (nonatomic, strong) id explicitBridge;
@property (nonatomic, copy, nullable) NSString *explicitURL;
@property (nonatomic, assign) NSTimeInterval lastDispatchTime;
@property (nonatomic, assign) NSUInteger callbackCounter;
@property (atomic, assign) BOOL cancelled;
/// Send through the JS message queue instead of `callHandler:`.
@property (atomic, assign) BOOL preferLegacyTransport;
/// Fallback calls waiting on a reply, keyed by callback id.
@property (nonatomic, strong) NSMutableDictionary<NSString *, AFRpcCompletion> *pendingCallbacks;

@property (atomic, assign, readwrite) NSUInteger respondedCallCount;
@property (atomic, assign, readwrite) NSUInteger transportFailureCount;
@property (atomic, assign, readwrite) NSUInteger blockedCallCount;
@property (atomic, assign, readwrite) NSUInteger unroutableCallCount;
@property (atomic, copy, readwrite, nullable) NSString *lastTransportError;
@property (atomic, copy, readwrite, nullable) NSString *lastUsedRoute;

/// Consecutive transport failures with no reply in between, **per scene**.
///
/// This used to be a single counter. One operation that no open page could answer
/// then froze every other module for a minute, because the breaker is consulted
/// before a request is even dispatched. The device log of 2026-12-03 shows exactly
/// that: an insurance RPC (`insmarketingbff.bean.querySignInProcess`) aimed at the
/// forest home page timed out once, and every module behind it -- game center, town,
/// ocean, dodo, orchard, sign-in -- reported "通道刚连续失败，已暂停重试" without
/// having sent anything.
///
/// Keyed by scene key; the empty string is the bucket for requests whose scene
/// could not be determined.
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSNumber *> *sceneConsecutiveFailures;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSNumber *> *sceneCircuitOpenUntil;

/// Legacy JS-queue path, used when the bridge lacks native dispatch.
- (void)legacyCallOperation:(NSString *)operationType
                requestData:(nullable NSArray *)requestData
                      extra:(nullable NSDictionary *)extra
                      scene:(nullable NSString *)sceneKey
                 completion:(AFRpcCompletion)completion;
- (void)legacyCallOperation:(NSString *)operationType
                requestData:(nullable NSArray *)requestData
                      extra:(nullable NSDictionary *)extra
                      scene:(nullable NSString *)sceneKey
               attemptsLeft:(NSInteger)attemptsLeft
                 completion:(AFRpcCompletion)completion;
@end

@implementation AFRpc

+ (instancetype)sharedClient {
    static AFRpc *client = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        client = [[AFRpc alloc] init];
    });
    return client;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        // A dropped message never produces an error, only silence, so a long
        // timeout only buys a longer stall. 8 s is comfortably above the worst
        // observed reply time on a live page and far below the old 20 s.
        _defaultTimeout = 8.0;
        _maxRetries = 1;
        _minimumInterval = 0.25;
        _retryOnSoftFailure = NO;
        _throttleQueue = dispatch_queue_create("com.antforestport.rpc.throttle", DISPATCH_QUEUE_SERIAL);
        _lastDispatchTime = 0;
        _callbackCounter = 0;
        _cancelled = NO;
        _pendingCallbacks = [NSMutableDictionary dictionary];
        _allowsLegacyFlushFallback = YES;
        // Off. On iOS the bridge is a per-page JS queue: a page that does not know
        // the operation drops the message and the caller waits out the full
        // timeout for nothing. The device log shows every cross-scene attempt
        // timing out (`goldenbean.index` 5.0 s, `insmarketingbff` 8.0 s) and none
        // succeeding, so this only ever cost time and poisoned the breaker.
        _allowsCrossSceneFallback = NO;
        _preferLegacyTransport = YES;
        _respondedCallCount = 0;
        _transportFailureCount = 0;
        _blockedCallCount = 0;
        _unroutableCallCount = 0;
        _sceneConsecutiveFailures = [NSMutableDictionary dictionary];
        _sceneCircuitOpenUntil = [NSMutableDictionary dictionary];
    }
    return self;
}

- (void)setBridge:(nullable id)bridge url:(nullable NSString *)url {
    self.explicitBridge = bridge;
    self.explicitURL = [url copy];
}

// Bridges are weak on the plugin side, so a page that closed silently leaves a
// dangling reference behind. Reusing it is what produced the 20 s black-hole
// timeouts: `_doFlushMessageQueue:` accepted the message and dropped it. This
// remembers the last live bridge for *diagnostics only*; it is never used to
// dispatch.
static __weak id AFLastLiveBridge = nil;

#pragma mark Bridge resolution

/// Every bridge the plugin currently knows about, de-duplicated.
- (NSArray<id> *)candidateBridges {
    NSMutableArray<id> *candidates = [NSMutableArray array];
    AntForestManager *manager = [AntForestManager sharedInstance];
    if (!manager) {
        if (self.explicitBridge) [candidates addObject:self.explicitBridge];
        return candidates;
    }
    for (id bridge in @[manager.jsBridge ?: [NSNull null],
                        manager.rewardTaskBridge ?: [NSNull null],
                        manager.farmBridge ?: [NSNull null],
                        manager.oceanBridge ?: [NSNull null],
                        manager.aiFishBridge ?: [NSNull null],
                        manager.monopolyBridge ?: [NSNull null],
                        manager.lotteryBridge ?: [NSNull null],
                        manager.manorBridge ?: [NSNull null]]) {
        if (bridge == [NSNull null]) continue;
        if (![candidates containsObject:bridge]) [candidates addObject:bridge];
    }
    return candidates;
}

/// Page URL currently backing a bridge, or nil when the page is gone.
- (nullable NSString *)pageURLForBridge:(id)bridge {
    if (!bridge) return nil;
    AntForestManager *manager = [AntForestManager sharedInstance];
    if (!manager || ![manager respondsToSelector:@selector(effectiveUrlForBridge:)]) return nil;
    NSString *url = nil;
    @try {
        url = [manager effectiveUrlForBridge:bridge];
    } @catch (NSException *exception) {
        url = nil;
    }
    return url.length ? url : nil;
}

/// Strict lookup: only a live page whose URL matches the scene counts.
/// A `nil` scene means "any live page".
- (nullable id)bridgeMatchingScene:(nullable AFRpcScene *)wanted url:(NSString **)urlOut {
    if (urlOut) *urlOut = nil;
    for (id bridge in [self candidateBridges]) {
        NSString *pageURL = [self pageURLForBridge:bridge];
        if (!pageURL.length) continue;      // page closed: never dispatch through it
        if (!wanted) {
            AFLastLiveBridge = bridge;
            if (urlOut) *urlOut = pageURL;
            return bridge;
        }
        for (NSString *matcher in wanted.urlMatchers) {
            if (matcher.length && [pageURL rangeOfString:matcher].location != NSNotFound) {
                AFLastLiveBridge = bridge;
                if (urlOut) *urlOut = pageURL;
                return bridge;
            }
        }
    }
    return nil;
}

- (nullable id)liveBridgeForScene:(nullable NSString *)sceneKey
                              url:(NSString *_Nullable *_Nullable)urlOut {
    if (urlOut) *urlOut = nil;

    if (self.explicitBridge) {
        NSString *explicitPageURL = [self pageURLForBridge:self.explicitBridge];
        if (explicitPageURL.length || self.explicitURL.length) {
            if (urlOut) *urlOut = self.explicitURL.length ? self.explicitURL : explicitPageURL;
            return self.explicitBridge;
        }
        return nil;
    }

    AFRpcScene *wanted = [AFRpcScene sceneWithKey:sceneKey ?: @""];
    // A request that cannot be placed on a page has nowhere to go. Falling back
    // to "whatever page happens to be open" is how an insurance RPC
    // (`insmarketingbff.bean.querySignInProcess`) ended up in the forest home's
    // queue on 2026-12-03 and timed out for 8 s, taking the whole sweep with it.
    if (!wanted) return nil;
    NSString *matchedURL = nil;
    id exact = [self bridgeMatchingScene:wanted url:&matchedURL];
    if (exact) {
        if (urlOut) *urlOut = matchedURL;
        return exact;
    }

    // The scene is not open. Sending through an unrelated page usually just
    // disappears, so this is opt-in, logged once, and never silent.
    if (!self.allowsCrossSceneFallback) return nil;
    NSString *anyURL = nil;
    id anyBridge = [self bridgeMatchingScene:nil url:&anyURL];
    if (!anyBridge) return nil;

    static NSMutableSet<NSString *> *warnedScenes = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        warnedScenes = [NSMutableSet set];
    });
    @synchronized (warnedScenes) {
        if (![warnedScenes containsObject:wanted.key]) {
            [warnedScenes addObject:wanted.key];
            NSLog(@"[AFRpc] scene '%@' (%@) is not open; trying the current page instead: %@",
                  wanted.key, wanted.displayName, anyURL);
        }
    }
    if (urlOut) *urlOut = anyURL;
    return anyBridge;
}

- (nullable id)resolveBridge {
    // Diagnostics only ("is any page open at all"). Dispatching goes through
    // `liveBridgeForScene:`, which refuses to use a page it cannot place the
    // request on.
    return [self bridgeMatchingScene:nil url:NULL];
}

- (BOOL)sceneIsOpen:(nullable NSString *)sceneKey {
    AFRpcScene *scene = [AFRpcScene sceneWithKey:sceneKey ?: @""];
    return [self bridgeMatchingScene:scene url:NULL] != nil;
}

/// `YES` when the page URL belongs to the scene. Used to decide whether a
/// request is riding on its own page or on the cross-scene fallback, which gets a
/// shorter timeout because it is the likely-to-fail case.
- (BOOL)pageURL:(nullable NSString *)url matchesScene:(nullable NSString *)sceneKey {
    AFRpcScene *scene = [AFRpcScene sceneWithKey:sceneKey ?: @""];
    if (!scene) return YES;
    if (!url.length) return NO;
    for (NSString *matcher in scene.urlMatchers) {
        if (matcher.length && [url rangeOfString:matcher].location != NSNotFound) return YES;
    }
    return NO;
}

- (NSString *)sceneReport {
    NSMutableString *report = [NSMutableString string];
    NSArray<id> *candidates = [self candidateBridges];
    [report appendFormat:@"bridges=%lu", (unsigned long)candidates.count];
    for (AFRpcScene *scene in [AFRpcScene knownScenes]) {
        NSString *url = nil;
        id bridge = [self bridgeMatchingScene:scene url:&url];
        if (bridge) {
            [report appendFormat:@"\n    %@ %@ <- %@",
                                  scene.key, scene.displayName, NSStringFromClass([bridge class])];
        } else {
            [report appendFormat:@"\n    %@ %@ -- closed", scene.key, scene.displayName];
        }
    }
    NSString *current = AFLastLiveBridge ? [self pageURLForBridge:AFLastLiveBridge] : nil;
    if (current.length) [report appendFormat:@"\n    current page: %@", current];
    return report;
}

- (BOOL)hasNativeDispatch {
    id bridge = [self liveBridgeForScene:nil url:NULL];
    return bridge && [bridge respondsToSelector:@selector(callHandler:data:responseCallback:)];
}

#pragma mark Envelope construction

- (NSDictionary *)requestEnvelopeForOperation:(NSString *)operationType
                                  requestData:(nullable NSArray *)requestData
                                        extra:(nullable NSDictionary *)extra {
    NSMutableDictionary *data = [NSMutableDictionary dictionary];

    // Headers first so a caller-supplied override can win.
    NSDictionary *defaultHeaders = @{
        @"source": @"chInfo_ch_appcenter__chsub_9patch",
        @"ags-source": @"chInfo_ch_appcenter__chsub_9patch",
    };
    data[@"headers"] = defaultHeaders;
    data[@"showError"] = @NO;
    data[@"showLoading"] = @NO;
    data[@"getResponse"] = @YES;

    if (extra) {
        for (id key in extra) {
            data[key] = extra[key];
        }
    }

    data[@"operationType"] = operationType;
    data[@"requestData"] = requestData ?: @[];

    return data;
}

- (NSString *)nextCallbackIdForOperation:(NSString *)operationType {
    self.callbackCounter += 1;
    long long millis = (long long)([[NSDate date] timeIntervalSince1970] * 1000.0);
    return [NSString stringWithFormat:@"afrpc_%lld.%lu", millis, (unsigned long)self.callbackCounter];
}

#pragma mark Throttling

/// Block until `minimumInterval` has elapsed since the previous dispatch.
/// Always called from `throttleQueue`, i.e. never on the main thread.
- (void)throttleIfNeededLocked {
    if (self.minimumInterval <= 0) return;
    NSTimeInterval now = [NSDate date].timeIntervalSince1970;
    NSTimeInterval delta = now - self.lastDispatchTime;
    if (self.lastDispatchTime > 0 && delta < self.minimumInterval) {
        NSTimeInterval sleepFor = self.minimumInterval - delta;
        [NSThread sleepForTimeInterval:sleepFor];
    }
    self.lastDispatchTime = [NSDate date].timeIntervalSince1970;
}

#pragma mark Failure bookkeeping

- (NSString *)breakerKeyForScene:(nullable NSString *)sceneKey {
    return sceneKey.length ? sceneKey : @"";
}

- (void)recordTransportFailure:(NSError *)error scene:(nullable NSString *)sceneKey {
    @synchronized (self) {
        self.transportFailureCount = self.transportFailureCount + 1;
        if (error.localizedDescription.length) {
            self.lastTransportError = error.localizedDescription;
        }

        // Three misses in a row without a single reply means this page is not
        // going to answer this sweep. Stop paying the timeout for it -- but only
        // for the scene that actually failed.
        NSString *key = [self breakerKeyForScene:sceneKey];
        NSUInteger next = [self.sceneConsecutiveFailures[key] unsignedIntegerValue] + 1;
        self.sceneConsecutiveFailures[key] = @(next);
        if (next >= 3) {
            NSTimeInterval now = [NSDate date].timeIntervalSince1970;
            NSTimeInterval openUntil = [self.sceneCircuitOpenUntil[key] doubleValue];
            if (openUntil < now) {
                self.sceneCircuitOpenUntil[key] = @(now + 60.0);
                NSLog(@"[AFRpc] 场景 %@ 连续 %lu 次无回包，暂停该场景 60 秒（%@）",
                      key.length ? key : @"(未知)",
                      (unsigned long)next,
                      self.lastTransportError ?: @"无回包");
            }
        }
    }
}

- (void)recordRespondedForScene:(nullable NSString *)sceneKey {
    @synchronized (self) {
        self.respondedCallCount = self.respondedCallCount + 1;
        // Only this scene recovered; the others keep their own history.
        self.sceneConsecutiveFailures[[self breakerKeyForScene:sceneKey]] = @0;
    }
}

/// `YES` while the breaker is open for `sceneKey`, i.e. a request would certainly
/// time out. Scenes are independent: a dead page must not silence a live one.
- (BOOL)circuitIsOpenForScene:(nullable NSString *)sceneKey {
    NSTimeInterval now = [NSDate date].timeIntervalSince1970;
    return [self.sceneCircuitOpenUntil[[self breakerKeyForScene:sceneKey]] doubleValue] > now;
}

- (NSError *)transportErrorWithCode:(AFRpcErrorCode)code message:(NSString *)message {
    return [NSError errorWithDomain:AFRpcErrorDomain
                               code:code
                           userInfo:@{NSLocalizedDescriptionKey: message ?: @"RPC transport failure"}];
}

#pragma mark Async call

- (void)callOperation:(NSString *)operationType
          requestData:(nullable NSArray *)requestData
                extra:(nullable NSDictionary *)extra
           completion:(AFRpcCompletion)completion {
    [self callOperation:operationType requestData:requestData extra:extra scene:nil completion:completion];
}

- (void)callOperation:(NSString *)operationType
          requestData:(nullable NSArray *)requestData
                extra:(nullable NSDictionary *)extra
                scene:(nullable NSString *)sceneKey
           completion:(AFRpcCompletion)completion {
    NSAssert(completion != nil, @"AFRpc requires a completion block");
    if (!completion) return;

    if (operationType.length == 0) {
        NSError *error = [self transportErrorWithCode:AFRpcErrorBadResponse message:@"empty operationType"];
        // Deliberately not recorded: nothing was dispatched, so this must not count
        // toward a breaker whose job is to measure dead pages.
        completion(nil, error);
        return;
    }

    // Which page has to carry this request. Everything downstream is keyed off
    // that answer: a message pushed into the wrong page is silently dropped.
    NSString *resolvedScene = sceneKey;
    if (resolvedScene.length == 0) {
        AFRpcScene *inferred = [AFRpcScene sceneForOperation:operationType requestData:requestData];
        resolvedScene = inferred.key;
    }

    // Resolved before the breaker is consulted, because the breaker is per scene.
    if ([self circuitIsOpenForScene:resolvedScene]) {
        // Not recorded as a failure: the breaker's own 60 s window decides when
        // to try again, and counting these would keep pushing it out.
        AFRpcScene *blockedScene = [AFRpcScene sceneWithKey:resolvedScene ?: @""];
        NSString *where = blockedScene.displayName.length ? blockedScene.displayName : (resolvedScene ?: @"当前");
        NSString *message = [NSString stringWithFormat:
                                @"「%@」通道刚连续失败，已暂停重试（最近错误：%@）",
                                where,
                                self.lastTransportError ?: @"无回包"];
        // Refused, not sent. Counted separately so the module report can say
        // "nothing got through" without feeding its own breaker.
        self.blockedCallCount = self.blockedCallCount + 1;
        completion(nil, [self transportErrorWithCode:AFRpcErrorCircuitOpen message:message]);
        return;
    }

    NSString *pageURL = nil;
    id bridge = [self liveBridgeForScene:resolvedScene url:&pageURL];
    if (!bridge) {
        AFRpcScene *requestedScene = [AFRpcScene sceneWithKey:resolvedScene ?: @""];
        NSString *sceneName = requestedScene.displayName;
        if (sceneName.length == 0) sceneName = resolvedScene.length ? resolvedScene : @"对应业务";
        NSString *message = [NSString stringWithFormat:
                                @"%@ 需要「%@」页面，但当前没有任何已打开的 H5 页面（打开对应页面后重试）",
                                operationType, sceneName];
        NSError *error = [self transportErrorWithCode:AFRpcErrorSceneNotOpen message:message];
        // Not a transport failure. A closed page is a routing answer, and there is
        // no timeout behind it -- counting these made a sweep over a dozen closed
        // modules look like a dead channel and opened the breaker on everything.
        // It is still "nothing happened", so it gets its own counter that the
        // module layer can read.
        self.unroutableCallCount = self.unroutableCallCount + 1;
        completion(nil, error);
        return;
    }

    self.lastUsedRoute = [NSString stringWithFormat:@"%@ %@ <- %@",
                                                    resolvedScene ?: @"any",
                                                    pageURL ?: @"?",
                                                    NSStringFromClass([bridge class])];

    BOOL hasNative = [bridge respondsToSelector:@selector(callHandler:data:responseCallback:)];
    BOOL hasFlush = [bridge respondsToSelector:@selector(_doFlushMessageQueue:url:)];

    // Prefer the JS message queue.
    //
    // On the device, `callHandler:@"rpc"` answers the responseCallback with the
    // bridge's own event object -- top-level keys `rpcEventCanceled` and `syncJsApis`
    // -- rather than the MTop payload. Every ported module then saw an envelope with
    // no business fields and reported "not opened"/"empty list" while returning
    // success. The upstream plugin never calls callHandler:; it only drives
    // `_doFlushMessageQueue:url:` with a `[{"handlerName":"rpc",...}]` message, which
    // is the path known to work in this app.
    if (hasFlush && self.preferLegacyTransport) {
        [self legacyCallOperation:operationType
                      requestData:requestData
                            extra:extra
                            scene:resolvedScene
                       completion:completion];
        return;
    }

    if (!hasNative) {
        // No native dispatch on this Alipay build; use the JS queue as before.
        if (self.allowsLegacyFlushFallback && hasFlush) {
            [self legacyCallOperation:operationType
                          requestData:requestData
                                extra:extra
                                scene:resolvedScene
                           completion:completion];
            return;
        }
        NSError *error = [self transportErrorWithCode:AFRpcErrorNoNativeDispatch
                                              message:@"bridge does not support callHandler:data:responseCallback:"];
        // Capability mismatch, not a timeout: nothing was sent.
        completion(nil, error);
        return;
    }

    // `attemptsLeft` is mutated from inside the completion block, so it must be
    // __block; a plain local would be captured const and fail to compile.
    __block NSInteger attemptsLeft = MAX((NSInteger)0, self.maxRetries) + 1;
    NSTimeInterval timeout = self.defaultTimeout > 0 ? self.defaultTimeout : 8.0;
    NSString *callbackId = [self nextCallbackIdForOperation:operationType];
    NSDictionary *envelope = [self requestEnvelopeForOperation:operationType
                                                   requestData:requestData
                                                         extra:extra];

    __weak typeof(self) weakSelf = self;
    __block BOOL finished = NO;

    void (^finish)(AFRpcResponse *_Nullable, NSError *_Nullable) =
        ^(AFRpcResponse *_Nullable response, NSError *_Nullable error) {
            if (finished) return;
            finished = YES;

            if (response) {
                [weakSelf recordRespondedForScene:resolvedScene];
            } else {
                [weakSelf recordTransportFailure:error scene:resolvedScene];
            }

            BOOL retry = (response == nil);
            if (response && !response.success && weakSelf.retryOnSoftFailure && response.isSoftFailure) {
                retry = YES;
            }
            attemptsLeft -= 1;
            if (retry && attemptsLeft > 0) {
                [weakSelf callOperation:operationType
                            requestData:requestData
                                  extra:extra
                                  scene:resolvedScene
                             completion:completion];
                return;
            }
            completion(response, error);
        };

    dispatch_async(self.throttleQueue, ^{
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf) return;
        [strongSelf throttleIfNeededLocked];

        // Watchdog: the container occasionally swallows a reply. Without this the
        // caller would hang forever.
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(timeout * NSEC_PER_SEC)),
                       dispatch_get_global_queue(QOS_CLASS_DEFAULT, 0), ^{
            if (finished) return;
            NSError *timeoutError = [NSError errorWithDomain:AFRpcErrorDomain
                                                        code:AFRpcErrorTimeout
                                                    userInfo:@{
                                                        NSLocalizedDescriptionKey:
                                                            [NSString stringWithFormat:
                                                                @"RPC %@ timed out after %.1fs (%@)",
                                                                operationType, timeout, callbackId]
                                                    }];
            // Route through the retry-aware finisher.
            finish(nil, timeoutError);
        });

        id<AFRpcNativeDispatch> dispatcher = (id<AFRpcNativeDispatch>)bridge;
        @try {
            [dispatcher callHandler:@"rpc"
                               data:envelope
                   responseCallback:^(id _Nullable rawResponse) {
                AFRpcResponse *response = [AFRpcResponse responseWithRaw:rawResponse];
                if (!response) {
                    finish(nil, [NSError errorWithDomain:AFRpcErrorDomain
                                                    code:AFRpcErrorBadResponse
                                                userInfo:@{NSLocalizedDescriptionKey:
                                                               @"RPC reply was not a dictionary"}]);
                    return;
                }
                finish(response, nil);
            }];
        } @catch (NSException *exception) {
            finish(nil, [NSError errorWithDomain:AFRpcErrorDomain
                                            code:AFRpcErrorTransport
                                        userInfo:@{
                                            NSLocalizedDescriptionKey:
                                                [NSString stringWithFormat:@"RPC dispatch threw: %@", exception.reason]
                                        }]);
        }
    });
}

#pragma mark Legacy flush fallback

- (void)legacyCallOperation:(NSString *)operationType
                requestData:(nullable NSArray *)requestData
                      extra:(nullable NSDictionary *)extra
                      scene:(nullable NSString *)sceneKey
                 completion:(AFRpcCompletion)completion {
    [self legacyCallOperation:operationType
                  requestData:requestData
                        extra:extra
                        scene:sceneKey
                 attemptsLeft:MAX((NSInteger)0, self.maxRetries) + 1
                   completion:completion];
}

- (void)legacyCallOperation:(NSString *)operationType
                requestData:(nullable NSArray *)requestData
                      extra:(nullable NSDictionary *)extra
                      scene:(nullable NSString *)sceneKey
               attemptsLeft:(NSInteger)attemptsLeft
                 completion:(AFRpcCompletion)completion {
    // A retry lands here directly, so the breaker has to be checked here too;
    // otherwise the third timeout would still be followed by one more attempt.
    if ([self circuitIsOpenForScene:sceneKey]) {
        AFRpcScene *blockedScene = [AFRpcScene sceneWithKey:sceneKey ?: @""];
        NSString *where = blockedScene.displayName.length ? blockedScene.displayName : (sceneKey ?: @"当前");
        NSString *message = [NSString stringWithFormat:
                                @"「%@」通道刚连续失败，已暂停重试（最近错误：%@）",
                                where,
                                self.lastTransportError ?: @"无回包"];
        // Refused, not sent. Counted separately so the module report can say
        // "nothing got through" without feeding its own breaker.
        self.blockedCallCount = self.blockedCallCount + 1;
        completion(nil, [self transportErrorWithCode:AFRpcErrorCircuitOpen message:message]);
        return;
    }

    NSString *url = nil;
    id bridge = [self liveBridgeForScene:sceneKey url:&url];
    if (!bridge || ![bridge respondsToSelector:@selector(_doFlushMessageQueue:url:)]) {
        NSError *error = [self transportErrorWithCode:AFRpcErrorNoBridge
                                              message:@"没有可用页面承载该请求（_doFlushMessageQueue 不可用）"];
        // Nothing was pushed anywhere; this is a routing answer, not a dead page.
        completion(nil, error);
        return;
    }
    if (!url.length) {
        NSError *error = [self transportErrorWithCode:AFRpcErrorSceneNotOpen
                                              message:@"页面已关闭，找不到可用的页面 URL"];
        self.unroutableCallCount = self.unroutableCallCount + 1;
        completion(nil, error);
        return;
    }

    self.lastUsedRoute = [NSString stringWithFormat:@"%@ %@ <- %@", sceneKey ?: @"any", url,
                                                    NSStringFromClass([bridge class])];

    // Riding on someone else's page usually fails, so do not spend the full
    // budget on it; a retry would only make a dead sweep slower.
    BOOL onOwnPage = [self pageURL:url matchesScene:sceneKey];
    NSTimeInterval timeout = self.defaultTimeout > 0 ? self.defaultTimeout : 8.0;
    if (!onOwnPage) timeout = MIN(timeout, 5.0);

    NSString *callbackId = [self nextCallbackIdForOperation:operationType];
    NSDictionary *envelope = [self requestEnvelopeForOperation:operationType
                                                   requestData:requestData
                                                         extra:extra];
    NSArray *message = @[@{@"handlerName": @"rpc",
                           @"data": envelope,
                           @"callbackId": callbackId}];

    NSError *jsonError = nil;
    NSData *payload = [NSJSONSerialization dataWithJSONObject:message options:0 error:&jsonError];
    NSString *text = payload ? [[NSString alloc] initWithData:payload encoding:NSUTF8StringEncoding] : nil;
    if (!text.length) {
        NSError *error = [self transportErrorWithCode:AFRpcErrorBadResponse
                                              message:@"could not serialise the fallback message"];
        // Local serialisation problem: no page was involved.
        completion(nil, error);
        return;
    }

    __weak typeof(self) weakSelf = self;
    __block BOOL finished = NO;

    AFRpcCompletion wrapped = ^(AFRpcResponse *_Nullable response, NSError *_Nullable error) {
        if (finished) return;
        finished = YES;
        if (response) {
            [weakSelf recordRespondedForScene:sceneKey];
        } else {
            [weakSelf recordTransportFailure:error scene:sceneKey];
        }

        // Only a timeout is worth a second attempt. "No page" and "page closed"
        // are deterministic: retrying them just multiplies the stall, which is
        // how a single broken sweep used to block the queue for minutes.
        BOOL retryable = (response == nil && error.code == AFRpcErrorTimeout);
        if (retryable && attemptsLeft > 1) {
            __strong typeof(weakSelf) strongSelf = weakSelf;
            if (!strongSelf) {
                completion(nil, error);
                return;
            }
            [strongSelf legacyCallOperation:operationType
                                requestData:requestData
                                      extra:extra
                                      scene:sceneKey
                               attemptsLeft:attemptsLeft - 1
                                 completion:completion];
            return;
        }
        completion(response, error);
    };

    @synchronized (self) {
        self.pendingCallbacks[callbackId] = [wrapped copy];
    }

    // Watchdog: a flush that never gets answered must not leak a pending block.
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(timeout * NSEC_PER_SEC)),
                   dispatch_get_global_queue(QOS_CLASS_DEFAULT, 0), ^{
        AFRpcCompletion pending = nil;
        @synchronized (self) {
            pending = self.pendingCallbacks[callbackId];
            if (pending) [self.pendingCallbacks removeObjectForKey:callbackId];
        }
        if (!pending) return;
        NSUInteger stillWaiting = 0;
        @synchronized (self) {
            stillWaiting = self.pendingCallbacks.count;
        }
        // Name the page we pushed into: without it a timeout is unactionable.
        pending(nil, [NSError errorWithDomain:AFRpcErrorDomain
                                         code:AFRpcErrorTimeout
                                     userInfo:@{NSLocalizedDescriptionKey:
                                                    [NSString stringWithFormat:
                                                        @"%@ 在 %@ 页面无回包（%.1fs，另有 %lu 个待回包）",
                                                        operationType, url, timeout,
                                                        (unsigned long)stillWaiting]}]);
    });

    __weak typeof(self) weakFlushSelf = self;
    dispatch_async(self.throttleQueue, ^{
        __strong typeof(weakFlushSelf) strongSelf = weakFlushSelf;
        if (!strongSelf) return;
        [strongSelf throttleIfNeededLocked];

        // `_doFlushMessageQueue:url:` drives the WebView's JS message queue and,
        // exactly like the upstream `safeFlushBridge:url:`, has to run on the
        // main thread. The throttle above runs off-main on purpose.
        dispatch_async(dispatch_get_main_queue(), ^{
            @try {
                id<AFRpcLegacyFlush> flusher = (id<AFRpcLegacyFlush>)bridge;
                [flusher _doFlushMessageQueue:text url:url];
            } @catch (NSException *exception) {
                @synchronized (strongSelf) {
                    [strongSelf.pendingCallbacks removeObjectForKey:callbackId];
                }
                wrapped(nil, [NSError errorWithDomain:AFRpcErrorDomain
                                                 code:AFRpcErrorTransport
                                             userInfo:@{
                                                 NSLocalizedDescriptionKey:
                                                     [NSString stringWithFormat:@"flush threw: %@",
                                                                                exception.reason]
                                             }]);
            }
        });
    });
}

- (BOOL)ingestResponse:(nullable id)response {
    if (![response isKindOfClass:[NSDictionary class]]) return NO;
    NSDictionary *dict = (NSDictionary *)response;

    // The upstream plugin reads the id from `responseId` (falling back to
    // `callbackId`) and matches by prefix, so the container echoes our callback
    // id under one of those two keys. If a future build renames the key, scan
    // the top-level strings for our own `afrpc_` marker instead of losing the
    // reply -- correlation by prefix is exactly what the upstream plugin does.
    NSString *callbackId = nil;
    id identifier = dict[@"responseId"] ?: dict[@"callbackId"];
    if ([identifier isKindOfClass:[NSString class]]) callbackId = (NSString *)identifier;

    AFRpcCompletion pending = nil;
    @synchronized (self) {
        if (callbackId.length) {
            pending = self.pendingCallbacks[callbackId];
            if (pending) [self.pendingCallbacks removeObjectForKey:callbackId];
        }
        if (!pending) {
            for (id key in dict) {
                id value = dict[key];
                if (![value isKindOfClass:[NSString class]]) continue;
                NSString *text = (NSString *)value;
                if (![text containsString:@"afrpc_"]) continue;
                pending = self.pendingCallbacks[text];
                if (!pending) {
                    for (NSString *candidate in self.pendingCallbacks) {
                        if ([text containsString:candidate]) {
                            pending = self.pendingCallbacks[candidate];
                            callbackId = candidate;
                            break;
                        }
                    }
                }
                if (pending && callbackId.length) {
                    [self.pendingCallbacks removeObjectForKey:callbackId];
                }
                if (pending) break;
            }
        }
        if (!pending) {
            // Our own reply arrived but could not be matched: the one case that
            // looks identical to "no reply at all" in a log. Say it out loud
            // once per payload shape.
            if (callbackId.length && [callbackId containsString:@"afrpc_"]) {
                static NSMutableSet<NSString *> *unmatched = nil;
                static dispatch_once_t onceToken;
                dispatch_once(&onceToken, ^{
                    unmatched = [NSMutableSet set];
                });
                NSString *shape = [[dict allKeys] componentsJoinedByString:@","];
                if (![unmatched containsObject:shape]) {
                    [unmatched addObject:shape];
                    NSLog(@"[AFRpc] reply %@ arrived but had no pending caller (keys=%@)",
                          callbackId, shape);
                }
            }
            return NO;
        }
    }

    // The bridge wraps the MTop reply in `resData`; fall back to the whole
    // message for container versions that inline it.
    id payload = dict[@"resData"] ?: dict;
    AFRpcResponse *decoded = [AFRpcResponse responseWithRaw:payload];
    if (!decoded) {
        pending(nil, [NSError errorWithDomain:AFRpcErrorDomain
                                         code:AFRpcErrorBadResponse
                                     userInfo:@{NSLocalizedDescriptionKey:
                                                    @"fallback reply was not a dictionary"}]);
        return YES;
    }
    pending(decoded, nil);
    return YES;
}

- (BOOL)hasLegacyFallback {
    if (!self.allowsLegacyFlushFallback) return NO;
    id bridge = [self resolveBridge];
    return bridge && [bridge respondsToSelector:@selector(_doFlushMessageQueue:url:)];
}

- (NSString *)transportDescription {
    if ([self hasNativeDispatch]) return @"native";
    if ([self hasLegacyFallback]) return @"legacy";
    return @"none";
}

- (NSUInteger)pendingFallbackCount {
    @synchronized (self) {
        return self.pendingCallbacks.count;
    }
}

#pragma mark Sync call

- (nullable AFRpcResponse *)callOperationSync:(NSString *)operationType
                                  requestData:(nullable NSArray *)requestData
                                        extra:(nullable NSDictionary *)extra
                                        error:(NSError *_Nullable *_Nullable)error {
    return [self callOperationSync:operationType
                       requestData:requestData
                             extra:extra
                             scene:nil
                             error:error];
}

- (nullable AFRpcResponse *)callOperationSync:(NSString *)operationType
                                  requestData:(nullable NSArray *)requestData
                                        extra:(nullable NSDictionary *)extra
                                        scene:(nullable NSString *)sceneKey
                                        error:(NSError *_Nullable *_Nullable)error {
    __block AFRpcResponse *result = nil;
    __block NSError *callError = nil;
    dispatch_semaphore_t semaphore = dispatch_semaphore_create(0);

    NSTimeInterval budget = (self.defaultTimeout > 0 ? self.defaultTimeout : 8.0) *
                            (MAX((NSInteger)0, self.maxRetries) + 1) + 5.0;

    [self callOperation:operationType
            requestData:requestData
                  extra:extra
                  scene:sceneKey
             completion:^(AFRpcResponse *_Nullable response, NSError *_Nullable err) {
        result = response;
        callError = err;
        dispatch_semaphore_signal(semaphore);
    }];

    dispatch_time_t deadline = dispatch_time(DISPATCH_TIME_NOW, (int64_t)(budget * NSEC_PER_SEC));
    if (dispatch_semaphore_wait(semaphore, deadline) != 0) {
        if (error) {
            *error = [NSError errorWithDomain:AFRpcErrorDomain
                                         code:AFRpcErrorTimeout
                                     userInfo:@{NSLocalizedDescriptionKey:
                                                    @"synchronous RPC wait exceeded its budget"}];
        }
        return nil;
    }

    if (error) *error = callError;
    return result;
}

- (nullable AFRpcResponse *)callOperationSync:(NSString *)operationType
                                  requestData:(nullable NSArray *)requestData
                                        error:(NSError *_Nullable *_Nullable)error {
    return [self callOperationSync:operationType requestData:requestData extra:nil error:error];
}

#pragma mark - Generated-catalog interop

/// Parse the JSON array text a generated builder produced into the object graph
/// `callHandler:` expects. Returns nil and fills `error` when the text is not a
/// well-formed JSON array.
static NSArray *AFParseJSONRequestData(NSString *text, NSString *operationType, NSError **error) {
    if (text.length == 0) {
        if (error) {
            *error = [NSError errorWithDomain:AFRpcErrorDomain
                                         code:AFRpcErrorBadResponse
                                     userInfo:@{NSLocalizedDescriptionKey:
                                                    [NSString stringWithFormat:
                                                        @"%@: generated body is empty", operationType]}];
        }
        return nil;
    }
    NSData *data = [text dataUsingEncoding:NSUTF8StringEncoding];
    NSError *jsonError = nil;
    id parsed = [NSJSONSerialization JSONObjectWithData:data options:0 error:&jsonError];
    if (![parsed isKindOfClass:[NSArray class]]) {
        if (error) {
            NSString *reason = jsonError.localizedDescription
                ?: @"generated body is not a JSON array";
            *error = [NSError errorWithDomain:AFRpcErrorDomain
                                         code:AFRpcErrorBadResponse
                                     userInfo:@{
                                         NSLocalizedDescriptionKey:
                                             [NSString stringWithFormat:@"%@: %@", operationType, reason]
                                     }];
        }
        return nil;
    }
    return (NSArray *)parsed;
}

- (void)callOperation:(NSString *)operationType
       jsonRequestData:(NSString *)jsonArrayText
                extra:(nullable NSDictionary *)extra
           completion:(AFRpcCompletion)completion {
    NSError *parseError = nil;
    NSArray *requestData = AFParseJSONRequestData(jsonArrayText, operationType, &parseError);
    if (!requestData) {
        if (completion) completion(nil, parseError);
        return;
    }
    [self callOperation:operationType requestData:requestData extra:extra completion:completion];
}

- (nullable AFRpcResponse *)callOperationSync:(NSString *)operationType
                              jsonRequestData:(NSString *)jsonArrayText
                                        extra:(nullable NSDictionary *)extra
                                        error:(NSError *_Nullable *_Nullable)error {
    NSError *parseError = nil;
    NSArray *requestData = AFParseJSONRequestData(jsonArrayText, operationType, &parseError);
    if (!requestData) {
        if (error) *error = parseError;
        return nil;
    }
    return [self callOperationSync:operationType requestData:requestData extra:extra error:error];
}

- (nullable AFRpcResponse *)callOperationSync:(NSString *)operationType
                              jsonRequestData:(NSString *)jsonArrayText
                                        error:(NSError *_Nullable *_Nullable)error {
    return [self callOperationSync:operationType jsonRequestData:jsonArrayText extra:nil error:error];
}

@end
