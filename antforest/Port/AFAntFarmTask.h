//
//  AFAntFarmTask.h
//  AntForestPort
//
//  Port of the feed-task slice of Sesame-GR `model/task/antFarm/AntFarm.java`.
//
//  AntFarm.java is ~250 KB and its main loop is entangled with chicken-kitchen
//  cooking, family/competition/donation sub-games and TaskAlternative's game
//  blacklist machinery. This module intentionally ports only the self-contained
//  slice that needs none of that:
//
//    listFarmTask -> signList (每日签到)
//                 -> farmTaskList (申报未完成任务 / 领取已完成任务奖励)
//
//  Not ported yet (see docs/PORTING.md §5):
//    - 打扫鸡屎 (needs syncAnimalStatus, which itself needs the farmId chain)
//    - 小鸡厨房 / 大厨 (ChickenKitchen, 50 KB)
//    - 游戏任务平台模拟 (TaskAlternative, 85 KB)
//    - 家庭 / 竞赛 / 捐赠 / 商城
//

#import <Foundation/Foundation.h>
#import "AFTaskModule.h"

NS_ASSUME_NONNULL_BEGIN

@interface AFAntFarmTask : AFTaskModule

+ (instancetype)task;

@end

NS_ASSUME_NONNULL_END
