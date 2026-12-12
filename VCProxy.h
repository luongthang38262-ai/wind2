// VCProxy.h — 委托代理（摄像头帧、录像文件都走这里）
#import <Foundation/Foundation.h>
#import <AVFoundation/AVFoundation.h>

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, VCProxySlot) {
    VCProxySlotVideoOutput = 0,
    VCProxySlotFileOutput  = 1,
};

// Tweak.xm 是 Logos 的 .xm（按 Objective-C++ 编译），这些 C 函数必须显式 extern "C"，
// 否则在 .mm 里会被 C++ 修饰成 __Z13VCProxyAttach...，与 .m 导出的 _VCProxyAttach 对不上。
#ifdef __cplusplus
extern "C" {
#endif

/// 关联对象挂载：proxy 必须被 output 强持有，否则方法返回后立刻释放 → 悬指针
void VCProxyAttach(id object, VCProxySlot slot, id _Nullable proxy);
id _Nullable VCProxyPeek(id object, VCProxySlot slot);

/// 目标帧该套的 EXIF 旋转（1/3/6/8）：配置强制优先，否则跟随 connection.videoOrientation
NSUInteger VCOrientationForConnection(AVCaptureConnection * _Nullable connection);

#ifdef __cplusplus
}
#endif

#pragma mark - AVCaptureVideoDataOutput

@interface VCProxy : NSObject <AVCaptureVideoDataOutputSampleBufferDelegate>
@property (nonatomic, weak, readonly, nullable) id real;
- (instancetype)initWithReal:(id)real;
@end

#pragma mark - AVCaptureFileOutput（录像）

@interface VCFileProxy : NSObject <AVCaptureFileOutputRecordingDelegate>
@property (nonatomic, weak, readonly, nullable) id real;
- (instancetype)initWithReal:(id)real;
- (void)bindAppURL:(NSURL *)appURL temporaryURL:(NSURL *)tmpURL;
@end

NS_ASSUME_NONNULL_END
