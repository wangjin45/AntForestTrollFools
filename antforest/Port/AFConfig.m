//
//  AFConfig.m
//  AntForestPort
//

#import "AFConfig.h"

static NSString *const AFConfigPrefix = @"AFConfig";

#pragma mark - AFField

@interface AFField ()
@property (nonatomic, copy, readwrite) NSString *key;
@property (nonatomic, copy, readwrite) NSString *title;
@property (nonatomic, copy, readwrite, nullable) NSString *detail;
@property (nonatomic, assign, readwrite) AFFieldType type;
@property (nonatomic, assign, readwrite) NSInteger defaultValue;
@property (nonatomic, copy, readwrite, nullable) NSString *defaultStringValue;
@property (nonatomic, copy, readwrite, nullable) NSArray<NSString *> *choices;
@property (nonatomic, assign, readwrite) NSInteger minimum;
@property (nonatomic, assign, readwrite) NSInteger maximum;

/// Shared initialiser for the `+...Field:` factories. Declared here so the
/// factories above it in the file resolve the real return type instead of
/// falling back to `id` (which would break dot-syntax assignment).
- (instancetype)initWithKey:(NSString *)key
                      title:(NSString *)title
                     detail:(nullable NSString *)detail
                       type:(AFFieldType)type;
@end

@implementation AFField

- (instancetype)initWithKey:(NSString *)key title:(NSString *)title detail:(nullable NSString *)detail type:(AFFieldType)type {
    self = [super init];
    if (self) {
        _key = [key copy];
        _title = [title copy];
        _detail = [detail copy];
        _type = type;
        _minimum = NSIntegerMin;
        _maximum = NSIntegerMax;
    }
    return self;
}

+ (instancetype)boolField:(NSString *)key
                    title:(NSString *)title
                   detail:(nullable NSString *)detail
                      def:(BOOL)defaultValue {
    AFField *field = [[self alloc] initWithKey:key title:title detail:detail type:AFFieldTypeBool];
    field.defaultValue = defaultValue ? 1 : 0;
    field.minimum = 0;
    field.maximum = 1;
    return field;
}

+ (instancetype)integerField:(NSString *)key
                       title:(NSString *)title
                      detail:(nullable NSString *)detail
                         def:(NSInteger)defaultValue
                         min:(NSInteger)minimum
                         max:(NSInteger)maximum {
    AFField *field = [[self alloc] initWithKey:key title:title detail:detail type:AFFieldTypeInteger];
    field.defaultValue = defaultValue;
    field.minimum = minimum;
    field.maximum = maximum;
    return field;
}

+ (instancetype)stringField:(NSString *)key
                      title:(NSString *)title
                     detail:(nullable NSString *)detail
                        def:(nullable NSString *)defaultValue {
    AFField *field = [[self alloc] initWithKey:key title:title detail:detail type:AFFieldTypeString];
    field.defaultStringValue = defaultValue;
    return field;
}

+ (instancetype)choiceField:(NSString *)key
                      title:(NSString *)title
                     detail:(nullable NSString *)detail
                    choices:(NSArray<NSString *> *)choices
                        def:(nullable NSString *)defaultValue {
    AFField *field = [[self alloc] initWithKey:key title:title detail:detail type:AFFieldTypeChoice];
    field.choices = choices ?: @[];
    field.defaultStringValue = defaultValue ?: choices.firstObject;
    return field;
}

+ (instancetype)timeField:(NSString *)key
                    title:(NSString *)title
                   detail:(nullable NSString *)detail
                      def:(nullable NSString *)defaultTime {
    AFField *field = [[self alloc] initWithKey:key title:title detail:detail type:AFFieldTypeTimeOfDay];
    field.defaultStringValue = defaultTime ?: @"07:00";
    field.minimum = 0;
    field.maximum = 24 * 60 - 1;
    return field;
}

@end

#pragma mark - AFConfig

@interface AFConfig ()
@property (nonatomic, copy, readwrite) NSString *moduleIdentifier;
@end

@implementation AFConfig

- (instancetype)initWithModule:(NSString *)moduleIdentifier {
    self = [super init];
    if (self) {
        _moduleIdentifier = [moduleIdentifier copy];
    }
    return self;
}

- (NSString *)storageKeyForKey:(NSString *)key {
    return [NSString stringWithFormat:@"%@.%@.%@", AFConfigPrefix, self.moduleIdentifier, key];
}

#pragma mark - Declared defaults

+ (NSMutableDictionary<NSString *, id> *)defaultRegistry {
    static NSMutableDictionary<NSString *, id> *registry = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        registry = [NSMutableDictionary dictionary];
    });
    return registry;
}

+ (void)registerDefault:(nullable id)value
              forModule:(NSString *)moduleIdentifier
                  field:(NSString *)key {
    if (moduleIdentifier.length == 0 || key.length == 0 || value == nil) return;
    NSString *storageKey = [NSString stringWithFormat:@"%@.%@.%@",
                            AFConfigPrefix, moduleIdentifier, key];
    @synchronized (self) {
        [self defaultRegistry][storageKey] = value;
    }
}

- (nullable id)rawValueForKey:(NSString *)key {
    NSString *storageKey = [self storageKeyForKey:key];
    id stored = [[NSUserDefaults standardUserDefaults] objectForKey:storageKey];
    if (stored != nil) return stored;
    @synchronized ([AFConfig class]) {
        return [AFConfig defaultRegistry][storageKey];
    }
}

- (BOOL)boolForKey:(NSString *)key {
    id value = [self rawValueForKey:key];
    if (value == nil) return NO;
    if ([value isKindOfClass:[NSNumber class]]) return [(NSNumber *)value boolValue];
    if ([value isKindOfClass:[NSString class]]) {
        NSString *s = [(NSString *)value lowercaseString];
        return [s isEqualToString:@"true"] || [s isEqualToString:@"1"] || [s isEqualToString:@"yes"];
    }
    return NO;
}

- (NSInteger)integerForKey:(NSString *)key {
    id value = [self rawValueForKey:key];
    if ([value isKindOfClass:[NSNumber class]]) return [(NSNumber *)value integerValue];
    if ([value isKindOfClass:[NSString class]]) return [(NSString *)value integerValue];
    return 0;
}

- (NSString *)stringForKey:(NSString *)key {
    id value = [self rawValueForKey:key];
    if ([value isKindOfClass:[NSString class]]) return (NSString *)value;
    if ([value isKindOfClass:[NSNumber class]]) return [(NSNumber *)value stringValue];
    return @"";
}

- (NSString *)timeForKey:(NSString *)key {
    NSString *value = [self stringForKey:key];
    return value.length ? value : @"07:00";
}

- (void)setBool:(BOOL)value forKey:(NSString *)key {
    [[NSUserDefaults standardUserDefaults] setBool:value forKey:[self storageKeyForKey:key]];
}

- (void)setInteger:(NSInteger)value forKey:(NSString *)key {
    [[NSUserDefaults standardUserDefaults] setInteger:value forKey:[self storageKeyForKey:key]];
}

- (void)setString:(nullable NSString *)value forKey:(NSString *)key {
    NSString *storageKey = [self storageKeyForKey:key];
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    if (value == nil) {
        [defaults removeObjectForKey:storageKey];
    } else {
        [defaults setObject:value forKey:storageKey];
    }
}

- (void)setTime:(NSString *)value forKey:(NSString *)key {
    // Normalise before persisting so downstream comparisons are cheap.
    NSInteger minutes = [AFConfig minutesFromTimeString:value];
    if (minutes == NSNotFound) {
        [self setString:nil forKey:key];
        return;
    }
    [self setString:[AFConfig timeStringFromMinutes:minutes] forKey:key];
}

+ (NSInteger)clampInteger:(NSInteger)value forField:(AFField *)field {
    if (!field) return value;
    if (value < field.minimum) return field.minimum;
    if (value > field.maximum) return field.maximum;
    return value;
}

+ (NSInteger)minutesFromTimeString:(nullable NSString *)time {
    if (![time isKindOfClass:[NSString class]]) return NSNotFound;
    NSArray<NSString *> *parts = [time componentsSeparatedByString:@":"];
    if (parts.count < 2) return NSNotFound;
    NSInteger hours = [parts[0] integerValue];
    NSInteger minutes = [parts[1] integerValue];
    if (hours < 0 || hours > 23 || minutes < 0 || minutes > 59) return NSNotFound;
    return hours * 60 + minutes;
}

+ (NSString *)timeStringFromMinutes:(NSInteger)minutes {
    NSInteger clamped = MIN(MAX(minutes, 0), 24 * 60 - 1);
    return [NSString stringWithFormat:@"%02ld:%02ld",
            (long)(clamped / 60), (long)(clamped % 60)];
}

@end

#pragma mark - AFDailyLedger

static NSString *const AFDailyLedgerKey = @"AFConfig.dailyLedger";

@interface AFDailyLedger ()
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSString *> *records;
@property (nonatomic, copy) NSString *today;
@end

@implementation AFDailyLedger

+ (instancetype)sharedLedger {
    static AFDailyLedger *ledger = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        ledger = [[AFDailyLedger alloc] init];
    });
    return ledger;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _today = [[self class] currentDayString];
        NSDictionary *stored = [[NSUserDefaults standardUserDefaults] dictionaryForKey:AFDailyLedgerKey];
        _records = [NSMutableDictionary dictionary];
        if ([stored isKindOfClass:[NSDictionary class]]) {
            for (id key in stored) {
                id value = stored[key];
                if ([key isKindOfClass:[NSString class]] && [value isKindOfClass:[NSString class]]) {
                    _records[(NSString *)key] = (NSString *)value;
                }
            }
        }
    }
    return self;
}

+ (NSString *)currentDayString {
    static NSDateFormatter *formatter = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        formatter = [[NSDateFormatter alloc] init];
        formatter.dateFormat = @"yyyy-MM-dd";
        formatter.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
    });
    return [formatter stringFromDate:[NSDate date]];
}

/// Roll the ledger over when the local day changes, so a long-running process
/// does not keep yesterday's "already done" flags.
- (void)refreshDayIfNeededLocked {
    NSString *now = [[self class] currentDayString];
    if ([now isEqualToString:self.today]) return;
    self.today = now;
    [self.records removeAllObjects];
    [[NSUserDefaults standardUserDefaults] removeObjectForKey:AFDailyLedgerKey];
}

- (BOOL)shouldRunTodayForKey:(NSString *)taskKey {
    if (taskKey.length == 0) return YES;
    @synchronized (self) {
        [self refreshDayIfNeededLocked];
        NSString *day = self.records[taskKey];
        return ![self.today isEqualToString:(day ?: @"")];
    }
}

- (void)markDoneTodayForKey:(NSString *)taskKey {
    if (taskKey.length == 0) return;
    @synchronized (self) {
        [self refreshDayIfNeededLocked];
        self.records[taskKey] = self.today;
        [[NSUserDefaults standardUserDefaults] setObject:self.records forKey:AFDailyLedgerKey];
    }
}

- (void)reset {
    @synchronized (self) {
        [self.records removeAllObjects];
        [[NSUserDefaults standardUserDefaults] removeObjectForKey:AFDailyLedgerKey];
    }
}

@end
