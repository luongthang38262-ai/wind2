// VCPreview.h — 预览层覆盖（AVCaptureVideoPreviewLayer 不走 dataOutput，必须单独盖一层）
#import <Foundation/Foundation.h>
#import <AVFoundation/AVFoundation.h>

NS_ASSUME_NONNULL_BEGIN

// Tweak.xm 按 Objective-C++ 编译，C 函数要显式 extern "C" 才能和 VCPreview.m 的符号对上
#ifdef __cplusplus
extern "C" {
#endif

/// 在 -layoutSublayers 里调，自愈式安装/更新/移除
void VCUpdatePreviewOverlay(AVCaptureVideoPreviewLayer *layer);

#ifdef __cplusplus
}
#endif

NS_ASSUME_NONNULL_END
