//
//  AFSesameAlchemyTask.h
//  AntForestPort
//
//  Port of the membership-point slice of Sesame-GR
//  `model/task/antMember/SesameAlchemy.java` (芝麻炼金).
//
//  Ported:
//    炼金场景签到 (alchemyQueryCheckIn / zmCheckInCompleteTask, sceneCode "alchemy")
//    芝麻积分宝箱 (queryPointTreasureBox / openPointTreasureBox)
//
//  NOT ported:
//    - 自动炼金循环 (doAlchemyLoop): needs the full 体力/等级/次数上限 state machine
//    - 限时补贴任务 (timeLimitedTask) 与阶段奖励 (claimStageAward)
//    - 金豆线 (goldenBean): overlaps the existing AFGoldenBeanTask module
//

#import <Foundation/Foundation.h>
#import "AFTaskModule.h"

NS_ASSUME_NONNULL_BEGIN

@interface AFSesameAlchemyTask : AFTaskModule

+ (instancetype)task;

@end

NS_ASSUME_NONNULL_END
