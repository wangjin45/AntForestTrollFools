//
//  AFGenSupport.h
//  AntForestPort
//
//  Runtime primitives the generated request builders need.
//
//  Sesame-GR's `*RpcCall.java` files freely embed `UserIdMap.getCurrentUid()`,
//  `System.currentTimeMillis()` and `UUID.randomUUID()` inside the string they
//  concatenate. Those were the single largest reason the generator had to give
//  up on a method (~54 of them), so they are expressed once here and the
//  generator emits calls to these helpers instead.
//
//  Kept deliberately small and dependency-free: generated files import only this
//  header, not the manager or the RPC layer.
//

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Current Alipay user id, or the empty string when the plugin has not captured
/// it yet. Mirrors `UserIdMap.getCurrentUid()`.
FOUNDATION_EXPORT NSString *AFGenCurrentUserId(void);

/// Milliseconds since the epoch, as `long long`. Mirrors `System.currentTimeMillis()`.
FOUNDATION_EXPORT long long AFGenMillis(void);

/// Lower-case UUID string. Mirrors `UUID.randomUUID().toString()`.
FOUNDATION_EXPORT NSString *AFGenUUID(void);

/// `System.currentTimeMillis()` concatenated with a random long, mirroring the
/// various `getUniqueId()` helpers found across the Android modules.
FOUNDATION_EXPORT NSString *AFGenUniqueId(void);

/// Inclusive random integer in `[minimum, maximum]`.
FOUNDATION_EXPORT long long AFGenRandomInt(long long minimum, long long maximum);

/// Random double in `[0, 1)`. Mirrors `RandomUtil.nextDouble()`.
FOUNDATION_EXPORT double AFGenRandomDouble(void);

/// Serialize `@[args]` the way Java's
/// `new JSONArray().put(jsonObject).toString()` does.
///
/// Some upstream classes build their request body as a JSONObject through a
/// series of `put` calls rather than by concatenating a string. Key order is not
/// preserved (an NSDictionary is unordered), which is fine because MTop treats
/// the body as a JSON document; AFRpc re-serializes it before the container signs
/// the request.
FOUNDATION_EXPORT NSString *AFGenJsonRequestArray(NSDictionary *args);

/// The `version` field the forest RPCs send.
///
/// Sesame-GR computes it at runtime from the host Alipay version
/// (`AntForestRpcCall.init()`), which is why it is not a generated constant:
///
///     > 10.6.10.8000  -> 20250818
///     > 10.5.88.8000  -> 20240403
///     > 10.3.96.8100  -> 20230501
///     else            -> 20230501
///
/// On iOS the host version comes from the bundle's CFBundleShortVersionString.
/// When it cannot be read, the newest value is used, matching a current client.
FOUNDATION_EXPORT NSString *AFGenForestApiVersion(void);

/// The `uniqueId` the ant-fish (神秘海洋) RPCs send.
///
/// Sesame-GR's `getAntfishUniqueId()` builds it as
/// `8 random chars from [a-z0-9]` + the literal `mql` + `4 more random chars`.
/// The fixed `mql` segment suggests the backend may look at the shape, so it is
/// reproduced rather than substituted with a plain UUID.
FOUNDATION_EXPORT NSString *AFGenAntfishUniqueId(void);

/// Random alphanumeric string of `length` characters, from `[a-z0-9]`.
///
/// Mirrors `RandomUtil.getRandomString(n)` / `AntForestRpcCall.getRandomString(n)`,
/// which the forest RPCs use for `sToken` and `uniqueId` fields.
FOUNDATION_EXPORT NSString *AFGenRandomString(long long length);

NS_ASSUME_NONNULL_END
