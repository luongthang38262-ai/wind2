// main.m — VCamSettings：虚拟相机控制面板
//
// 这个 App 用 no-sandbox 权限安装（见 VCamSettings.entitlements），因此能写全局路径：
//   视频 → /var/mobile/Library/VCam/vcam.mp4（另在 /var/jb/... 放一份硬链接兜底）
//   开关 → /var/mobile/Library/Preferences/com.zd.vcamrootless.plist 的 Enabled
// 插件在别的 App 里只读这两个位置，所以"一处设置、全局生效"。
#import <UIKit/UIKit.h>
#import <MobileCoreServices/MobileCoreServices.h>

static NSString * const kPrefsPath   = @"/var/mobile/Library/Preferences/com.zd.vcamrootless.plist";
static NSString * const kGlobalDir   = @"/var/mobile/Library/VCam";
static NSString * const kGlobalVideo = @"/var/mobile/Library/VCam/vcam.mp4";
static NSString * const kJBDir       = @"/var/jb/var/mobile/Media/VCam";
static NSString * const kJBVideo     = @"/var/jb/var/mobile/Media/VCam/vcam.mp4";

#pragma mark - 配置读写

static NSMutableDictionary *VCLoadPrefs(void) {
    NSMutableDictionary *d = nil;
    NSData *data = [NSData dataWithContentsOfFile:kPrefsPath];
    if (data.length) {
        id obj = [NSPropertyListSerialization propertyListWithData:data
                                                          options:NSPropertyListMutableContainers
                                                           format:NULL
                                                            error:NULL];
        if ([obj isKindOfClass:[NSMutableDictionary class]]) d = obj;
    }
    if (!d) d = [NSMutableDictionary dictionary];
    return d;
}

static BOOL VCSavePrefs(NSDictionary *d) {
    [[NSFileManager defaultManager] createDirectoryAtPath:[kPrefsPath stringByDeletingLastPathComponent]
                              withIntermediateDirectories:YES
                                               attributes:nil
                                                    error:NULL];
    NSData *data = [NSPropertyListSerialization dataWithPropertyList:d
                                                             format:NSPropertyListXMLFormat_v1_0
                                                            options:0
                                                              error:NULL];
    if (!data) return NO;
    return [data writeToFile:kPrefsPath atomically:YES];
}

#pragma mark - 面板

@interface VCamRootVC : UIViewController <UIImagePickerControllerDelegate, UINavigationControllerDelegate>
@property (nonatomic, strong) UISwitch *toggle;
@property (nonatomic, strong) UIButton *pickButton;
@property (nonatomic, strong) UILabel *statusLabel;
@property (nonatomic, strong) UILabel *hintLabel;
@end

@implementation VCamRootVC

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = [UIColor systemBackgroundColor];
    self.title = @"VCam 控制面板";

    self.toggle = [[UISwitch alloc] init];
    [self.toggle addTarget:self action:@selector(onToggle) forControlEvents:UIControlEventValueChanged];

    self.pickButton = [UIButton buttonWithType:UIButtonTypeSystem];
    [self.pickButton setTitle:@"选择视频" forState:UIControlStateNormal];
    self.pickButton.titleLabel.font = [UIFont boldSystemFontOfSize:17];
    self.pickButton.backgroundColor = [UIColor systemBlueColor];
    [self.pickButton setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    self.pickButton.layer.cornerRadius = 10;
    [self.pickButton addTarget:self action:@selector(onPick) forControlEvents:UIControlEventTouchUpInside];

    self.statusLabel = [[UILabel alloc] init];
    self.statusLabel.numberOfLines = 0;
    self.statusLabel.font = [UIFont systemFontOfSize:13];
    self.statusLabel.textColor = [UIColor secondaryLabelColor];

    self.hintLabel = [[UILabel alloc] init];
    self.hintLabel.numberOfLines = 0;
    self.hintLabel.font = [UIFont systemFontOfSize:12];
    self.hintLabel.textColor = [UIColor tertiaryLabelColor];
    self.hintLabel.text = @"开关切换后，切到目标 App（或重新打开它）即生效。\n"
                          @"视频建议 H.264/HEVC、≤1080p、30fps。";

    for (UIView *v in @[self.toggle, self.pickButton, self.statusLabel, self.hintLabel]) {
        [self.view addSubview:v];
    }
    [self refreshUI];
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    CGFloat w = self.view.bounds.size.width;
    CGFloat y = 120;
    self.toggle.frame = CGRectMake(24, y, 60, 31);
    self.pickButton.frame = CGRectMake(24, y + 60, w - 48, 48);
    self.statusLabel.frame = CGRectMake(24, y + 124, w - 48, 80);
    self.hintLabel.frame = CGRectMake(24, y + 210, w - 48, 60);
}

#pragma mark 状态刷新

- (void)refreshUI {
    NSDictionary *d = VCLoadPrefs();
    BOOL enabled = d[@"Enabled"] ? [d[@"Enabled"] boolValue] : NO;
    [self.toggle setOn:enabled animated:NO];

    NSFileManager *fm = [NSFileManager defaultManager];
    if ([fm fileExistsAtPath:kGlobalVideo]) {
        NSDictionary *attrs = [fm attributesOfItemAtPath:kGlobalVideo error:NULL];
        unsigned long long bytes = [attrs fileSize];
        self.statusLabel.text = [NSString stringWithFormat:
            @"当前视频：\n%@\n大小：%.1f MB\n开关：%@",
            kGlobalVideo, bytes / 1024.0 / 1024.0, enabled ? @"已开启（全局替换）" : @"已关闭"];
    } else {
        self.statusLabel.text = [NSString stringWithFormat:
            @"当前视频：未选择\n请先点「选择视频」\n开关：%@",
            enabled ? @"已开启（但还没有视频）" : @"已关闭"];
    }
}

#pragma mark 动作

- (void)onToggle {
    NSMutableDictionary *d = VCLoadPrefs();
    d[@"Enabled"] = @(self.toggle.isOn);

    BOOL hasVideo = [[NSFileManager defaultManager] fileExistsAtPath:kGlobalVideo];
    if (hasVideo) {
        d[@"VideoPath"] = kGlobalVideo;
    } else {
        [d removeObjectForKey:@"VideoPath"];
    }

    BOOL ok = VCSavePrefs(d);
    NSLog(@"[vcam-settings] 写配置 ok=%d enabled=%d", ok, self.toggle.isOn);
    [self refreshUI];
    if (!ok) [self alert:@"保存失败" msg:@"写不进 /var/mobile/Library/Preferences，检查 App 是否以 no-sandbox 权限安装"];
}

- (void)onPick {
    UIImagePickerController *p = [[UIImagePickerController alloc] init];
    p.sourceType = UIImagePickerControllerSourceTypePhotoLibrary;
    p.mediaTypes = @[(NSString *)kUTTypeMovie];
    p.delegate = self;
    [self presentViewController:p animated:YES completion:nil];
}

- (void)imagePickerControllerDidCancel:(UIImagePickerController *)picker {
    [picker dismissViewControllerAnimated:YES completion:nil];
}

- (void)imagePickerController:(UIImagePickerController *)picker
    didFinishPickingMediaWithInfo:(NSDictionary<UIImagePickerControllerInfoKey,id> *)info {
    NSURL *src = info[UIImagePickerControllerMediaURL];
    [picker dismissViewControllerAnimated:YES completion:^{
        [self storeVideoFromURL:src];
    }];
}

- (void)storeVideoFromURL:(NSURL *)src {
    if (!src) return;
    NSFileManager *fm = [NSFileManager defaultManager];
    NSError *err = nil;

    [fm createDirectoryAtPath:kGlobalDir withIntermediateDirectories:YES attributes:nil error:NULL];
    [fm createDirectoryAtPath:kJBDir withIntermediateDirectories:YES attributes:nil error:NULL];

    [fm removeItemAtPath:kGlobalVideo error:NULL];
    BOOL ok = [fm copyItemAtPath:src.path toPath:kGlobalVideo error:&err];
    NSLog(@"[vcam-settings] 拷贝视频 %@ → %@ ok=%d err=%@", src.path, kGlobalVideo, ok, err);
    if (!ok) {
        [self alert:@"保存视频失败" msg:err.localizedDescription ?: @"未知错误"];
        return;
    }

    // 兜底：/var/jb 下再来一份（同一卷优先硬链接，省空间）
    [fm removeItemAtPath:kJBVideo error:NULL];
    if (link(kGlobalVideo.fileSystemRepresentation, kJBVideo.fileSystemRepresentation) != 0) {
        [fm copyItemAtPath:kGlobalVideo toPath:kJBVideo error:NULL];
    }

    // 选完视频自动打开开关
    NSMutableDictionary *d = VCLoadPrefs();
    d[@"Enabled"] = @YES;
    d[@"VideoPath"] = kGlobalVideo;
    VCSavePrefs(d);

    [self refreshUI];
    [self alert:@"已设置" msg:@"视频已保存，开关已打开。切到目标 App 即可看到替换画面。"];
}

- (void)alert:(NSString *)title msg:(NSString *)msg {
    UIAlertController *a = [UIAlertController alertControllerWithTitle:title
                                                              message:msg
                                                       preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:a animated:YES completion:nil];
}

@end

#pragma mark - App

@interface VCamAppDelegate : UIResponder <UIApplicationDelegate>
@property (nonatomic, strong) UIWindow *window;
@end

@implementation VCamAppDelegate

- (BOOL)application:(UIApplication *)application
    didFinishLaunchingWithOptions:(NSDictionary *)launchOptions {
    self.window = [[UIWindow alloc] initWithFrame:[UIScreen mainScreen].bounds];
    VCamRootVC *vc = [VCamRootVC new];
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:vc];
    self.window.rootViewController = nav;
    [self.window makeKeyAndVisible];
    return YES;
}

@end

int main(int argc, char *argv[]) {
    @autoreleasepool {
        return UIApplicationMain(argc, argv, nil, @"VCamAppDelegate");
    }
}
