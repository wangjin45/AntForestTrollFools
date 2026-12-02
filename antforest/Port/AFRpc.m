//
//  AFRpc.m
//  AntForestPort
//

#import "AFRpc.h"
#import "AntForestManager.h"

NSString *const AFRpcErrorDomain = @"AFRpcErrorDomain";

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

/// Legacy JS-queue path, used when the bridge lacks native dispatch.
- (void)legacyCallOperation:(NSString *)operationType
                requestData:(nullable NSArray *)requestData
                      extra:(nullable NSDictionary *)extra
                 completion:(AFRpcCompletion)completion;
- (void)legacyCallOperation:(NSString *)operationType
                requestData:(nullable NSArray *)requestData
                      extra:(nullable NSDictionary *)extra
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
        _defaultTimeout = 20.0;
        _maxRetries = 2;
        _minimumInterval = 0.25;
        _retryOnSoftFailure = NO;
        _throttleQueue = dispatch_queue_create("com.antforestport.rpc.throttle", DISPATCH_QUEUE_SERIAL);
        _lastDispatchTime = 0;
        _callbackCounter = 0;
        _cancelled = NO;
        _pendingCallbacks = [NSMutableDictionary dictionary];
        _allowsLegacyFlushFallback = YES;
    self.preferLegacyTransport = YES;
    }
    return self;
}

- (void)setBridge:(nullable id)bridge url:(nullable NSString *)url {
    self.explicitBridge = bridge;
    self.explicitURL = [url copy];
}

// Last bridge that dispatched successfully. Several page bridges are weak refs, so
// background modules lose them when the H5 page closes; remembering the last good one
// is what lets a timer-driven module keep working.
static id AFLastResolvedBridge = nil;

#pragma mark Bridge resolution

- (nullable id)resolveBridge {
    if (self.explicitBridge) return self.explicitBridge;

    AntForestManager *manager = [AntForestManager sharedInstance];
    if (!manager) return AFLastResolvedBridge;

    // Any RVKJsBridge subclass can dispatch; the per-page bridges are weak, so a
    // module running on its own timer often finds them nil after the H5 page closed.
    // Collect every bridge the plugin currently knows about, then fall back to the
    // last one that actually worked.
    NSMutableArray<id> *candidates = [NSMutableArray array];
    if (manager.jsBridge) [candidates addObject:manager.jsBridge];
    if (manager.rewardTaskBridge) [candidates addObject:manager.rewardTaskBridge];
    for (id pageBridge in @[manager.oceanBridge ?: [NSNull null],
                            manager.farmBridge ?: [NSNull null],
                            manager.aiFishBridge ?: [NSNull null],
                            manager.monopolyBridge ?: [NSNull null],
                            manager.lotteryBridge ?: [NSNull null],
                            manager.manorBridge ?: [NSNull null]]) {
        if (pageBridge != [NSNull null]) [candidates addObject:pageBridge];
    }

    id chosen = nil;
    for (id candidate in candidates) {
        if ([candidate respondsToSelector:@selector(callHandler:data:responseCallback:)]) {
            chosen = candidate;
            break;
        }
    }
    if (!chosen) chosen = candidates.firstObject;
    if (!chosen) chosen = AFLastResolvedBridge;
    if (chosen) AFLastResolvedBridge = chosen;
    return chosen;
}

- (BOOL)hasNativeDispatch {
    id bridge = [self resolveBridge];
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

#pragma mark Async call

- (void)callOperation:(NSString *)operationType
          requestData:(nullable NSArray *)requestData
                extra:(nullable NSDictionary *)extra
           completion:(AFRpcCompletion)completion {
    NSAssert(completion != nil, @"AFRpc requires a completion block");
    if (!completion) return;

    if (operationType.length == 0) {
        completion(nil, [NSError errorWithDomain:AFRpcErrorDomain
                                            code:AFRpcErrorBadResponse
                                        userInfo:@{NSLocalizedDescriptionKey: @"empty operationType"}]);
        return;
    }

    id bridge = [self resolveBridge];
    if (!bridge) {
        completion(nil, [NSError errorWithDomain:AFRpcErrorDomain
                                            code:AFRpcErrorNoBridge
                                        userInfo:@{NSLocalizedDescriptionKey:
                                                       @"no live RVKJsBridge; open an Alipay H5 page first"}]);
        return;
    }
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
                       completion:completion];
        return;
    }

    if (!hasNative) {
        // No native dispatch on this Alipay build; use the JS queue as before.
        if (self.allowsLegacyFlushFallback && hasFlush) {
            [self legacyCallOperation:operationType
                          requestData:requestData
                                extra:extra
                           completion:completion];
            return;
        }
        completion(nil, [NSError errorWithDomain:AFRpcErrorDomain
                                            code:AFRpcErrorNoNativeDispatch
                                        userInfo:@{NSLocalizedDescriptionKey:
                                                       @"bridge does not support callHandler:data:responseCallback:"}]);
        return;
    }

    // `attemptsLeft` is mutated from inside the completion block, so it must be
    // __block; a plain local would be captured const and fail to compile.
    __block NSInteger attemptsLeft = MAX((NSInteger)0, self.maxRetries) + 1;
    NSTimeInterval timeout = self.defaultTimeout > 0 ? self.defaultTimeout : 20.0;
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

            BOOL retry = (response == nil);
            if (response && !response.success && weakSelf.retryOnSoftFailure && response.isSoftFailure) {
                retry = YES;
            }
            attemptsLeft -= 1;
            if (retry && attemptsLeft > 0) {
                [weakSelf callOperation:operationType requestData:requestData extra:extra completion:completion];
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
                 completion:(AFRpcCompletion)completion {
    [self legacyCallOperation:operationType
                  requestData:requestData
                        extra:extra
                 attemptsLeft:MAX((NSInteger)0, self.maxRetries) + 1
                   completion:completion];
}

- (void)legacyCallOperation:(NSString *)operationType
                requestData:(nullable NSArray *)requestData
                      extra:(nullable NSDictionary *)extra
               attemptsLeft:(NSInteger)attemptsLeft
                 completion:(AFRpcCompletion)completion {
    id bridge = [self resolveBridge];
    if (!bridge || ![bridge respondsToSelector:@selector(_doFlushMessageQueue:url:)]) {
        completion(nil, [NSError errorWithDomain:AFRpcErrorDomain
                                            code:AFRpcErrorNoBridge
                                        userInfo:@{NSLocalizedDescriptionKey:
                                                       @"no bridge exposing _doFlushMessageQueue:url:"}]);
        return;
    }

    AntForestManager *manager = [AntForestManager sharedInstance];
    NSString *url = self.explicitURL;
    if (!url.length && manager && [manager respondsToSelector:@selector(effectiveUrlForBridge:)]) {
        url = [manager effectiveUrlForBridge:bridge];
    }
    if (!url.length) {
        completion(nil, [NSError errorWithDomain:AFRpcErrorDomain
                                            code:AFRpcErrorNoBridge
                                        userInfo:@{NSLocalizedDescriptionKey:
                                                       @"no page URL to flush the RPC against"}]);
        return;
    }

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
        completion(nil, [NSError errorWithDomain:AFRpcErrorDomain
                                            code:AFRpcErrorBadResponse
                                        userInfo:@{NSLocalizedDescriptionKey:
                                                       @"could not serialise the fallback message"}]);
        return;
    }

    __weak typeof(self) weakSelf = self;
    __block BOOL finished = NO;

    AFRpcCompletion wrapped = ^(AFRpcResponse *_Nullable response, NSError *_Nullable error) {
        if (finished) return;
        finished = YES;
        if (response == nil && attemptsLeft > 1) {
            __strong typeof(weakSelf) strongSelf = weakSelf;
            if (!strongSelf) {
                completion(nil, error);
                return;
            }
            [strongSelf legacyCallOperation:operationType
                                requestData:requestData
                                      extra:extra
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
    NSTimeInterval timeout = self.defaultTimeout > 0 ? self.defaultTimeout : 20.0;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(timeout * NSEC_PER_SEC)),
                   dispatch_get_global_queue(QOS_CLASS_DEFAULT, 0), ^{
        AFRpcCompletion pending = nil;
        @synchronized (self) {
            pending = self.pendingCallbacks[callbackId];
            if (pending) [self.pendingCallbacks removeObjectForKey:callbackId];
        }
        if (!pending) return;
        pending(nil, [NSError errorWithDomain:AFRpcErrorDomain
                                         code:AFRpcErrorTimeout
                                     userInfo:@{NSLocalizedDescriptionKey:
                                                    [NSString stringWithFormat:
                                                        @"fallback RPC %@ timed out after %.1fs",
                                                        operationType, timeout]}]);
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

    id identifier = dict[@"responseId"] ?: dict[@"callbackId"];
    if (![identifier isKindOfClass:[NSString class]]) return NO;
    NSString *callbackId = (NSString *)identifier;
    if (callbackId.length == 0) return NO;

    AFRpcCompletion pending = nil;
    @synchronized (self) {
        pending = self.pendingCallbacks[callbackId];
        if (!pending) return NO;
        [self.pendingCallbacks removeObjectForKey:callbackId];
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
    __block AFRpcResponse *result = nil;
    __block NSError *callError = nil;
    dispatch_semaphore_t semaphore = dispatch_semaphore_create(0);

    NSTimeInterval budget = (self.defaultTimeout > 0 ? self.defaultTimeout : 20.0) *
                            (MAX((NSInteger)0, self.maxRetries) + 1) + 5.0;

    [self callOperation:operationType
            requestData:requestData
                  extra:extra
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
