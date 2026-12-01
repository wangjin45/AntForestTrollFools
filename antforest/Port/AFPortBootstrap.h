//
//  AFPortBootstrap.h
//  AntForestPort
//
//  Single entry point for the ported Sesame-GR modules.
//
//  `PortEntry.m` calls `+install` once, from its `__attribute__((constructor))`
//  install path, after the AntForestManager singleton exists. Everything else
//  (module registration, scheduler startup) is owned here so the injection entry
//  point keeps its existing responsibilities.
//

#import <Foundation/Foundation.h>
#import "AFTaskModule.h"

NS_ASSUME_NONNULL_BEGIN

@interface AFPortBootstrap : NSObject

/// Register every ported module and start the scheduler.
/// Idempotent: repeated calls are no-ops.
+ (void)install;

/// Registered ported modules, in registration order.
+ (NSArray<AFTaskModule *> *)portedModules;

/// Enable or disable a ported module by identifier. Used by the settings UI.
+ (BOOL)setModule:(NSString *)identifier enabled:(BOOL)enabled;

@end

NS_ASSUME_NONNULL_END
