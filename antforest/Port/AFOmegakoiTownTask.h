//
//  AFOmegakoiTownTask.h
//  AntForestPort
//
//  Port of Sesame-GR `model/task/omegakoiTown/OmegakoiTown.java` (小镇).
//
//  The whole upstream module is three steps and every operation it needs is in
//  the generated catalog, so this is a complete port rather than a slice:
//    小镇任务领奖 (getUserTasks / triggerTaskReward)
//    每日签到 (getSignInStatus / signIn)
//    收取房屋产出 (houseProduct / collect)
//

#import <Foundation/Foundation.h>
#import "AFTaskModule.h"

NS_ASSUME_NONNULL_BEGIN

@interface AFOmegakoiTownTask : AFTaskModule

+ (instancetype)task;

@end

NS_ASSUME_NONNULL_END
