//
//  AFAntSportsTask.h
//  AntForestPort
//
//  Port of the 文体中心 (tiyubiz) slice of Sesame-GR
//  `model/task/antSports/AntSports.java` (蚂蚁运动).
//
//  Ported:
//    每日任务组申报 (userTaskGroupQuery -> userTaskComplete)
//    已完成任务领奖 (userTaskRightsReceive)
//
//  Not ported yet (see docs/PORTING.md):
//    同步步数 / 行走路线 / 俱乐部 / 公益捐赠 / 商城兑换，
//    以及需要 TaskAlternative 的平台侧游戏任务模拟。
//

#import <Foundation/Foundation.h>
#import "AFTaskModule.h"

NS_ASSUME_NONNULL_BEGIN

@interface AFAntSportsTask : AFTaskModule

+ (instancetype)task;

@end

NS_ASSUME_NONNULL_END
