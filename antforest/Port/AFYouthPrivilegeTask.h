//
//  AFYouthPrivilegeTask.h
//  AntForestPort
//
//  Port of Sesame-GR `model/task/antForest/Privilege.java` (青春特权).
//
//  Both halves of the upstream class are ported, because all four RPCs it needs
//  were generated:
//    青春特权道具任务：双击卡 / 保护罩 / 加速器 三档，向服务端领奖 (youthPrivilege)
//    学生认证签到红包：5 点后按 action 判断是否需要签到 (studentSignInRedEnvelope)
//

#import <Foundation/Foundation.h>
#import "AFTaskModule.h"

NS_ASSUME_NONNULL_BEGIN

@interface AFYouthPrivilegeTask : AFTaskModule

+ (instancetype)task;

@end

NS_ASSUME_NONNULL_END
