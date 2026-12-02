//
//  AFTaskModule.h
//  AntForestPort
//
//  Task-module base class and scheduler.
//
//  Mirrors the shape of Sesame-GR's module framework: every ported feature is a
//  subclass that (1) declares its config fields once and (2) implements a single
//  `performRunWithCompletion:` entry point. The registry owns scheduling, the
//  in-flight guard and log fan-out, so a module never has to manage timers.
//

#import <Foundation/Foundation.h>
#import "AFConfig.h"

NS_ASSUME_NONNULL_BEGIN

/// Result of a module run, reported to the registry for logging/backoff.
typedef NS_ENUM(NSInteger, AFRunOutcome) {
    AFRunOutcomeSuccess = 0,
    AFRunOutcomeSkipped,   ///< nothing to do (already done today, quota spent)
    AFRunOutcomeFailed,    ///< retryable failure
    AFRunOutcomeFatal,     ///< do not retry this session (e.g. not logged in)
};

typedef void (^AFRunCompletion)(AFRunOutcome outcome, NSString *_Nullable message);

@interface AFTaskModule : NSObject

/// Stable identifier used for config namespacing and the daily ledger.
@property (nonatomic, copy, readonly) NSString *identifier;
/// Human-readable name shown in the settings list.
@property (nonatomic, copy, readonly) NSString *title;
/// One-line description of what the module does.
@property (nonatomic, copy, readonly) NSString *summary;
/// Configurable values declared by the module.
@property (nonatomic, copy, readonly) NSArray<AFField *> *fields;

/// Seconds between scheduled runs. Subclasses may override in `init`.
@property (nonatomic, assign) NSTimeInterval runInterval;

/// Hard ceiling for a single run, in seconds (default 900).
///
/// If `performRunWithCompletion:` returns without ever calling its completion,
/// the module would stay `isRunning` forever and every later sweep would skip it
/// -- silently disabling the module for the rest of the session. The watchdog
/// clears that state and reports a failure instead.
@property (nonatomic, assign) NSTimeInterval runTimeout;

- (instancetype)initWithIdentifier:(NSString *)identifier
                             title:(NSString *)title
                           summary:(NSString *)summary;

/// Subclasses override this and call `initWithIdentifier:title:summary:`.
///
/// It is intentionally *not* marked NS_UNAVAILABLE: every module defines its own
/// `-init` (to declare config fields and the run interval) and builds itself with
/// `[[XxxTask alloc] init]`. Marking it unavailable in this header made all 21 of
/// those call sites a compile error.
- (instancetype)init;

/// Register a config field. Call from `init` before returning.
- (void)declareField:(AFField *)field;

/// Convenience accessors bound to this module's namespace.
- (AFConfig *)config;
- (BOOL)isEnabled;
- (void)setEnabled:(BOOL)enabled;

/// `YES` while a run is in flight. The registry never starts a second run.
@property (atomic, assign, readonly) BOOL isRunning;

/// Last time a run started, as a Unix timestamp.
@property (atomic, assign, readonly) NSTimeInterval lastRunTimestamp;

/// Subclasses implement the actual work here. Must always call `completion`.
- (void)performRunWithCompletion:(AFRunCompletion)completion;

/// Called by the registry. Wraps `performRunWithCompletion:` with the in-flight
/// guard, timing, and structured logging.
- (void)runWithCompletion:(nullable AFRunCompletion)completion;

/// Append to both the in-app log panel and the device console.
- (void)addLog:(NSString *)format, ... NS_FORMAT_FUNCTION(1, 2);

@end

#pragma mark - Registry

@interface AFTaskRegistry : NSObject

+ (instancetype)sharedRegistry;

/// Registered modules in registration order.
@property (nonatomic, copy, readonly) NSArray<AFTaskModule *> *modules;

- (void)registerModule:(AFTaskModule *)module;
- (nullable AFTaskModule *)moduleWithIdentifier:(NSString *)identifier;

/// Run every enabled module whose interval has elapsed. Concurrent calls are
/// coalesced.
- (void)runDueModules;

/// Force a run of one module regardless of its interval.
- (void)runModuleWithIdentifier:(NSString *)identifier completion:(nullable AFRunCompletion)completion;

/// Start/stop the repeating scheduler. Safe to call repeatedly.
- (void)startScheduler;
- (void)stopScheduler;

@end

NS_ASSUME_NONNULL_END
