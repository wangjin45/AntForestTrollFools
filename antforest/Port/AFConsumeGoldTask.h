//
//  AFConsumeGoldTask.h
//  AntForestPort
//
//  Port of Sesame-GR `model/task/consumeGold/ConsumeGold.java` (消费金).
//
//  Three steps, matching the Android module:
//    signinCalendar  每日签到开箱
//    taskV2Index     五组任务场景的申报 / 提交 / 领奖
//    consumeGoldIndex 投币抽奖（含广告上报）
//

#import <Foundation/Foundation.h>
#import "AFTaskModule.h"

NS_ASSUME_NONNULL_BEGIN

@interface AFConsumeGoldTask : AFTaskModule

+ (instancetype)task;

@end

NS_ASSUME_NONNULL_END
