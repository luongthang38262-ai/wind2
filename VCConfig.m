// VCConfig.m
#import "VCConfig.h"
#import <UIKit/UIKit.h>

NSString * const VCPrefsDomain = @"com.zd.vcamrootless";

static NSString * const kSandboxPrefs = @"Library/Preferences/com.zd.vcamrootless.plist";

#pragma mark - plist 读取

static NSDictionary *VCLoadPrefs(void) {
    NSMutableDictionary *merged = [NSMutableDictionary dictionary];
    NSArray<NSString *> *paths = @[
        // 越狱域（Dopamine 会给注入进程放开这条路径的读权限）
        @"/var/mobile/Library/Preferences/com.zd.vcamrootless.plist",
        @"/var/jb/var/mobile/Library/Preferences/com.zd.vcamrootless.plist",
        // App 沙盒（一定读得到，用 Filza 塞进容器即可）
        [NSHomeDirectory() stringByAppendingPathComponent:kSandboxPrefs],
    ];
    for (NSString *p in paths) {
        NSDictionary *d = [NSDictionary dictionaryWithContentsOfFile:p];
        if (d.count) [merged addEntriesFromDictionary:d];
        if (d.count) NSLog(@"[vcam] 读到配置 %@", p);
    }
    return merged;
}

static BOOL VCBool(NSDictionary *d, NSString *key, BOOL def) {
    id v = d[key];
    if (!v) return def;
    if ([v isKindOfClass:[NSNumber class]]) return [v boolValue];
    if ([v isKindOfClass:[NSString class]]) {
        NSString *s = [v lowercaseString];
        return [s isEqualToString:@"1"] || [s isEqualToString:@"true"] || [s isEqualToString:@"yes"];
    }
    return def;
}

static NSInteger VCInt(NSDictionary *d, NSString *key, NSInteger def) {
    id v = d[key];
    if ([v isKindOfClass:[NSNumber class]] || [v isKindOfClass:[NSString class]]) return [v integerValue];
    return def;
}

static NSString *VCStr(NSDictionary *d, NSString *key) {
    id v = d[key];
    if ([v isKindOfClass:[NSString class]] && [v length]) return v;
    return nil;
}

static NSArray<NSString *> *VCArr(NSDictionary *d, NSString *key) {
    id v = d[key];
    if (![v isKindOfClass:[NSArray class]]) return @[];
    NSMutableArray *out = [NSMutableArray array];
    for (id e in (NSArray *)v) if ([e isKindOfClass:[NSString class]]) [out addObject:e];
    return out;
}

#pragma mark -

@interface VCConfig () {
    BOOL _videoScanned;
    BOOL _imageScanned;
    NSString *_cachedVideo;
    NSString *_cachedImage;
}
@end

@implementation VCConfig

+ (instancetype)shared {
    static VCConfig *s;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        s = [VCConfig new];
        [s installDefaultPrefsIfNeeded];
        [s reload];
    });
    return s;
}

+ (NSArray<NSString *> *)videoCandidates {
    NSString *home = NSHomeDirectory();
    return @[
        [home stringByAppendingPathComponent:@"tmp/vcam.mp4"],
        [home stringByAppendingPathComponent:@"Documents/vcam.mp4"],
        [home stringByAppendingPathComponent:@"Library/Caches/vcam.mp4"],
        // 越狱域，部分引导下注入进程也读得到，放这儿省事
        @"/var/mobile/Media/VCam/vcam.mp4",
        @"/var/mobile/Library/VCam/vcam.mp4",
        @"/var/jb/var/mobile/Media/VCam/vcam.mp4",
    ];
}

+ (NSArray<NSString *> *)imageCandidates {
    NSString *home = NSHomeDirectory();
    NSMutableArray *out = [NSMutableArray array];
    NSArray *dirs = @[
        [home stringByAppendingPathComponent:@"tmp"],
        [home stringByAppendingPathComponent:@"Documents"],
        [home stringByAppendingPathComponent:@"Library/Caches"],
        @"/var/mobile/Media/VCam",
        @"/var/mobile/Library/VCam",
    ];
    for (NSString *dir in dirs) {
        for (NSString *name in @[@"vcam.jpg", @"vcam.jpeg", @"vcam.png"]) {
            [out addObject:[dir stringByAppendingPathComponent:name]];
        }
    }
    return out;
}

- (void)installDefaultPrefsIfNeeded {
    NSString *path = [NSHomeDirectory() stringByAppendingPathComponent:kSandboxPrefs];
    if ([[NSFileManager defaultManager] fileExistsAtPath:path]) return;
    NSString *dir = [path stringByDeletingLastPathComponent];
    [[NSFileManager defaultManager] createDirectoryAtPath:dir
                              withIntermediateDirectories:YES
                                               attributes:nil
                                                    error:NULL];
    NSDictionary *defaults = @{
        @"Enabled"           : @YES,
        @"Mirror"            : @NO,
        @"Loop"              : @YES,
        @"Orientation"       : @0,
        @"FitMode"           : @0,
        @"ReplacePreview"    : @YES,
        @"ReplacePhoto"      : @YES,
        @"ReplaceMovieFile"  : @NO,
        @"AllowBundles"      : @[],
        @"DenyBundles"       : @[],
        @"VideoPath"         : @"",
    };
    if ([defaults writeToFile:path atomically:YES]) {
        NSLog(@"[vcam] 已生成默认配置 %@", path);
    }
}

- (void)reload {
    _videoScanned = NO;
    _imageScanned = NO;
    _cachedVideo = nil;
    _cachedImage = nil;

    NSDictionary *d = VCLoadPrefs();

    _enabled          = VCBool(d, @"Enabled", YES);
    _mirror           = VCBool(d, @"Mirror", NO);
    _loop             = VCBool(d, @"Loop", YES);
    _orientation      = VCInt(d, @"Orientation", 0);
    _fitMode          = (VCInt(d, @"FitMode", 0) == 1) ? VCFitModeFit : VCFitModeFill;
    _replacePreview   = VCBool(d, @"ReplacePreview", YES);
    _replacePhoto     = VCBool(d, @"ReplacePhoto", YES);
    _replaceMovieFile = VCBool(d, @"ReplaceMovieFile", NO);
    _allowBundles     = VCArr(d, @"AllowBundles");
    _denyBundles      = VCArr(d, @"DenyBundles");
    _videoOverride    = VCStr(d, @"VideoPath");
}

- (BOOL)active {
    if (!_enabled) return NO;
    NSString *bid = [NSBundle mainBundle].bundleIdentifier;
    if (bid.length == 0) return NO;
    if ([_denyBundles containsObject:bid]) return NO;
    if (_allowBundles.count > 0 && ![_allowBundles containsObject:bid]) return NO;
    return YES;
}

- (NSString *)resolveVideoPath {
    // 预览层每轮 layout 都会问一次，路径扫盘只做一次，前台刷新时重扫
    if (!_videoScanned) {
        _videoScanned = YES;
        NSFileManager *fm = [NSFileManager defaultManager];
        NSString *found = nil;
        if (_videoOverride.length && [fm fileExistsAtPath:_videoOverride]) {
            found = _videoOverride;
        }
        if (!found) {
            for (NSString *p in [VCConfig videoCandidates]) {
                if ([fm fileExistsAtPath:p]) { found = p; break; }
            }
        }
        _cachedVideo = found;
        if (found) NSLog(@"[vcam] 视频源 %@", found);
    }
    return _cachedVideo;
}

- (NSString *)resolveImagePath {
    if (!_imageScanned) {
        _imageScanned = YES;
        NSFileManager *fm = [NSFileManager defaultManager];
        NSString *found = nil;
        for (NSString *p in [VCConfig imageCandidates]) {
            if ([fm fileExistsAtPath:p]) { found = p; break; }
        }
        _cachedImage = found;
        if (found) NSLog(@"[vcam] 静图源 %@", found);
    }
    return _cachedImage;
}

@end
