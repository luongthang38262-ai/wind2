// VCConfig.h — 运行时配置（rootless 下从 App 沙盒 / 越狱域两处读，谁先有谁生效）
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, VCFitMode) {
    VCFitModeFill = 0,   // 铺满裁切（默认，接近相机全屏预览）
    VCFitModeFit  = 1,   // 完整显示 + 黑边
};

FOUNDATION_EXPORT NSString * const VCPrefsDomain;

@interface VCConfig : NSObject

+ (instancetype)shared;

/// 重新读盘；改完 plist 切一次后台再回来就生效
- (void)reload;

@property (nonatomic, readonly) BOOL enabled;
@property (nonatomic, readonly) BOOL mirror;          // 左右翻转
@property (nonatomic, readonly) BOOL loop;            // 循环播放
@property (nonatomic, readonly) NSInteger orientation; // 0=跟随连接，1/3/6/8=强制 EXIF 旋转
@property (nonatomic, readonly) VCFitMode fitMode;
@property (nonatomic, readonly) BOOL replacePreview;  // 预览层盖视频
@property (nonatomic, readonly) BOOL replacePhoto;    // 拍照替换成静帧
@property (nonatomic, readonly) BOOL replaceMovieFile;// 录像整段替换成预置视频
@property (nonatomic, readonly, copy) NSArray<NSString *> *allowBundles;
@property (nonatomic, readonly, copy) NSArray<NSString *> *denyBundles;
@property (nonatomic, readonly, copy, nullable) NSString *videoOverride;

/// 当前进程是否该干活（enabled + bundle 黑白名单，不含素材是否存在的判断）
- (BOOL)active;

/// 实际可读的视频 / 图片路径；找不到返回 nil
- (nullable NSString *)resolveVideoPath;
- (nullable NSString *)resolveImagePath;

/// 首次运行时在 App 沙盒里写一份默认 plist，方便直接编辑
- (void)installDefaultPrefsIfNeeded;

+ (NSArray<NSString *> *)videoCandidates;
+ (NSArray<NSString *> *)imageCandidates;

@end

NS_ASSUME_NONNULL_END
