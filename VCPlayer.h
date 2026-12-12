// VCPlayer.h — 预置视频解码 + 造出与真实摄像头帧同格式的 sample buffer
#import <Foundation/Foundation.h>
#import <CoreMedia/CoreMedia.h>
#import <CoreVideo/CoreVideo.h>

NS_ASSUME_NONNULL_BEGIN

@interface VCPlayer : NSObject

+ (instancetype)shared;

/// 素材/配置变了以后调用，下一帧重新开 reader
- (void)invalidate;

/// 用真实帧做模板，返回替换后的 sample buffer（调用方负责 CFRelease）；无素材时返回 NULL
- (nullable CMSampleBufferRef)newBufferLike:(CMSampleBufferRef)real
                            exifOrientation:(NSUInteger)orientation CF_RETURNS_RETAINED;

/// 拍照替换用的 JPEG 数据
- (nullable NSData *)stillJPEG;

@end

NS_ASSUME_NONNULL_END
