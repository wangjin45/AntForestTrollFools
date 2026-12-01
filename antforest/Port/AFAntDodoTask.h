//
//  AFAntDodoTask.h
//  AntForestPort
//
//  Port of the self-contained slice of Sesame-GR
//  `model/task/antDodo/AntDodo.java` (神奇物种).
//
//  Ported:
//    每日抽卡 (queryAnimalStatus + homePage + collect)
//    任务列表：已完成领奖 + 未完成申报 (taskList / finishTask / receiveTaskAward)
//
//  Not ported yet (see docs/PORTING.md):
//    使用道具 / 帮好友收集 / 刮卡 / 生成图鉴勋章 / 赠送好友，
//    以及需要 TaskAlternative 的平台侧游戏任务模拟。
//

#import <Foundation/Foundation.h>
#import "AFTaskModule.h"

NS_ASSUME_NONNULL_BEGIN

@interface AFAntDodoTask : AFTaskModule

+ (instancetype)task;

@end

NS_ASSUME_NONNULL_END
