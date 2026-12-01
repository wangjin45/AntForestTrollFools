//
//  AFGameCenterTask.h
//  AntForestPort
//
//  Port of the sign-in / point-ball slice of Sesame-GR
//  `model/task/antMember/GameCenter.java` (游戏中心).
//
//  Ported:
//    每日签到 (querySignInBall / continueSignIn)
//    乐豆一键领取 (queryPointBallList / batchReceivePointBall)
//
//  NOT ported: 平台任务 (doPlatformTasks), 赚现金 P2E 任务与签到与提现
//  (doP2eTasks / doP2eSignIn / doP2eDrawGold), 浮球链路
//  (doP2eCashExchange), and GameCenterMiniGameReporter -- the reporter alone is
//  84 KB of play-duration simulation and needs the platform's game-task state
//  machine. Those are separate rounds of work, not a slice that can be lifted.
//

#import <Foundation/Foundation.h>
#import "AFTaskModule.h"

NS_ASSUME_NONNULL_BEGIN

@interface AFGameCenterTask : AFTaskModule

+ (instancetype)task;

@end

NS_ASSUME_NONNULL_END
