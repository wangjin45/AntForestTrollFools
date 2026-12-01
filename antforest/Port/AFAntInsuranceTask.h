//
//  AFAntInsuranceTask.h
//  AntForestPort
//
//  Port of Sesame-GR `model/task/antMember/AntInsurance.java` (蚂蚁保障).
//
//  Four independent sub-features, each its own switch, matching the Android
//  module's `executeTask(Set<String> options)`:
//    beanSignIn                 安心豆签到
//    beanExchangeBubbleBoost    安心豆兑换「能量保护罩」
//    beanExchangeGoldenTicket   安心豆兑换「金票」
//    gainSumInsured             天天领保障福利 + 保障金领取
//

#import <Foundation/Foundation.h>
#import "AFTaskModule.h"

NS_ASSUME_NONNULL_BEGIN

@interface AFAntInsuranceTask : AFTaskModule

+ (instancetype)task;

@end

NS_ASSUME_NONNULL_END
