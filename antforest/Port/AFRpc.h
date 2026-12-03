//
//  AFRpc.h
//  AntForestPort
//
//  Native RPC transport for the AntForest port.
//
//  The upstream AntForestPort sources issue RPC by pushing a JSON message into
//  a live H5 page's JS bridge queue (`-[RVKJsBridge _doFlushMessageQueue:url:]`)
//  and picking the response back out of the WebView callback stream. That works
//  but couples every call to an open page.
//
//  Alipay's H5 container (RVK/Ariver) exposes the same dispatch entry natively:
//
//      -[RVKJsBridge callHandler:data:responseCallback:]
//
//  which is the iOS counterpart of the Android `RpcBridgeExtension.rpc(...)`
//  path that the Sesame-GR module uses. Going through it gives us a real
//  completion callback instead of parsing the message stream, which is what
//  makes porting Sesame-GR's ~576 MTop operations practical.
//
//  This client is additive: it never replaces the existing JS-bridge path. If
//  the native dispatch entry is unavailable it reports a clear error and the
//  caller falls back to the legacy AntForestManager methods.
//

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Error domain for all AFRpc failures.
extern NSString *const AFRpcErrorDomain;

typedef NS_ENUM(NSInteger, AFRpcErrorCode) {
    AFRpcErrorNoBridge        = 1,  ///< no live RVKJsBridge-like instance
    AFRpcErrorNoNativeDispatch = 2, ///< bridge lacks callHandler:data:responseCallback:
    AFRpcErrorTimeout         = 3,  ///< no response within `defaultTimeout`
    AFRpcErrorCancelled       = 4,  ///< caller cancelled
    AFRpcErrorTransport       = 5,  ///< the container threw / returned nothing
    AFRpcErrorBadResponse     = 6,  ///< response was not a dictionary
    AFRpcErrorSceneNotOpen    = 7,  ///< no live H5 page of the required scene
    AFRpcErrorCircuitOpen     = 8,  ///< too many transport failures in a row
};

/// Response envelope produced by Alipay's MTop layer.
///
/// Alipay wraps every `callHandler:@"rpc"` reply, and the exact wrapper layer
/// differs between container versions, so the decoder below probes several
/// known shapes instead of assuming one.
@interface AFRpcResponse : NSObject

/// The raw dictionary handed back by the container (never nil when decoded).
@property (nonatomic, copy, readonly) NSDictionary *raw;

/// `YES` when the RPC itself reported success.
@property (nonatomic, assign, readonly) BOOL success;

/// Server-side business code, e.g. `@"100"` or `@"1000"`. Empty when absent.
@property (nonatomic, copy, readonly) NSString *resultCode;

/// Human-readable failure text (`errorMsg` / `memo` / `tips`).
@property (nonatomic, copy, readonly) NSString *message;

/// The unwrapped `data` payload. `nil` when the reply carried none.
@property (nonatomic, strong, readonly, nullable) id data;

/// `YES` for the well-known "daily quota reached" style soft failures, which
/// task loops treat as "stop trying today" rather than as an error.
@property (nonatomic, assign, readonly) BOOL isSoftFailure;

+ (nullable instancetype)responseWithRaw:(nullable id)raw;

/// Convenience: pull a dictionary out of `data`, tolerating `data` being either
/// the payload itself or a list holding a single payload.
- (nullable NSDictionary *)dataDictionary;

/// Convenience: pull an array out of `data`, tolerating a single-object payload.
- (nullable NSArray *)dataArray;

@end

typedef void (^AFRpcCompletion)(AFRpcResponse *_Nullable response, NSError *_Nullable error);

#pragma mark - Scene model

/// H5 scenes that can carry MTop traffic.
///
/// Why this exists: `-[RVKJsBridge _doFlushMessageQueue:url:]` does not talk to
/// MTop directly. It pushes the message into one page's JavaScript queue, and
/// that page's own `rpc` handler forwards it to the native client. So a request
/// only gets an answer when it is pushed through a **live page of the business
/// it belongs to**. Pushing a farm operation through a closed page (or through a
/// page of a different business) is silently dropped: no reply, no error, only
/// a timeout. That is exactly the failure the port hit.
///
/// A scene is therefore "a page family": the URL substrings that identify it
/// plus the canonical URL to fall back on when only a bridge (not a URL) is
/// known.
extern NSString *const AFSceneForest;      ///< 蚂蚁森林首页
extern NSString *const AFSceneFarm;        ///< 芭芭农场
extern NSString *const AFSceneManor;       ///< 蚂蚁庄园
extern NSString *const AFSceneOcean;       ///< 神奇海洋
extern NSString *const AFSceneLottery;     ///< 森林抽奖机 / 抽抽乐
extern NSString *const AFSceneMonopoly;    ///< 保护地（大富翁）
extern NSString *const AFSceneAIFish;      ///< AI 摸鱼
extern NSString *const AFSceneGoldenBean;  ///< 金豆页面

@interface AFRpcScene : NSObject

@property (nonatomic, copy, readonly) NSString *key;
@property (nonatomic, copy, readonly) NSString *displayName;
/// Canonical page URL, used only when a bridge is known but its URL is not.
@property (nonatomic, copy, readonly) NSString *canonicalURL;
/// Substrings that identify a live page of this scene. Matched against the
/// page URL, never against the request.
@property (nonatomic, copy, readonly) NSArray<NSString *> *urlMatchers;

+ (nullable instancetype)sceneWithKey:(NSString *)key;
+ (NSArray<AFRpcScene *> *)knownScenes;

/// Scene implied by an operation.
///
/// Resolution order is body first, then name: a `sceneCode` inside
/// `requestData` is authoritative (the `com.alipay.antiep.*` family carries the
/// real business there), and the operation name is only a fallback.
+ (nullable instancetype)sceneForOperation:(NSString *)operationType
                               requestData:(nullable NSArray *)requestData;

@end


@interface AFRpc : NSObject

+ (instancetype)sharedClient;

/// Seconds to wait for a reply before failing with `AFRpcErrorTimeout`.
@property (atomic, assign) NSTimeInterval defaultTimeout;
/// Extra attempts after the first failure. `0` disables retrying.
@property (atomic, assign) NSInteger maxRetries;
/// Minimum spacing between two outgoing requests, in seconds.
@property (atomic, assign) NSTimeInterval minimumInterval;
/// When `YES`, retries also trigger on soft failures. Defaults to `NO`.
@property (atomic, assign) BOOL retryOnSoftFailure;

/// Issue one RPC call.
///
/// @param operationType  MTop operation name, e.g. `@"com.alipay.goldenbean.index"`.
/// @param requestData    `requestData` array; pass an empty array when the
///                       operation takes no arguments.
/// @param extra          Optional `data`-level overrides (`appName`,
///                       `facadeName`, `methodName`, `headers`, `getResponse`).
///                       `operationType`, `requestData` and the source headers
///                       are always set for you.
/// @param completion     Invoked on an arbitrary queue exactly once.
- (void)callOperation:(NSString *)operationType
          requestData:(nullable NSArray *)requestData
                extra:(nullable NSDictionary *)extra
           completion:(AFRpcCompletion)completion;

/// Scene-pinned variant.
///
/// Pass the scene when the caller knows better than `sceneForOperation:` does
/// (for example a module whose business has its own page). Passing `nil` keeps
/// the automatic inference, i.e. behaves like the four-argument form.
- (void)callOperation:(NSString *)operationType
          requestData:(nullable NSArray *)requestData
                extra:(nullable NSDictionary *)extra
                scene:(nullable NSString *)sceneKey
           completion:(AFRpcCompletion)completion;

/// Blocking variant. Returns `nil` on failure and fills `error` when non-NULL.
///
/// Safe to call from a background thread. Calling it on the main thread is
/// allowed but will block the UI for up to `defaultTimeout`, so the caller is
/// expected to dispatch first.
- (nullable AFRpcResponse *)callOperationSync:(NSString *)operationType
                                  requestData:(nullable NSArray *)requestData
                                        extra:(nullable NSDictionary *)extra
                                        error:(NSError *_Nullable *_Nullable)error;

- (nullable AFRpcResponse *)callOperationSync:(NSString *)operationType
                                  requestData:(nullable NSArray *)requestData
                                        extra:(nullable NSDictionary *)extra
                                        scene:(nullable NSString *)sceneKey
                                        error:(NSError *_Nullable *_Nullable)error;


/// Same as above with `extra == nil`.
- (nullable AFRpcResponse *)callOperationSync:(NSString *)operationType
                                  requestData:(nullable NSArray *)requestData
                                        error:(NSError *_Nullable *_Nullable)error;

#pragma mark - Generated-catalog interop

/// Issue a call whose body is the JSON array text produced by the generated
/// `AF*RpcCall` builders, e.g. `[{...}]`.
///
/// The builders deliberately emit the exact bytes the Android client sends, so
/// the text is parsed here rather than rebuilt field by field. A malformed body
/// fails fast with `AFRpcErrorBadResponse` instead of reaching the network.
- (void)callOperation:(NSString *)operationType
       jsonRequestData:(NSString *)jsonArrayText
                extra:(nullable NSDictionary *)extra
           completion:(AFRpcCompletion)completion;

/// Blocking variant of the above.
- (nullable AFRpcResponse *)callOperationSync:(NSString *)operationType
                              jsonRequestData:(NSString *)jsonArrayText
                                        extra:(nullable NSDictionary *)extra
                                        error:(NSError *_Nullable *_Nullable)error;

/// Convenience wrapper with `extra == nil`.
- (nullable AFRpcResponse *)callOperationSync:(NSString *)operationType
                              jsonRequestData:(NSString *)jsonArrayText
                                        error:(NSError *_Nullable *_Nullable)error;

#pragma mark - Bridge resolution

/// Bind this client to a specific H5 bridge object. Passing `nil` restores
/// automatic discovery.
- (void)setBridge:(nullable id)bridge url:(nullable NSString *)url;

/// Look for a live bridge. Returns `nil` when Alipay's H5 container has not
/// created one yet (i.e. no H5 page has loaded since launch).
- (nullable id)resolveBridge;

/// Bridge + page URL for a scene.
///
/// A bridge is only returned when its page is still alive, i.e. the manager can
/// still read a URL off it. A `nil` or unknown scene returns `nil`: a request
/// that cannot be placed on a page has nowhere to go. A non-nil key matches a
/// page whose URL belongs to that scene, and falls back to any live page only
/// when `allowsCrossSceneFallback` is `YES` (see below).
- (nullable id)liveBridgeForScene:(nullable NSString *)sceneKey
                              url:(NSString *_Nullable *_Nullable)urlOut;

/// `YES` when a live page of that scene is currently loaded.
- (BOOL)sceneIsOpen:(nullable NSString *)sceneKey;

/// One line per known scene: open/closed, bridge class, page URL. For the
/// install log and for on-device triage.
- (NSString *)sceneReport;

/// When `YES` a request whose own scene is not open may still be sent through
/// whatever page *is* open, with a shorter timeout and a warning in the log.
///
/// **Default is `NO`.** On iOS the bridge is a per-page JS queue, so a page that
/// does not know the operation silently drops the message and the caller waits
/// out the timeout. The 2026-12-03 device log shows every cross-scene attempt
/// timing out and none succeeding, so the fallback only cost time -- and the
/// failures it produced used to trip a breaker that silenced every other module.
@property (atomic, assign) BOOL allowsCrossSceneFallback;

/// `YES` when `resolveBridge` found an object that supports the native
/// `callHandler:data:responseCallback:` dispatch.
- (BOOL)hasNativeDispatch;

#pragma mark - Legacy flush fallback

/// When the bridge has no native dispatch entry, AFRpc can still issue a call by
/// pushing the message onto the H5 page's JS queue
/// (`-[RVKJsBridge _doFlushMessageQueue:url:]`) and matching the reply by
/// callback id. That is the path the upstream plugin has always used, so it is
/// the safety net for Alipay builds where `callHandler:` is missing.
///
/// Responses are delivered via `-ingestResponse:`, which the bridge hook in
/// PortEntry.m calls for every inbound message. Defaults to `YES`.
@property (atomic, assign) BOOL allowsLegacyFlushFallback;

/// Feed an inbound bridge message to the fallback correlator. Safe to call for
/// every message: unrelated ones are ignored. Returns `YES` when the message
/// completed a pending fallback call.
- (BOOL)ingestResponse:(nullable id)response;

/// `YES` when the resolved bridge exposes the legacy JS-queue entry, i.e. the
/// fallback path is usable on this Alipay build.
- (BOOL)hasLegacyFallback;

/// One-line description of the active transport, for the install log. Either
/// `"native"`, `"legacy"`, or `"none"`.
- (NSString *)transportDescription;

/// Number of fallback calls still waiting for a reply. Exposed for diagnostics.
- (NSUInteger)pendingFallbackCount;

#pragma mark - Run accounting
//
// Ported modules previously reported `success` even when every single request
// had been dropped by the container: each step just returned early on a nil
// reply, the module reached its end, and the log looked healthy. These counters
// let `AFTaskModule` tell "did nothing because there was nothing to do" apart
// from "did nothing because the transport never answered".

/// Requests that got a decoded reply (success or business failure).
@property (atomic, assign, readonly) NSUInteger respondedCallCount;
/// Requests that never reached a page or never got an answer.
@property (atomic, assign, readonly) NSUInteger transportFailureCount;
/// Requests refused by an open breaker without being sent.
///
/// Kept apart from `transportFailureCount` because they must not count toward
/// tripping the breaker (that would extend its own window), but they are just as
/// much a "nothing happened" result. Without this, a module whose every request
/// was refused still reported `success`, which is exactly what the 2026-12-03
/// log shows for six modules in a row.
@property (atomic, assign, readonly) NSUInteger blockedCallCount;
/// Requests that were never sent because no page of their scene was open.
///
/// Also kept out of `transportFailureCount` -- a closed page is not a dead
/// channel -- but a module that sent three requests and had all three turned away
/// for want of a page has not "completed", and must not report `success`. The
/// 2026-12-03 15:15 log shows seven modules doing exactly that before this
/// counter existed.
@property (atomic, assign, readonly) NSUInteger unroutableCallCount;
/// Text of the most recent transport failure, for the module summary.
@property (atomic, copy, readonly, nullable) NSString *lastTransportError;
/// Description of the route the last request used, e.g.
/// `"farm@180020010001263018 <- PSDJsBridge"`.
@property (atomic, copy, readonly, nullable) NSString *lastUsedRoute;

@end

NS_ASSUME_NONNULL_END
