//
//  AFForestSignTask.h
//  AntForestPort
//
//  Port of two sign-in routines from Sesame-GR
//  `model/task/antForest/AntForestV2.java`:
//
//    活力值签到   (vitalitySign)
//    森林七日签到 (queryCommonSign / antiepSign)
//
//  Both are single check-and-sign flows with no local state beyond the daily
//  ledger, so they are a clean slice out of the 319 KB AntForestV2.
//

#import <Foundation/Foundation.h>
#import "AFTaskModule.h"

NS_ASSUME_NONNULL_BEGIN

@interface AFForestSignTask : AFTaskModule

+ (instancetype)task;

@end

NS_ASSUME_NONNULL_END
