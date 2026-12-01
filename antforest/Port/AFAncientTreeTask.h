//
//  AFAncientTreeTask.h
//  AntForestPort
//
//  Port of Sesame-GR `model/task/ancientTree/AncientTree.java` (古树保护).
//
//  Flow, preserved from the Android module:
//    homePage(cityCode) -> districts with userCanProtectTreeNum > 0
//      -> districtDetail(districtCode) -> trees with quota > useQuota
//        -> projectDetail(projectId) -> protect(activityId, projectId, cityCode)
//
//  Request bodies come from the generated AFAncientTreeRpcCall builders, so the
//  wire format matches the Android client exactly.
//

#import <Foundation/Foundation.h>
#import "AFTaskModule.h"

NS_ASSUME_NONNULL_BEGIN

@interface AFAncientTreeTask : AFTaskModule

+ (instancetype)task;

@end

NS_ASSUME_NONNULL_END
