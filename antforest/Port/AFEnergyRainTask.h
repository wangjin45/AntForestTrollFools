//
//  AFEnergyRainTask.h
//  AntForestPort
//
//  Port of the energy-rain slice of Sesame-GR
//  `model/task/antForest/AntForestV2.java` (能量雨).
//
//  Ported:
//    查能量雨状态并开局结算 (queryEnergyRainHome / startEnergyRain /
//    energyRainSettlement)
//
//  NOT ported:
//    - 赠送好友能量雨 (queryEnergyRainCanGrantList / grantEnergyRainChance): the
//      upstream build asks the user for a friend list via a settings widget this
//      port has no equivalent of, so there is nothing to drive it.
//    - 结束游戏任务 (checkAndDoEndGameTask) 与 `useEnergyRainCard`.
//

#import <Foundation/Foundation.h>
#import "AFTaskModule.h"

NS_ASSUME_NONNULL_BEGIN

@interface AFEnergyRainTask : AFTaskModule

+ (instancetype)task;

@end

NS_ASSUME_NONNULL_END
