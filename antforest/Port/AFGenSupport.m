//
//  AFGenSupport.m
//  AntForestPort
//

#import "AFGenSupport.h"
#import "AntForestManager.h"

#include <stdlib.h>

NSString *AFGenCurrentUserId(void) {
    AntForestManager *manager = [AntForestManager sharedInstance];
    if (!manager) return @"";
    NSString *userId = manager.myUserId;
    return userId.length ? userId : @"";
}

long long AFGenMillis(void) {
    return (long long)([[NSDate date] timeIntervalSince1970] * 1000.0);
}

NSString *AFGenUUID(void) {
    // Java's UUID.toString() is lower case; keep the same shape.
    return [[[NSUUID UUID] UUIDString] lowercaseString];
}

NSString *AFGenUniqueId(void) {
    // Two arc4random() draws give 64 bits, matching the spread of the Java
    // helper this replaces. The local is not named `random` on purpose: stdlib.h
    // declares a function with that name.
    long long suffix = (long long)arc4random() << 32 | (long long)arc4random();
    return [NSString stringWithFormat:@"%lld%lld", AFGenMillis(), suffix];
}

long long AFGenRandomInt(long long minimum, long long maximum) {
    if (maximum <= minimum) return minimum;
    unsigned long long span = (unsigned long long)(maximum - minimum) + 1ULL;
    return minimum + (long long)(arc4random_uniform((uint32_t)MIN(span, 0xFFFFFFFFULL)));
}

double AFGenRandomDouble(void) {
    return (double)arc4random() / 4294967296.0;   // [0, 1)
}

NSString *AFGenJsonRequestArray(NSDictionary *args) {
    if (!args) return @"[]";
    NSArray *wrapped = @[args];
    if (![NSJSONSerialization isValidJSONObject:wrapped]) {
        return @"[]";
    }
    NSData *data = [NSJSONSerialization dataWithJSONObject:wrapped options:0 error:nil];
    if (!data) return @"[]";
    NSString *text = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
    return text ?: @"[]";
}

/// Component-wise numeric comparison of dotted version strings, mirroring
/// `AlipayVersion.compareTo`. Missing components count as zero, so "10.6" equals
/// "10.6.0".
static NSComparisonResult AFCompareVersions(NSString *lhs, NSString *rhs) {
    NSArray<NSString *> *left = [lhs componentsSeparatedByString:@"."];
    NSArray<NSString *> *right = [rhs componentsSeparatedByString:@"."];
    NSUInteger count = MAX(left.count, right.count);
    for (NSUInteger index = 0; index < count; index++) {
        NSInteger a = index < left.count ? left[index].integerValue : 0;
        NSInteger b = index < right.count ? right[index].integerValue : 0;
        if (a < b) return NSOrderedAscending;
        if (a > b) return NSOrderedDescending;
    }
    return NSOrderedSame;
}

NSString *AFGenForestApiVersion(void) {
    NSString *hostVersion = [NSBundle mainBundle].infoDictionary[@"CFBundleShortVersionString"];
    if (hostVersion.length == 0) return @"20250818";

    if (AFCompareVersions(hostVersion, @"10.6.10.8000") == NSOrderedDescending) return @"20250818";
    if (AFCompareVersions(hostVersion, @"10.5.88.8000") == NSOrderedDescending) return @"20240403";
    return @"20230501";
}

NSString *AFGenAntfishUniqueId(void) {
    static NSString *const alphabet = @"abcdefghijklmnopqrstuvwxyz0123456789";
    NSUInteger length = alphabet.length;
    NSMutableString *result = [NSMutableString stringWithCapacity:15];

    for (NSInteger index = 0; index < 8; index++) {
        unichar character = [alphabet characterAtIndex:arc4random_uniform((uint32_t)length)];
        [result appendFormat:@"%C", character];
    }
    [result appendString:@"mql"];
    for (NSInteger index = 0; index < 4; index++) {
        unichar character = [alphabet characterAtIndex:arc4random_uniform((uint32_t)length)];
        [result appendFormat:@"%C", character];
    }
    return [result copy];
}

NSString *AFGenRandomString(long long length) {
    static NSString *const alphabet = @"abcdefghijklmnopqrstuvwxyz0123456789";
    if (length <= 0) return @"";
    if (length > 64) length = 64;   // guard against a bad constant
    NSUInteger alphabetLength = alphabet.length;
    NSMutableString *result = [NSMutableString stringWithCapacity:(NSUInteger)length];
    for (long long index = 0; index < length; index++) {
        unichar character = [alphabet characterAtIndex:arc4random_uniform((uint32_t)alphabetLength)];
        [result appendFormat:@"%C", character];
    }
    return [result copy];
}
