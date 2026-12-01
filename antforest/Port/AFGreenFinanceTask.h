//
//  AFGreenFinanceTask.h
//  AntForestPort
//
//  Port of the usable part of Sesame-GR
//  `model/task/greenFinance/GreenFinance.java` (绿色经营).
//
//  IMPORTANT: the upstream source calls two methods that do not exist on
//  GreenFinanceRpcCall -- `signInTrigger` and `doTask` (verified by
//  .tools/check_java_refs.py). Those code paths cannot be ported faithfully
//  because there is no request body to reproduce, so 签到 and 绿色经营任务 are absent
//  here. What remains is the part that is fully backed by the source:
//    开通状态判断 (greenFinanceIndex)
//    评级奖品领取 (queryPrizes / campTrigger)
//
//  Also not ported: 打卡、收好友金币、捐助、证明任务 —— their RPCs either could not
//  be generated (batchSelfCollect / batchSteal / queryExpireMcaPoint) or need
//  additional business rules.
//

#import <Foundation/Foundation.h>
#import "AFTaskModule.h"

NS_ASSUME_NONNULL_BEGIN

@interface AFGreenFinanceTask : AFTaskModule

+ (instancetype)task;

@end

NS_ASSUME_NONNULL_END
