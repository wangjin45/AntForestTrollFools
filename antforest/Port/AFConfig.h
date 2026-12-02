//
//  AFConfig.h
//  AntForestPort
//
//  Declarative configuration for ported task modules.
//
//  Sesame-GR's selling point is that every module describes itself with
//  `Model` / `ModelField` metadata, and the settings screen is generated from
//  that metadata, so adding a feature never requires touching UI code. This is
//  the Objective-C counterpart: a module declares its fields once and gets
//  persistence, validation and a generated settings section for free.
//
//  Storage is NSUserDefaults, namespaced under `AFConfig.<module>.<field>`.
//  Unlike Sesame-GR we deliberately do not mirror `config_v2.json`: there is no
//  config file to migrate on iOS, and NSUserDefaults survives app updates the
//  same way.
//

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, AFFieldType) {
    AFFieldTypeBool = 0,
    AFFieldTypeInteger,
    AFFieldTypeString,
    AFFieldTypeChoice,
    AFFieldTypeTimeOfDay,
};

/// One configurable value belonging to a module.
@interface AFField : NSObject

@property (nonatomic, copy, readonly) NSString *key;
@property (nonatomic, copy, readonly) NSString *title;
@property (nonatomic, copy, readonly, nullable) NSString *detail;
@property (nonatomic, assign, readonly) AFFieldType type;
@property (nonatomic, assign, readonly) NSInteger defaultValue;
@property (nonatomic, copy, readonly, nullable) NSString *defaultStringValue;
@property (nonatomic, copy, readonly, nullable) NSArray<NSString *> *choices;
@property (nonatomic, assign, readonly) NSInteger minimum;
@property (nonatomic, assign, readonly) NSInteger maximum;

+ (instancetype)boolField:(NSString *)key
                    title:(NSString *)title
                   detail:(nullable NSString *)detail
                      def:(BOOL)defaultValue;

+ (instancetype)integerField:(NSString *)key
                       title:(NSString *)title
                      detail:(nullable NSString *)detail
                         def:(NSInteger)defaultValue
                         min:(NSInteger)minimum
                         max:(NSInteger)maximum;

+ (instancetype)stringField:(NSString *)key
                      title:(NSString *)title
                     detail:(nullable NSString *)detail
                        def:(nullable NSString *)defaultValue;

+ (instancetype)choiceField:(NSString *)key
                      title:(NSString *)title
                     detail:(nullable NSString *)detail
                    choices:(NSArray<NSString *> *)choices
                        def:(nullable NSString *)defaultValue;

/// `@"07:30"` style daily wall-clock time. Stored as minutes since midnight.
+ (instancetype)timeField:(NSString *)key
                    title:(NSString *)title
                   detail:(nullable NSString *)detail
                      def:(nullable NSString *)defaultTime;

@end

/// Typed, namespaced read/write access to one module's fields.
@interface AFConfig : NSObject

- (instancetype)initWithModule:(NSString *)moduleIdentifier;

@property (nonatomic, copy, readonly) NSString *moduleIdentifier;

- (BOOL)boolForKey:(NSString *)key;
- (NSInteger)integerForKey:(NSString *)key;
- (NSString *)stringForKey:(NSString *)key;
- (NSString *)timeForKey:(NSString *)key;

- (void)setBool:(BOOL)value forKey:(NSString *)key;
- (void)setInteger:(NSInteger)value forKey:(NSString *)key;
- (void)setString:(nullable NSString *)value forKey:(NSString *)key;
- (void)setTime:(NSString *)value forKey:(NSString *)key;

/// Clamp `value` into the field's declared range, so a corrupted stored value
/// cannot drive a loop into a busy spin.
+ (NSInteger)clampInteger:(NSInteger)value forField:(AFField *)field;

/// Register a declared field's default value.
///
/// `boolForKey:` and friends read NSUserDefaults, which has no entry until the user
/// touches a switch. Without this registry every sub-switch reads as `NO`/`0`, so
/// modules reported `success` while doing nothing internally. AFTaskModule calls this
/// from `declareField:`, so the declared `def:` is what a fresh install sees.
+ (void)registerDefault:(nullable id)value
              forModule:(NSString *)moduleIdentifier
                  field:(NSString *)key;

/// Minutes since midnight, or `NSNotFound` when `time` is not `HH:mm`.
+ (NSInteger)minutesFromTimeString:(nullable NSString *)time;
+ (NSString *)timeStringFromMinutes:(NSInteger)minutes;

@end

/// Per-module "run once per day" bookkeeping, used by modules that must not
/// repeat after a successful run (sign-ins, daily claims).
@interface AFDailyLedger : NSObject

+ (instancetype)sharedLedger;

/// `YES` when `taskKey` has not yet been recorded for the current local day.
- (BOOL)shouldRunTodayForKey:(NSString *)taskKey;

/// Record `taskKey` as done for the current local day.
- (void)markDoneTodayForKey:(NSString *)taskKey;

/// Drop every record. Called when the local day rolls over.
- (void)reset;

@end

NS_ASSUME_NONNULL_END
