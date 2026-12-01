//
//  AFAntOceanTask.h
//  AntForestPort
//
//  Port of the task slice of Sesame-GR
//  `model/task/antOcean/AntOcean.java` (神奇海洋).
//
//  Ported:
//    海洋任务列表：已完成领奖 + 未完成申报 (queryTaskList / finishTask /
//    receiveTaskAward)
//    海洋答题任务 (getQuestion / submitAnswer)
//    神秘海洋摸鱼 (antfishStatus / drawFish / antfishHomepage / antfishTouchfish)
//    摸鱼证书兑换 (queryProjectDetail / exchangeProject)
//    复刻海域 (queryReplicaHome / collectReplicaAsset / unLockReplicaPhase /
//    queryReplicaTaskList / receiveReplicaTaskAward)
//
//  Not ported yet (see docs/PORTING.md and docs/REMAINING.md):
//    清理海域 / 海域排行 / 万能拼图，
//    以及需要 TaskAlternative 的平台侧游戏任务模拟。
//

#import <Foundation/Foundation.h>
#import "AFTaskModule.h"

NS_ASSUME_NONNULL_BEGIN

@interface AFAntOceanTask : AFTaskModule

+ (instancetype)task;

@end

NS_ASSUME_NONNULL_END
