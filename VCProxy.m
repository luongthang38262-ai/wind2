// VCProxy.m
#import "VCProxy.h"
#import "VCConfig.h"
#import "VCPlayer.h"
#import <objc/runtime.h>

static char kVCVideoProxyKey;
static char kVCFileProxyKey;

void VCProxyAttach(id object, VCProxySlot slot, id proxy) {
    const void *key = (slot == VCProxySlotVideoOutput) ? &kVCVideoProxyKey : &kVCFileProxyKey;
    objc_setAssociatedObject(object, key, proxy, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

id VCProxyPeek(id object, VCProxySlot slot) {
    const void *key = (slot == VCProxySlotVideoOutput) ? &kVCVideoProxyKey : &kVCFileProxyKey;
    return objc_getAssociatedObject(object, key);
}

NSUInteger VCOrientationForConnection(AVCaptureConnection *connection) {
    NSInteger forced = [VCConfig shared].orientation;
    if (forced == 1 || forced == 3 || forced == 6 || forced == 8) return (NSUInteger)forced;

    AVCaptureVideoOrientation o = AVCaptureVideoOrientationPortrait;
    if (connection) {
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
        o = connection.videoOrientation;
#pragma clang diagnostic pop
    }
    switch (o) {
        case AVCaptureVideoOrientationPortrait:           return 6;
        case AVCaptureVideoOrientationPortraitUpsideDown: return 8;
        case AVCaptureVideoOrientationLandscapeRight:     return 3;
        case AVCaptureVideoOrientationLandscapeLeft:
        default:                                          return 1;
    }
}

#pragma mark - 视频帧代理

@implementation VCProxy

- (instancetype)initWithReal:(id)real {
    if ((self = [super init])) {
        _real = real;
    }
    return self;
}

- (BOOL)respondsToSelector:(SEL)aSelector {
    return [super respondsToSelector:aSelector] || [_real respondsToSelector:aSelector];
}

- (id)forwardingTargetForSelector:(SEL)aSelector {
    id r = _real;
    if (r && [r respondsToSelector:aSelector]) return r;
    return nil;
}

- (void)captureOutput:(AVCaptureOutput *)output
    didOutputSampleBuffer:(CMSampleBufferRef)sampleBuffer
           fromConnection:(AVCaptureConnection *)connection {
    id r = _real;
    if (!r) return;

    CMSampleBufferRef fake = NULL;
    if ([VCConfig shared].active) {
        fake = [[VCPlayer shared] newBufferLike:sampleBuffer exifOrientation:VCOrientationForConnection(connection)];
    }

    SEL sel = @selector(captureOutput:didOutputSampleBuffer:fromConnection:);
    if ([r respondsToSelector:sel]) {
        [r captureOutput:output didOutputSampleBuffer:(fake ?: sampleBuffer) fromConnection:connection];
    }
    if (fake) CFRelease(fake);
}

- (void)captureOutput:(AVCaptureOutput *)output
    didDropSampleBuffer:(CMSampleBufferRef)sampleBuffer
           fromConnection:(AVCaptureConnection *)connection {
    id r = _real;
    SEL sel = @selector(captureOutput:didDropSampleBuffer:fromConnection:);
    if (r && [r respondsToSelector:sel]) {
        [r captureOutput:output didDropSampleBuffer:sampleBuffer fromConnection:connection];
    }
}

@end

#pragma mark - 录像代理

@implementation VCFileProxy {
    NSMutableDictionary<NSString *, NSURL *> *_map;
}

- (instancetype)initWithReal:(id)real {
    if ((self = [super init])) {
        _real = real;
        _map = [NSMutableDictionary dictionary];
    }
    return self;
}

- (BOOL)respondsToSelector:(SEL)aSelector {
    return [super respondsToSelector:aSelector] || [_real respondsToSelector:aSelector];
}

- (id)forwardingTargetForSelector:(SEL)aSelector {
    id r = _real;
    if (r && [r respondsToSelector:aSelector]) return r;
    return nil;
}

- (void)bindAppURL:(NSURL *)appURL temporaryURL:(NSURL *)tmpURL {
    if (!appURL.path || !tmpURL.path) return;
    _map[tmpURL.path] = appURL;
}

- (void)captureOutput:(AVCaptureFileOutput *)output
    didFinishRecordingToOutputFileAtURL:(NSURL *)outputFileURL
                        fromConnections:(NSArray<AVCaptureConnection *> *)connections
                                  error:(NSError *)error {
    NSURL *appURL = outputFileURL ? _map[outputFileURL.path] : nil;
    if (outputFileURL.path) [_map removeObjectForKey:outputFileURL.path];

    NSURL *finalURL = outputFileURL;
    NSError *finalError = error;
    NSFileManager *fm = [NSFileManager defaultManager];

    /*
     * 整段替换：录像落到我们指定的 tmp 里，录完把预置视频拷到 App 原本要的路径，
     * 再以 App 的 URL 回调 —— App 那边完全无感。
     */
    if (appURL && [VCConfig shared].active && [VCConfig shared].replaceMovieFile) {
        NSString *src = [[VCConfig shared] resolveVideoPath];
        if (src.length && [fm fileExistsAtPath:src]) {
            [fm removeItemAtURL:appURL error:NULL];
            if ([fm copyItemAtPath:src toPath:appURL.path error:NULL]) {
                finalURL = appURL;
                finalError = nil;
                NSLog(@"[vcam] 录像已替换 → %@", appURL.path);
            } else {
                NSLog(@"[vcam] 录像替换失败 %@", appURL.path);
            }
        }
        if (outputFileURL && ![outputFileURL.path isEqualToString:appURL.path]) {
            [fm removeItemAtURL:outputFileURL error:NULL];
        }
    }

    id r = _real;
    SEL sel = @selector(captureOutput:didFinishRecordingToOutputFileAtURL:fromConnections:error:);
    if (r && [r respondsToSelector:sel]) {
        [r captureOutput:output
            didFinishRecordingToOutputFileAtURL:finalURL
                                fromConnections:connections
                                          error:finalError];
    }
}

@end
