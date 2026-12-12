// VCPreview.m
//
// 预览层是硬件直通的，dataOutput 的替换影响不到它；这里在 previewLayer 上盖一个
// AVPlayerLayer / CALayer 播放同一段素材，视觉效果与图 1:1 对齐（含镜像、铺满）。
#import "VCPreview.h"
#import "VCConfig.h"
#import <QuartzCore/QuartzCore.h>
#import <UIKit/UIKit.h>
#import <objc/runtime.h>

static char kVCPlayerLayerKey;
static char kVCImageLayerKey;
static char kVCPlayerKey;
static char kVCGuardKey;

static void VCStripOverlay(AVCaptureVideoPreviewLayer *layer) {
    CALayer *pl = objc_getAssociatedObject(layer, &kVCPlayerLayerKey);
    if (pl) {
        [pl removeFromSuperlayer];
        objc_setAssociatedObject(layer, &kVCPlayerLayerKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    CALayer *il = objc_getAssociatedObject(layer, &kVCImageLayerKey);
    if (il) {
        [il removeFromSuperlayer];
        objc_setAssociatedObject(layer, &kVCImageLayerKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    objc_setAssociatedObject(layer, &kVCPlayerKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

static void VCLayoutSublayer(CALayer *sub, AVCaptureVideoPreviewLayer *host, BOOL mirror) {
    CGRect b = host.bounds;
    sub.bounds = CGRectMake(0, 0, b.size.width, b.size.height);
    sub.position = CGPointMake(CGRectGetMidX(b), CGRectGetMidY(b));
    sub.transform = mirror ? CATransform3DMakeScale(-1, 1, 1) : CATransform3DIdentity;
}

static void VCRemoveImageLayer(AVCaptureVideoPreviewLayer *layer) {
    CALayer *il = objc_getAssociatedObject(layer, &kVCImageLayerKey);
    if (il) {
        [il removeFromSuperlayer];
        objc_setAssociatedObject(layer, &kVCImageLayerKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
}

static void VCRemovePlayerLayer(AVCaptureVideoPreviewLayer *layer) {
    CALayer *pl = objc_getAssociatedObject(layer, &kVCPlayerLayerKey);
    if (pl) {
        [pl removeFromSuperlayer];
        objc_setAssociatedObject(layer, &kVCPlayerLayerKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    objc_setAssociatedObject(layer, &kVCPlayerKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

static void VCUpdateInner(AVCaptureVideoPreviewLayer *layer) {
    VCConfig *cfg = [VCConfig shared];
    if (!cfg.active || !cfg.replacePreview) {
        VCStripOverlay(layer);
        return;
    }
    if (CGRectGetWidth(layer.bounds) < 2 || CGRectGetHeight(layer.bounds) < 2) return;

    NSString *video = [cfg resolveVideoPath];
    if (video) {
        AVPlayerLayer *pl = objc_getAssociatedObject(layer, &kVCPlayerLayerKey);
        if (!pl) {
            NSURL *url = [NSURL fileURLWithPath:video];
            AVPlayerItem *item = [AVPlayerItem playerItemWithURL:url];
            AVPlayer *player = [AVPlayer playerWithPlayerItem:item];
            player.muted = YES;

            // 不用 AVPlayerLooper（SDK 里不可见），改用播放结束通知手动回绕
            __weak AVPlayer *weakPlayer = player;
            [[NSNotificationCenter defaultCenter] addObserverForName:AVPlayerItemDidPlayToEndTimeNotification
                                                              object:item
                                                               queue:[NSOperationQueue mainQueue]
                                                          usingBlock:^(__unused NSNotification *note) {
                AVPlayer *p = weakPlayer;
                if (!p) return;
                [p seekToTime:kCMTimeZero];
                [p play];
            }];
            [player play];

            pl = [AVPlayerLayer playerLayerWithPlayer:player];
            pl.videoGravity = (cfg.fitMode == VCFitModeFit) ? AVLayerVideoGravityResizeAspect
                                                            : AVLayerVideoGravityResizeAspectFill;
            pl.masksToBounds = YES;
            [layer addSublayer:pl];
            objc_setAssociatedObject(layer, &kVCPlayerLayerKey, pl, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            objc_setAssociatedObject(layer, &kVCPlayerKey, player, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            NSLog(@"[vcam] 预览层接管 %@", video);
        }
        VCLayoutSublayer(pl, layer, cfg.mirror);
        VCRemoveImageLayer(layer);
        return;
    }

    NSString *image = [cfg resolveImagePath];
    if (!image) {
        VCStripOverlay(layer);
        return;
    }
    CALayer *il = objc_getAssociatedObject(layer, &kVCImageLayerKey);
    if (!il) {
        UIImage *ui = [UIImage imageWithContentsOfFile:image];
        if (!ui.CGImage) return;
        il = [CALayer layer];
        il.contents = (__bridge id)ui.CGImage;
        il.contentsGravity = (cfg.fitMode == VCFitModeFit) ? kCAGravityResizeAspect : kCAGravityResizeAspectFill;
        il.masksToBounds = YES;
        [layer addSublayer:il];
        objc_setAssociatedObject(layer, &kVCImageLayerKey, il, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    VCLayoutSublayer(il, layer, cfg.mirror);
    VCRemovePlayerLayer(layer);
}

void VCUpdatePreviewOverlay(AVCaptureVideoPreviewLayer *layer) {
    // addSublayer 会再次触发本层 layout，递归进来会死循环
    if (objc_getAssociatedObject(layer, &kVCGuardKey)) return;
    objc_setAssociatedObject(layer, &kVCGuardKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    VCUpdateInner(layer);
    objc_setAssociatedObject(layer, &kVCGuardKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}
