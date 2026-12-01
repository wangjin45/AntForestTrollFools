//
//  AFAntOrchardTask.h
//  AntForestPort
//
//  Port of the self-contained slice of Sesame-GR
//  `model/task/antOrchard/AntOrchard.java` (芭芭农场 / 蚂蚁果园).
//
//  Ported:
//    每日肥料包 (extraInfoGet / extraInfoSet)
//    七天签到 (orchardSign)
//    任务列表：已完成领奖 (triggerTbTask) + 未完成申报 (finishTask)
//
//  Not ported yet (see docs/PORTING.md):
//    施肥 / 助农刮卡 / 好友助力 / 抽抽乐 / 游戏时长任务，
//    以及需要 TaskAlternative 的平台侧游戏任务模拟。
//    金豆夺宝已在 `AFGoldenBeanTask` 中单独移植。
//

#import <Foundation/Foundation.h>
#import "AFTaskModule.h"

NS_ASSUME_NONNULL_BEGIN

@interface AFAntOrchardTask : AFTaskModule

+ (instancetype)task;

@end

NS_ASSUME_NONNULL_END
