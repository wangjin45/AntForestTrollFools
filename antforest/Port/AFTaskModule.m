//
//  AFTaskModule.m
//  AntForestPort
//

#import "AFTaskModule.h"
#import "AFRpc.h"
#import "AntForestManager.h"

static NSString *const AFTaskLogPrefix = @"[AFTask]";

#pragma mark - AFTaskModule

@interface AFTaskModule ()
@property (nonatomic, copy, readwrite) NSString *identifier;
@property (nonatomic, copy, readwrite) NSString *title;
@property (nonatomic, copy, readwrite) NSString *summary;
@property (nonatomic, copy, readwrite) NSArray<AFField *> *fields;
@property (nonatomic, strong) NSMutableArray<AFField *> *mutableFields;
@property (atomic, assign, readwrite) BOOL isRunning;
@property (atomic, assign, readwrite) NSTimeInterval lastRunTimestamp;
@end

@implementation AFTaskModule

- (instancetype)init {
    // Base-class fallback so the inherited `init` is never a bare NSObject one.
    // Every concrete module overrides this and calls the designated initializer.
    return [self initWithIdentifier:@"unnamed" title:@"未命名模块" summary:@""];
}

- (instancetype)initWithIdentifier:(NSString *)identifier
                             title:(NSString *)title
                           summary:(NSString *)summary {
    self = [super init];
    if (self) {
        _identifier = [identifier copy];
        _title = [title copy];
        _summary = [summary copy];
        _mutableFields = [NSMutableArray array];
        _fields = @[];
        _runInterval = 300.0;
        _isRunning = NO;
        _lastRunTimestamp = 0;
    }
    return self;
}

- (void)declareField:(AFField *)field {
    if (!field || field.key.length == 0) return;
    for (AFField *existing in self.mutableFields) {
        if ([existing.key isEqualToString:field.key]) return;  // idempotent
    }
    [self.mutableFields addObject:field];
    self.fields = [self.mutableFields copy];

    // Publish the declared default so a fresh install reads the intended value
    // instead of NO/0. Without this every sub-switch starts off.
    id defaultValue = nil;
    switch (field.type) {
        case AFFieldTypeBool:
            defaultValue = @(field.defaultValue != 0);
            break;
        case AFFieldTypeInteger:
            defaultValue = @(field.defaultValue);
            break;
        case AFFieldTypeString:
        case AFFieldTypeChoice:
        case AFFieldTypeTimeOfDay:
            defaultValue = field.defaultStringValue;
            break;
    }
    if (defaultValue != nil) {
        [AFConfig registerDefault:defaultValue forModule:self.identifier field:field.key];
    }
}

- (AFConfig *)config {
    return [[AFConfig alloc] initWithModule:self.identifier];
}

- (BOOL)isEnabled {
    return [[self config] boolForKey:@"enabled"];
}

- (void)setEnabled:(BOOL)enabled {
    [[self config] setBool:enabled forKey:@"enabled"];
}

#pragma mark Logging

- (void)addLog:(NSString *)format, ... {
    va_list args;
    va_start(args, format);
    NSString *message = [[NSString alloc] initWithFormat:format arguments:args];
    va_end(args);

    NSString *line = [NSString stringWithFormat:@"%@ %@: %@", AFTaskLogPrefix, self.identifier, message];
    NSLog(@"%@", line);

    // Fan out into the plugin's own log panel so ported modules show up next to
    // the built-in collectors. The panel is main-thread only.
    void (^append)(void) = ^{
        AntForestManager *manager = [AntForestManager sharedInstance];
        if (manager && [manager respondsToSelector:@selector(addLog:)]) {
            [manager addLog:line];
        }
    };
    if ([NSThread isMainThread]) {
        append();
    } else {
        dispatch_async(dispatch_get_main_queue(), append);
    }
}

#pragma mark Run

- (void)performRunWithCompletion:(AFRunCompletion)completion {
    // Subclasses must override. Failing loudly here turns a forgotten override
    // into a visible skipped module rather than a silent hang.
    NSAssert(NO, @"%@ must override performRunWithCompletion:", NSStringFromClass([self class]));
    if (completion) completion(AFRunOutcomeSkipped, @"not implemented");
}

- (void)runWithCompletion:(nullable AFRunCompletion)completion {
    if (self.isRunning) {
        [self addLog:@"上一轮仍在运行，跳过本次"];
        if (completion) completion(AFRunOutcomeSkipped, @"already running");
        return;
    }
    self.isRunning = YES;
    self.lastRunTimestamp = [NSDate date].timeIntervalSince1970;

    // Guarded so a module that calls its completion twice, or a watchdog firing
    // after a late completion, cannot drive two outcomes.
    __block BOOL finished = NO;
    __weak typeof(self) weakSelf = self;

    // A module's steps all bail out on a nil reply, so a run where the transport
    // dropped every request still reached its end and reported `success`. That
    // made the log actively misleading: "完成：success" with nothing done. Take
    // the transport counters here so the outcome can be corrected below.
    AFRpc *rpc = [AFRpc sharedClient];
    NSUInteger respondedAtStart = rpc.respondedCallCount;
    NSUInteger failuresAtStart = rpc.transportFailureCount;
    NSUInteger blockedAtStart = rpc.blockedCallCount;
    NSUInteger unroutableAtStart = rpc.unroutableCallCount;

    AFRunCompletion wrapped = ^(AFRunOutcome outcome, NSString *_Nullable message) {
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf) return;
        @synchronized (strongSelf) {
            if (finished) return;
            finished = YES;
        }
        strongSelf.isRunning = NO;

        if (outcome == AFRunOutcomeSuccess) {
            NSUInteger responded = rpc.respondedCallCount - respondedAtStart;
            NSUInteger failures = rpc.transportFailureCount - failuresAtStart;
            NSUInteger blocked = rpc.blockedCallCount - blockedAtStart;
            NSUInteger unroutable = rpc.unroutableCallCount - unroutableAtStart;
            // A refused or unplaceable request is as much "nothing happened" as a
            // timeout: it was never sent. Counting only timeouts let a module whose
            // every call needed a page that was not open report `success` -- the
            // 2026-12-03 15:15 log shows gameCenter, sesameAlchemy, omegakoiTown,
            // antDodo, antOrchard, antBookRead and antMember.insurance all doing it.
            NSUInteger deadCalls = failures + blocked + unroutable;
            if (responded == 0 && deadCalls > 0) {
                outcome = AFRunOutcomeFailed;
                NSString *reason = rpc.lastTransportError.length ? rpc.lastTransportError : @"无回包";
                NSString *detail;
                if (unroutable > 0 && failures == 0) {
                    // The most useful message of the three: the fix is to open a
                    // page, and the log names which one on the failing calls.
                    detail = [NSString stringWithFormat:
                                 @"%lu 次请求需要对应 H5 页面，当前没有打开", (unsigned long)unroutable];
                } else if (blocked > 0 && failures == 0) {
                    detail = [NSString stringWithFormat:
                                 @"%lu 次请求被熔断拦下：%@", (unsigned long)blocked, reason];
                } else {
                    detail = [NSString stringWithFormat:
                                 @"%lu 次请求全部未通：%@", (unsigned long)deadCalls, reason];
                }
                message = message.length
                    ? [NSString stringWithFormat:@"%@（%@）", message, detail]
                    : detail;
            }
        }

        NSString *outcomeName = @"failed";
        switch (outcome) {
            case AFRunOutcomeSuccess: outcomeName = @"success"; break;
            case AFRunOutcomeSkipped: outcomeName = @"skipped"; break;
            case AFRunOutcomeFatal:   outcomeName = @"fatal";   break;
            case AFRunOutcomeFailed:
            default:                  outcomeName = @"failed";  break;
        }
        if (message.length) {
            [strongSelf addLog:@"%@ (%@)", message, outcomeName];
        } else {
            [strongSelf addLog:@"完成：%@", outcomeName];
        }
        if (completion) completion(outcome, message);
    };

    @try {
        [self performRunWithCompletion:wrapped];
    } @catch (NSException *exception) {
        @synchronized (self) {
            if (!finished) finished = YES;
        }
        self.isRunning = NO;
        [self addLog:@"运行抛出异常：%@", exception.reason ?: exception.name];
        if (completion) completion(AFRunOutcomeFailed, exception.reason ?: @"exception");
    }

    // Watchdog: without this, a module that returns without ever calling its
    // completion stays `isRunning = YES` forever and every later sweep skips it.
    // That would silently disable the module for the rest of the session.
    NSTimeInterval timeout = self.runTimeout > 0 ? self.runTimeout : 900.0;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(timeout * NSEC_PER_SEC)),
                   dispatch_get_global_queue(QOS_CLASS_DEFAULT, 0), ^{
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf) return;
        @synchronized (strongSelf) {
            if (finished) return;
            finished = YES;
        }
        [strongSelf addLog:@"超过 %.0f 秒未回调完成，强制结束本轮（模块未实现完成回调？）", timeout];
        strongSelf.isRunning = NO;
        if (completion) completion(AFRunOutcomeFailed, @"run watchdog timeout");
    });
}

@end

#pragma mark - AFTaskRegistry

@interface AFTaskRegistry ()
@property (nonatomic, strong) NSMutableArray<AFTaskModule *> *mutableModules;
/// `modules` is readonly in the public header; the registry republishes a copy
/// each time it changes, which needs a readwrite redeclaration here.
@property (nonatomic, copy, readwrite) NSArray<AFTaskModule *> *modules;
@property (nonatomic, strong) dispatch_queue_t runQueue;
@property (nonatomic, strong, nullable) NSTimer *schedulerTimer;
@property (atomic, assign) BOOL sweepInFlight;
@end

@implementation AFTaskRegistry

+ (instancetype)sharedRegistry {
    static AFTaskRegistry *registry = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        registry = [[AFTaskRegistry alloc] init];
    });
    return registry;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _mutableModules = [NSMutableArray array];
        _modules = @[];
        _runQueue = dispatch_queue_create("com.antforestport.tasks", DISPATCH_QUEUE_SERIAL);
        _sweepInFlight = NO;
    }
    return self;
}

- (void)registerModule:(AFTaskModule *)module {
    if (!module || module.identifier.length == 0) return;
    @synchronized (self.mutableModules) {
        for (AFTaskModule *existing in self.mutableModules) {
            if ([existing.identifier isEqualToString:module.identifier]) return;
        }
        [self.mutableModules addObject:module];
        self.modules = [self.mutableModules copy];
    }
}

- (nullable AFTaskModule *)moduleWithIdentifier:(NSString *)identifier {
    if (identifier.length == 0) return nil;
    @synchronized (self.mutableModules) {
        for (AFTaskModule *module in self.mutableModules) {
            if ([module.identifier isEqualToString:identifier]) return module;
        }
    }
    return nil;
}

- (void)runDueModules {
    if (self.sweepInFlight) return;
    self.sweepInFlight = YES;

    NSTimeInterval now = [NSDate date].timeIntervalSince1970;
    NSArray<AFTaskModule *> *snapshot;
    @synchronized (self.mutableModules) {
        snapshot = [self.mutableModules copy];
    }

    NSMutableArray<AFTaskModule *> *due = [NSMutableArray array];
    for (AFTaskModule *module in snapshot) {
        if (![module isEnabled]) continue;
        NSTimeInterval interval = module.runInterval > 0 ? module.runInterval : 300.0;
        if (module.lastRunTimestamp > 0 && (now - module.lastRunTimestamp) < interval) continue;
        [due addObject:module];
    }

    if (due.count == 0) {
        self.sweepInFlight = NO;
        return;
    }

    __weak typeof(self) weakSelf = self;
    dispatch_async(self.runQueue, ^{
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf) return;
        dispatch_group_t group = dispatch_group_create();
        for (AFTaskModule *module in due) {
            dispatch_group_enter(group);
            [module runWithCompletion:^(AFRunOutcome outcome, NSString *_Nullable message) {
                dispatch_group_leave(group);
            }];
        }
        // Bounded wait: a module that forgets to call its completion must not
        // wedge the serial run queue forever.
        dispatch_time_t deadline = dispatch_time(DISPATCH_TIME_NOW, (int64_t)(120 * NSEC_PER_SEC));
        if (dispatch_group_wait(group, deadline) != 0) {
            NSLog(@"%@ 本轮仍有模块未回调完成，放弃等待", AFTaskLogPrefix);
        }
        strongSelf.sweepInFlight = NO;
    });
}

- (void)runModuleWithIdentifier:(NSString *)identifier completion:(nullable AFRunCompletion)completion {
    AFTaskModule *module = [self moduleWithIdentifier:identifier];
    if (!module) {
        if (completion) completion(AFRunOutcomeFailed, @"module not registered");
        return;
    }
    __weak typeof(self) weakSelf = self;
    dispatch_async(self.runQueue, ^{
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf) return;
        [module runWithCompletion:completion];
    });
}

#pragma mark Scheduler

- (void)startScheduler {
    if (self.schedulerTimer) return;

    // A 15 s tick keeps the scheduler responsive without burning CPU; each module
    // gates itself on its own `runInterval`.
    __weak typeof(self) weakSelf = self;
    NSTimer *timer = [NSTimer timerWithTimeInterval:15.0 repeats:YES block:^(NSTimer *t) {
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf) return;
        [strongSelf runDueModules];
    }];
    self.schedulerTimer = timer;
    [[NSRunLoop mainRunLoop] addTimer:timer forMode:NSRunLoopCommonModes];
    NSLog(@"%@ scheduler started", AFTaskLogPrefix);
}

- (void)stopScheduler {
    [self.schedulerTimer invalidate];
    self.schedulerTimer = nil;
    NSLog(@"%@ scheduler stopped", AFTaskLogPrefix);
}

@end
