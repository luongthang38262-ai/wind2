// VCPlayer.m
//
// 关键点（踩过的坑都在注释里）：
//  1. 输出像素格式跟随真实帧，而不是一律 BGRA —— App 若用 videoSettings 指定了 420v，
//     给 BGRA 会让它按 420v 去读、花屏或直接丢帧。
//  2. PTS / duration 沿用真实帧，绝不自己造时间轴，否则微信/抖音这类会判"帧时间戳异常"丢帧。
//  3. 帧推进用挂钟时间取源视频对应时刻，而不是"来一帧取一帧"，否则源 24fps、相机 30fps 时越跑越快。
//  4. 解码尺寸只缩不放，且按源自身的宽高比，避免 outputSettings 强设宽高把竖屏视频压扁。
#import "VCPlayer.h"
#import "VCConfig.h"

#import <AVFoundation/AVFoundation.h>
#import <CoreImage/CoreImage.h>
#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import <ImageIO/ImageIO.h>
#import <math.h>

static NSString * const kTag = @"[vcam]";

#pragma mark - 像素缓冲池

typedef struct {
    size_t w, h;
    OSType fmt;
    CVPixelBufferPoolRef pool;
} VCPoolSlot;

static VCPoolSlot gSlots[6];
static int gSlotCount = 0;
static NSLock *gSlotLock = nil;

static NSLock *VCSlotLock(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{ gSlotLock = [NSLock new]; });
    return gSlotLock;
}

static CVPixelBufferPoolRef VCCopyPool(size_t w, size_t h, OSType fmt) {
    NSLock *lock = VCSlotLock();
    [lock lock];
    for (int i = 0; i < gSlotCount; i++) {
        if (gSlots[i].w == w && gSlots[i].h == h && gSlots[i].fmt == fmt) {
            CVPixelBufferPoolRef p = (CVPixelBufferPoolRef)CFRetain(gSlots[i].pool);
            [lock unlock];
            return p;
        }
    }
    [lock unlock];

    NSDictionary *attrs = @{
        (id)kCVPixelBufferPixelFormatTypeKey     : @(fmt),
        (id)kCVPixelBufferWidthKey               : @(w),
        (id)kCVPixelBufferHeightKey              : @(h),
        (id)kCVPixelBufferBytesPerRowAlignmentKey: @(64),
        (id)kCVPixelBufferIOSurfacePropertiesKey : @{},
    };
    CVPixelBufferPoolRef pool = NULL;
    if (CVPixelBufferPoolCreate(kCFAllocatorDefault, NULL, (__bridge CFDictionaryRef)attrs, &pool) != kCVReturnSuccess || !pool) {
        return NULL;
    }

    [lock lock];
    if (gSlotCount < 6) {
        gSlots[gSlotCount].w = w;
        gSlots[gSlotCount].h = h;
        gSlots[gSlotCount].fmt = fmt;
        gSlots[gSlotCount].pool = (CVPixelBufferPoolRef)CFRetain(pool);
        gSlotCount++;
    }
    [lock unlock];
    return pool;
}

#pragma mark - 渲染

static CGColorSpaceRef VCSRGB(void) {
    static CGColorSpaceRef cs;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ cs = CGColorSpaceCreateWithName(kCGColorSpaceSRGB); });
    return cs;
}

static CVPixelBufferRef VCRender(CVPixelBufferRef src, size_t w, size_t h, OSType fmt,
                                 NSUInteger orientation, BOOL mirror, VCFitMode mode, CIContext *ctx) {
    if (w < 2 || h < 2) return NULL;
    CVPixelBufferPoolRef pool = VCCopyPool(w, h, fmt);
    if (!pool) return NULL;
    CVPixelBufferRef dst = NULL;
    CVReturn r = CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &dst);
    CFRelease(pool);
    if (r != kCVReturnSuccess || !dst) return NULL;

    @try {
        CIImage *img = [CIImage imageWithCVPixelBuffer:src];
        if (!img) { CVPixelBufferRelease(dst); return NULL; }

        if (orientation >= 1 && orientation <= 8 && orientation != 1) {
            img = [img imageByApplyingOrientation:(CGImagePropertyOrientation)orientation];
        }

        CGRect ext = img.extent;
        if (ext.size.width < 1 || ext.size.height < 1) { CVPixelBufferRelease(dst); return NULL; }

        CGFloat sx = (CGFloat)w / ext.size.width;
        CGFloat sy = (CGFloat)h / ext.size.height;
        CGFloat s  = (mode == VCFitModeFit) ? MIN(sx, sy) : MAX(sx, sy);

        CGAffineTransform t = CGAffineTransformMakeScale(s, s);
        CGRect scaled = CGRectApplyAffineTransform(ext, t);
        CGFloat dx = ((CGFloat)w - scaled.size.width)  * 0.5;
        CGFloat dy = ((CGFloat)h - scaled.size.height) * 0.5;
        t = CGAffineTransformConcat(t, CGAffineTransformMakeTranslation(dx, dy));
        img = [img imageByApplyingTransform:t];

        CGRect box = CGRectMake(0, 0, (CGFloat)w, (CGFloat)h);
        CIImage *black = [[CIImage imageWithColor:[CIColor colorWithRed:0 green:0 blue:0 alpha:1]]
                          imageByCroppingToRect:box];
        img = [img imageByCompositingOverImage:black];

        if (mirror) {
            // x' = w - x
            CGAffineTransform m = CGAffineTransformMakeScale(-1, 1);
            m = CGAffineTransformConcat(m, CGAffineTransformMakeTranslation((CGFloat)w, 0));
            img = [img imageByApplyingTransform:m];
        }

        [ctx render:img toCVPixelBuffer:dst bounds:box colorSpace:VCSRGB()];
    } @catch (__unused NSException *e) {
        CVPixelBufferRelease(dst);
        return NULL;
    }
    return dst;
}

#pragma mark - 帧

@interface VCPlayerFrame : NSObject
@property (nonatomic) double pts;
@property (nonatomic) CVPixelBufferRef buffer;
@end

@implementation VCPlayerFrame
- (void)dealloc {
    if (_buffer) CVPixelBufferRelease(_buffer);
}
@end

#pragma mark -

@implementation VCPlayer {
    AVAsset *_asset;
    NSString *_assetPath;
    AVAssetReader *_reader;
    AVAssetReaderTrackOutput *_trackOut;
    NSMutableArray<VCPlayerFrame *> *_queue;
    CIContext *_ci;
    CVPixelBufferRef _frozen;      // 非循环播完后的定格帧
    CVPixelBufferRef _imageFrame;  // 静图模式缓存
    NSString *_imageSourcePath;
    double _duration;
    double _clockStart;
    double _cursor;
    BOOL _eof;
    CGSize _decodeSize;
    BOOL _warnedMissing;
}

+ (instancetype)shared {
    static VCPlayer *s;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ s = [VCPlayer new]; });
    return s;
}

- (instancetype)init {
    if ((self = [super init])) {
        _queue = [NSMutableArray array];
        _ci = [CIContext contextWithOptions:@{ kCIContextWorkingColorSpace : (id)kCFNull }];
        _cursor = -1;
    }
    return self;
}

#pragma mark 生命周期

- (void)invalidate {
    @synchronized (self) {
        [self stopReader];
        _asset = nil;
        _assetPath = nil;
        _duration = 0;
        _clockStart = 0;
        _cursor = -1;
        if (_frozen) { CVPixelBufferRelease(_frozen); _frozen = NULL; }
        if (_imageFrame) { CVPixelBufferRelease(_imageFrame); _imageFrame = NULL; }
        _imageSourcePath = nil;
        _warnedMissing = NO;
    }
}

- (void)stopReader {
    if (_reader) { [_reader cancelReading]; _reader = nil; }
    _trackOut = nil;
    [_queue removeAllObjects];
    _eof = NO;
    _cursor = -1;
    _decodeSize = CGSizeZero;
}

- (void)freeze:(CVPixelBufferRef)px {
    if (_frozen == px) return;
    if (_frozen) CVPixelBufferRelease(_frozen);
    _frozen = px ? (CVPixelBufferRef)CFRetain(px) : NULL;
}

#pragma mark 源

- (BOOL)ensureAsset {
    NSString *path = [[VCConfig shared] resolveVideoPath];
    if (!path) {
        if (!_warnedMissing) {
            _warnedMissing = YES;
            NSLog(@"%@ 没找到视频，候选路径：%@", kTag, [VCConfig videoCandidates]);
        }
        return NO;
    }
    if (_asset && [_assetPath isEqualToString:path]) return YES;

    [self stopReader];
    _asset = nil;
    _assetPath = nil;

    AVURLAsset *asset = [AVURLAsset URLAssetWithURL:[NSURL fileURLWithPath:path]
                                            options:@{ AVURLAssetPreferPreciseDurationAndTimingKey : @YES }];
    double dur = CMTimeGetSeconds(asset.duration);
    if (!isfinite(dur) || dur <= 0.02) {
        NSLog(@"%@ 时长无效(%.3f) %@", kTag, dur, path);
        return NO;
    }
    _asset = asset;
    _assetPath = path;
    _duration = dur;
    NSLog(@"%@ 载入 %@ 时长 %.2fs", kTag, path, dur);
    return YES;
}

- (BOOL)startReaderWithSize:(CGSize)size {
    if (!_asset) return NO;
    AVAssetTrack *track = [[_asset tracksWithMediaType:AVMediaTypeVideo] firstObject];
    if (!track) { NSLog(@"%@ 无视频轨", kTag); return NO; }

    NSError *err = nil;
    AVAssetReader *reader = [AVAssetReader assetReaderWithAsset:_asset error:&err];
    if (!reader) { NSLog(@"%@ reader 创建失败 %@", kTag, err); return NO; }

    NSMutableDictionary *settings = [@{
        (id)kCVPixelBufferPixelFormatTypeKey     : @(kCVPixelFormatType_32BGRA),
        (id)kCVPixelBufferIOSurfacePropertiesKey : @{},
    } mutableCopy];

    // 只缩不放，且保持源自身宽高比（naturalSize 是未旋转尺寸，正好对应解码输出）
    CGSize nat = track.naturalSize;
    if (nat.width >= 2 && nat.height >= 2 && size.width >= 2) {
        CGFloat k = MIN(1.0, size.width / nat.width);
        if (k < 0.999) {
            settings[(id)kCVPixelBufferWidthKey]  = @((NSInteger)lround(nat.width  * k));
            settings[(id)kCVPixelBufferHeightKey] = @((NSInteger)lround(nat.height * k));
        }
    }

    AVAssetReaderTrackOutput *out = [AVAssetReaderTrackOutput assetReaderTrackOutputWithTrack:track
                                                                               outputSettings:settings];
    out.alwaysCopiesSampleData = NO;
    if (![reader canAddOutput:out]) { NSLog(@"%@ 无法挂输出", kTag); return NO; }
    [reader addOutput:out];
    if (![reader startReading]) { NSLog(@"%@ startReading 失败 %@", kTag, reader.error); return NO; }

    _reader = reader;
    _trackOut = out;
    _decodeSize = size;
    _eof = NO;
    _cursor = -1;
    _clockStart = CACurrentMediaTime();
    return YES;
}

- (BOOL)prepareWithSize:(CGSize)size {
    if (![self ensureAsset]) return NO;
    VCConfig *cfg = [VCConfig shared];
    if (_reader) {
        if (CGSizeEqualToSize(_decodeSize, size)) {
            if (!_eof) return YES;
            if (!cfg.loop && _queue.count == 0) return YES;   // 已播完，定格
            [self stopReader];
        } else {
            [self stopReader];
        }
    }
    return [self startReaderWithSize:size];
}

- (BOOL)fillQueue {
    if (!_reader || _eof) return _queue.count > 0;
    while (_queue.count < 3) {
        CMSampleBufferRef sb = [_trackOut copyNextSampleBuffer];
        if (!sb) {
            _eof = YES;
            if (_reader.status == AVAssetReaderStatusFailed) {
                NSLog(@"%@ 解码失败 %@", kTag, _reader.error);
            }
            break;
        }
        CVPixelBufferRef px = CMSampleBufferGetImageBuffer(sb);
        CMTime pts = CMSampleBufferGetPresentationTimeStamp(sb);
        if (px && CMTIME_IS_VALID(pts)) {
            VCPlayerFrame *f = [VCPlayerFrame new];
            f.pts = CMTimeGetSeconds(pts);
            f.buffer = (CVPixelBufferRef)CFRetain(px);
            [_queue addObject:f];
        }
        CFRelease(sb);
    }
    return _queue.count > 0;
}

- (double)sourceTime {
    if (_duration <= 0.02) return 0;
    double now = CACurrentMediaTime();
    if (_clockStart <= 0) { _clockStart = now; return 0; }
    double e = now - _clockStart;
    if ([VCConfig shared].loop) return fmod(e, _duration);
    return MIN(e, MAX(0.0, _duration - 0.05));
}

- (CVPixelBufferRef)copySourceFrameWithSize:(CGSize)size {
    VCConfig *cfg = [VCConfig shared];

    for (int attempt = 0; attempt < 3; attempt++) {
        if (![self prepareWithSize:size]) break;

        double t = [self sourceTime];
        if (_cursor >= 0 && t + 0.25 < _cursor) {     // 循环回绕 / seek 倒退
            [self stopReader];
            [self startReaderWithSize:size];
            continue;
        }

        [self fillQueue];
        while (_queue.count >= 2 && _queue[1].pts <= t) {
            [_queue removeObjectAtIndex:0];
        }

        VCPlayerFrame *f = _queue.firstObject;
        if (f) {
            _cursor = f.pts;
            [self freeze:f.buffer];
            return (CVPixelBufferRef)CFRetain(f.buffer);
        }

        if (_eof) {
            if (cfg.loop) {
                [self stopReader];
                [self startReaderWithSize:size];
                continue;
            }
            break;
        }
    }

    if (_frozen) return (CVPixelBufferRef)CFRetain(_frozen);
    return [self copyImageFrame];
}

- (CVPixelBufferRef)copyImageFrame {
    NSString *path = [[VCConfig shared] resolveImagePath];
    if (!path) return NULL;

    if (!_imageFrame || ![_imageSourcePath isEqualToString:path]) {
        UIImage *ui = [UIImage imageWithContentsOfFile:path];
        if (!ui.CGImage) return NULL;
        size_t w = CGImageGetWidth(ui.CGImage);
        size_t h = CGImageGetHeight(ui.CGImage);
        if (w < 2 || h < 2) return NULL;

        CVPixelBufferRef px = NULL;
        NSDictionary *attrs = @{
            (id)kCVPixelBufferPixelFormatTypeKey     : @(kCVPixelFormatType_32BGRA),
            (id)kCVPixelBufferWidthKey               : @(w),
            (id)kCVPixelBufferHeightKey              : @(h),
            (id)kCVPixelBufferBytesPerRowAlignmentKey: @(64),
            (id)kCVPixelBufferIOSurfacePropertiesKey : @{},
        };
        if (CVPixelBufferCreate(kCFAllocatorDefault, w, h, kCVPixelFormatType_32BGRA,
                                (__bridge CFDictionaryRef)attrs, &px) != kCVReturnSuccess) {
            return NULL;
        }
        CIImage *ci = [CIImage imageWithCGImage:ui.CGImage];
        @try {
            [_ci render:ci toCVPixelBuffer:px bounds:CGRectMake(0, 0, w, h) colorSpace:VCSRGB()];
        } @catch (__unused NSException *e) {
            CVPixelBufferRelease(px);
            return NULL;
        }
        if (_imageFrame) CVPixelBufferRelease(_imageFrame);
        _imageFrame = px;
        _imageSourcePath = path;
        NSLog(@"%@ 静图模式 %@", kTag, path);
    }
    return _imageFrame ? (CVPixelBufferRef)CFRetain(_imageFrame) : NULL;
}

#pragma mark 对外

- (CMSampleBufferRef)newBufferLike:(CMSampleBufferRef)real exifOrientation:(NSUInteger)orientation {
    if (!real) return NULL;
    CVPixelBufferRef realPx = CMSampleBufferGetImageBuffer(real);
    if (!realPx) return NULL;

    size_t w = CVPixelBufferGetWidth(realPx);
    size_t h = CVPixelBufferGetHeight(realPx);
    OSType fmt = CVPixelBufferGetPixelFormatType(realPx);
    if (w < 2 || h < 2) return NULL;

    CMSampleBufferRef result = NULL;
    @synchronized (self) {
        CVPixelBufferRef src = [self copySourceFrameWithSize:CGSizeMake((CGFloat)w, (CGFloat)h)];
        if (!src) return NULL;

        VCConfig *cfg = [VCConfig shared];
        CVPixelBufferRef dst = VCRender(src, w, h, fmt, orientation, cfg.mirror, cfg.fitMode, _ci);
        if (!dst) {
            dst = VCRender(src, w, h, kCVPixelFormatType_32BGRA, orientation, cfg.mirror, cfg.fitMode, _ci);
        }
        CVPixelBufferRelease(src);
        if (!dst) return NULL;

        CMFormatDescriptionRef fd = CMSampleBufferGetFormatDescription(real);
        if (fd && CMVideoFormatDescriptionMatchesImageBuffer(fd, dst)) {
            CFRetain(fd);
        } else {
            fd = NULL;
            if (CMVideoFormatDescriptionCreateForImageBuffer(kCFAllocatorDefault, dst, &fd) != noErr) {
                CVPixelBufferRelease(dst);
                return NULL;
            }
        }

        CMSampleTimingInfo timing;
        memset(&timing, 0, sizeof(timing));
        timing.presentationTimeStamp = CMSampleBufferGetPresentationTimeStamp(real);
        timing.decodeTimeStamp = kCMTimeInvalid;
        timing.duration = CMSampleBufferGetDuration(real);
        if (!CMTIME_IS_VALID(timing.duration) || timing.duration.value <= 0) {
            timing.duration = CMTimeMake(1, 30);
        }
        if (!CMTIME_IS_VALID(timing.presentationTimeStamp)) {
            timing.presentationTimeStamp = CMClockGetTime(CMClockGetHostTimeClock());
        }

        OSStatus st = CMSampleBufferCreateReadyWithImageBuffer(kCFAllocatorDefault, dst, fd, &timing, &result);
        if (st != noErr) {
            NSLog(@"%@ 建帧失败 %d", kTag, (int)st);
            result = NULL;
        }
        CFRelease(fd);
        CVPixelBufferRelease(dst);
    }
    return result;
}

- (NSData *)stillJPEG {
    @synchronized (self) {
        VCConfig *cfg = [VCConfig shared];
        NSString *img = [cfg resolveImagePath];
        if (img) {
            NSData *d = [NSData dataWithContentsOfFile:img];
            if (d.length) return d;
        }
        NSString *video = [cfg resolveVideoPath];
        if (!video) return nil;
        AVURLAsset *asset = [AVURLAsset URLAssetWithURL:[NSURL fileURLWithPath:video] options:nil];
        AVAssetImageGenerator *gen = [AVAssetImageGenerator assetImageGeneratorWithAsset:asset];
        gen.appliesPreferredTrackTransform = YES;
        gen.requestedTimeToleranceBefore = CMTimeMake(1, 2);
        gen.requestedTimeToleranceAfter  = CMTimeMake(1, 2);
        CGImageRef cg = [gen copyCGImageAtTime:CMTimeMake(1, 10) actualTime:NULL error:NULL];
        if (!cg) return nil;
        UIImage *ui = [UIImage imageWithCGImage:cg];
        NSData *d = UIImageJPEGRepresentation(ui, 0.92);
        CGImageRelease(cg);
        return d;
    }
}

@end
