//
//  AFCharityDonateTask.h
//  AntForestPort
//
//  Port of Sesame-GR `model/task/antSports/AntSports.java` (公益捐步 / 运动币捐赠).
//
//  Ported:
//    今日是否已捐 (queryDonateRecord)
//    项目列表与捐赠 (queryProjectList / donate)
//
//  NOT ported: 捐步本身（donateWalkHome / donateWalkExchange / walkDonateSignInfo
//  等接口在上游未被生成器接受）, and the walk-path features.
//

#import <Foundation/Foundation.h>
#import "AFTaskModule.h"

NS_ASSUME_NONNULL_BEGIN

@interface AFCharityDonateTask : AFTaskModule

+ (instancetype)task;

@end

NS_ASSUME_NONNULL_END
