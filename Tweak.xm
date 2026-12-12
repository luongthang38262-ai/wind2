// vcamrootless v0.4 — rootless（Dopamine / ElleKit）虚拟相机【全局注入】
//
// 配置与素材由系统级控制面板 VCam.app 统一写入：
//   开关   → /var/mobile/Library/Preferences/com.zd.vcamrootless.plist 的 Enabled
//   视频   → /var/mobile/Library/VCam/vcam.mp4（VideoPath 指向它）
// 插件本身不带界面，只负责读配置 + 替换画面。
//
// 四层接管，按 App 实际用的接口自动命中，互不干扰：
//   ① AVCaptureVideoDataOutput    → 代理截流，逐帧替换（视频通话、直播、扫码取流）
//   ② AVCaptureVideoPreviewLayer  → 预览层盖 AVPlayerLayer（只用预览层的 App）
//   ③ AVCapturePhoto              → fileDataRepresentation 换成静帧 JPEG
//   ④ AVCaptureMovieFileOutput    → 录像整段落盘后换成预置视频
#import <Foundation/Foundation.h>
#import <AVFoundation/AVFoundation.h>
#import <UIKit/UIKit.h>
#import <objc/runtime.h>

#import "VCConfig.h"
#import "VCPlayer.h"
#import "VCProxy.h"
#import "VCPreview.h"

#pragma mark - ① 视频帧截流

%group VCHooks

%hook AVCaptureVideoDataOutput

- (void)setSampleBufferDelegate:(id<AVCaptureVideoDataOutputSampleBufferDelegate>)sampleBufferDelegate
                          queue:(dispatch_queue_t)sampleBufferCallbackQueue {
    id delegate = sampleBufferDelegate;
    if (delegate && [VCConfig shared].active) {
        VCProxy *proxy = [[VCProxy alloc] initWithReal:delegate];
        // 关键：必须挂成关联对象强持有。output 对 delegate 是 assign，
        // 只把 proxy 传给 %orig 的话，本方法返回即释放，回调就打到野指针上了。
        VCProxyAttach(self, VCProxySlotVideoOutput, proxy);
        %orig(proxy, sampleBufferCallbackQueue);
        return;
    }
    VCProxyAttach(self, VCProxySlotVideoOutput, nil);
    %orig(delegate, sampleBufferCallbackQueue);
}

// 对 App 透明：问到 delegate 时把真身还回去
- (id<AVCaptureVideoDataOutputSampleBufferDelegate>)sampleBufferDelegate {
    id d = %orig;
    if ([d isKindOfClass:[VCProxy class]]) return [(VCProxy *)d real];
    return d;
}

%end

#pragma mark - ② 预览层

%hook AVCaptureVideoPreviewLayer

- (void)layoutSublayers {
    %orig;
    VCUpdatePreviewOverlay(self);
}

%end

#pragma mark - ③ 拍照

%hook AVCapturePhoto

- (NSData *)fileDataRepresentation {
    if ([VCConfig shared].active && [VCConfig shared].replacePhoto) {
        NSData *d = [[VCPlayer shared] stillJPEG];
        if (d.length) return d;
    }
    return %orig;
}

- (NSData *)fileDataRepresentationWithCustomizer:(id<AVCapturePhotoFileDataRepresentationCustomizer>)customizer {
    if ([VCConfig shared].active && [VCConfig shared].replacePhoto) {
        NSData *d = [[VCPlayer shared] stillJPEG];
        if (d.length) return d;
    }
    return %orig;
}

%end

#pragma mark - ④ 录像

// 直接挂具体类：若子类自己实现了该方法，挂基类 AVCaptureFileOutput 会被绕过
%hook AVCaptureMovieFileOutput

- (void)startRecordingToOutputFileURL:(NSURL *)outputFileURL
                   recordingDelegate:(id<AVCaptureFileOutputRecordingDelegate>)delegate {
    if (delegate && [VCConfig shared].active && [VCConfig shared].replaceMovieFile) {
        NSString *tmpPath = [NSTemporaryDirectory() stringByAppendingPathComponent:
                             [NSString stringWithFormat:@"vcamrec_%@.mov", [NSUUID UUID].UUIDString]];
        NSURL *tmpURL = [NSURL fileURLWithPath:tmpPath];
        VCFileProxy *proxy = [[VCFileProxy alloc] initWithReal:delegate];
        [proxy bindAppURL:outputFileURL temporaryURL:tmpURL];
        VCProxyAttach(self, VCProxySlotFileOutput, proxy);
        %orig(tmpURL, proxy);
        return;
    }
    VCProxyAttach(self, VCProxySlotFileOutput, nil);
    %orig(outputFileURL, delegate);
}

%end

%end   // VCHooks

#pragma mark - 启动

%ctor {
    @autoreleasepool {
        NSString *bid = [NSBundle mainBundle].bundleIdentifier;
        if (bid.length == 0) return;

        // 全局注入会进到各种守护进程，没有 AVFoundation 的直接不挂钩子
        if (objc_getClass("AVCaptureSession") == NULL ||
            objc_getClass("AVCaptureVideoDataOutput") == NULL) {
            return;
        }

        [[VCConfig shared] reload];
        %init(VCHooks);

        NSLog(@"[vcam] 注入 %@ (enabled=%d)", bid, (int)[VCConfig shared].enabled);

        // 切回前台重读配置：面板里改完开关/换完视频，切一下 App 就生效
        [[NSNotificationCenter defaultCenter] addObserverForName:UIApplicationDidBecomeActiveNotification
                                                          object:nil
                                                           queue:[NSOperationQueue mainQueue]
                                                      usingBlock:^(__unused NSNotification *note) {
            [[VCConfig shared] reload];
            [[VCPlayer shared] invalidate];
            NSLog(@"[vcam] 配置刷新 enabled=%d", (int)[VCConfig shared].enabled);
        }];
    }
}
