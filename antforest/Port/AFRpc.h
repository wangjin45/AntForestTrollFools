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

/// Blocking variant. Returns `nil` on failure and fills `error` when non-NULL.
///
/// Safe to call from a background thread. Calling it on the main thread is
/// allowed but will block the UI for up to `defaultTimeout`, so the caller is
/// expected to dispatch first.
- (nullable AFRpcResponse *)callOperationSync:(NSString *)operationType
                                  requestData:(nullable NSArray *)requestData
                                        extra:(nullable NSDictionary *)extra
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

@end

NS_ASSUME_NONNULL_END
