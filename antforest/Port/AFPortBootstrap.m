//
//  AFPortBootstrap.m
//  AntForestPort
//

#import "AFPortBootstrap.h"
#import "AFGoldenBeanTask.h"
#import "AFAncientTreeTask.h"
#import "AFAntInsuranceTask.h"
#import "AFAntBookReadTask.h"
#import "AFAntFarmTask.h"
#import "AFConsumeGoldTask.h"
#import "AFAntStallTask.h"
#import "AFAntOrchardTask.h"
#import "AFAntDodoTask.h"
#import "AFAntSportsTask.h"
#import "AFOmegakoiTownTask.h"
#import "AFAntOceanTask.h"
#import "AFGreenFinanceTask.h"
#import "AFMerchantServiceTask.h"
#import "AFSesameAlchemyTask.h"
#import "AFGameCenterTask.h"
#import "AFYouthPrivilegeTask.h"
#import "AFWhackMoleTask.h"
#import "AFEnergyRainTask.h"
#import "AFForestSignTask.h"
#import "AFCharityDonateTask.h"
#import "AFRpc.h"

static NSString *const AFBootstrapLogPrefix = @"[AFPort]";

@implementation AFPortBootstrap

+ (void)install {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        [self performInstall];
    });
}

+ (void)performInstall {
    AFTaskRegistry *registry = [AFTaskRegistry sharedRegistry];

    // Each ported Sesame-GR feature is registered here. Adding a module means
    // writing the subclass and adding one line, mirroring how Sesame-GR modules
    // self-register.
    [registry registerModule:[AFGoldenBeanTask task]];
    [registry registerModule:[AFAncientTreeTask task]];
    [registry registerModule:[AFAntInsuranceTask task]];
    [registry registerModule:[AFAntBookReadTask task]];
    [registry registerModule:[AFAntFarmTask task]];
    [registry registerModule:[AFConsumeGoldTask task]];
    [registry registerModule:[AFAntStallTask task]];
    [registry registerModule:[AFAntOrchardTask task]];
    [registry registerModule:[AFAntDodoTask task]];
    [registry registerModule:[AFAntSportsTask task]];
    [registry registerModule:[AFOmegakoiTownTask task]];
    [registry registerModule:[AFAntOceanTask task]];
    [registry registerModule:[AFGreenFinanceTask task]];
    [registry registerModule:[AFMerchantServiceTask task]];
    [registry registerModule:[AFSesameAlchemyTask task]];
    [registry registerModule:[AFGameCenterTask task]];
    [registry registerModule:[AFYouthPrivilegeTask task]];
    [registry registerModule:[AFWhackMoleTask task]];
    [registry registerModule:[AFEnergyRainTask task]];
    [registry registerModule:[AFForestSignTask task]];
    [registry registerModule:[AFCharityDonateTask task]];

    NSArray<AFTaskModule *> *modules = registry.modules;
    NSMutableString *identifiers = [NSMutableString string];
    for (AFTaskModule *module in modules) {
        if (identifiers.length) [identifiers appendString:@", "];
        [identifiers appendString:module.identifier];
        [identifiers appendFormat:@"(%@)", module.isEnabled ? @"on" : @"off"];
    }

    NSLog(@"%@ installed: %lu module(s) [%@] transport=%@ (native=%d legacy=%d)",
          AFBootstrapLogPrefix,
          (unsigned long)modules.count,
          identifiers.length ? identifiers : @"none",
          [[AFRpc sharedClient] transportDescription],
          [[AFRpc sharedClient] hasNativeDispatch] ? 1 : 0,
          [[AFRpc sharedClient] hasLegacyFallback] ? 1 : 0);

    // The H5 container creates its first bridge only after a page loads, so the
    // scheduler is started on a delay instead of racing app launch.
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(10 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        [registry startScheduler];
    });
}

+ (NSArray<AFTaskModule *> *)portedModules {
    return [AFTaskRegistry sharedRegistry].modules;
}

+ (BOOL)setModule:(NSString *)identifier enabled:(BOOL)enabled {
    AFTaskModule *module = [[AFTaskRegistry sharedRegistry] moduleWithIdentifier:identifier];
    if (!module) return NO;
    [module setEnabled:enabled];
    NSLog(@"%@ module %@ -> %@", AFBootstrapLogPrefix, identifier, enabled ? @"on" : @"off");
    return YES;
}

@end
