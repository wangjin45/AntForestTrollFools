//
//  AFAntStallTask.h
//  AntForestPort
//
//  Port of the self-contained slice of Sesame-GR
//  `model/task/antStall/AntStall.java` (蚂蚁新村).
//
//  Ported:
//    进入新村 (selfHome, including the villageType re-query)
//    每日签到 (signToday)
//    任务列表申报 / 提交 / 领奖 (taskList)
//    收取肥料 (queryManureInfo + collectManure)
//
//  Not ported yet (see docs/PORTING.md):
//    丢肥料 / 关店 / 开店 / 助力好友 / 贴票 / 邀请注册
//    以及需要 TaskAlternative 的平台侧游戏任务模拟
//

#import <Foundation/Foundation.h>
#import "AFTaskModule.h"

NS_ASSUME_NONNULL_BEGIN

@interface AFAntStallTask : AFTaskModule

+ (instancetype)task;

@end

NS_ASSUME_NONNULL_END
