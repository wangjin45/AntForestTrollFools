//
//  AFMerchantServiceTask.h
//  AntForestPort
//
//  Port of Sesame-GR `model/task/antMember/MerchantService.java` (商家服务).
//
//  Ported:
//    开通判断 (transcodeCheck)
//    商家任务（查询 / 领取 / 推进 / 完成奖励）
//    商家积分球领取 (ballQueryV1 / ballReceive)
//
//  NOT ported: `zcjSignIn()` — it goes through `zcjViewInvoke("ZCJ_SIGN_IN_QUERY")`,
//  a native view-invoke channel with no MTop operation to reproduce, so there is
//  nothing to port. The task flow below does not depend on it beyond the server
//  being more likely to accept the requests.
//

#import <Foundation/Foundation.h>
#import "AFTaskModule.h"

NS_ASSUME_NONNULL_BEGIN

@interface AFMerchantServiceTask : AFTaskModule

+ (instancetype)task;

@end

NS_ASSUME_NONNULL_END
