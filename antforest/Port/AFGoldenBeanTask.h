//
//  AFGoldenBeanTask.h
//  AntForestPort
//
//  Port of Sesame-GR `model/task/antOrchard/GoldenBean.java` +
//  `GoldenBeanRpcCall.java` (芭芭农场 · 金豆夺宝).
//
//  The Android module reaches the feature through Alipay's native RPC extension;
//  this port reaches the identical MTop contract through AFRpc, which dispatches
//  on the iOS H5 container's `callHandler:data:responseCallback:` entry. The
//  operation names, request bodies and scene codes are byte-for-byte the same,
//  because both apps talk to the same backend.
//

#import <Foundation/Foundation.h>
#import "AFTaskModule.h"

NS_ASSUME_NONNULL_BEGIN

@interface AFGoldenBeanTask : AFTaskModule

+ (instancetype)task;

@end

NS_ASSUME_NONNULL_END
