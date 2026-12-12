# vcam-rootless v0.4 — Dopamine 虚拟相机（全局 + 控制面板）

用一个 App 里选好的视频，替换系统里所有 App 的摄像头画面。

- **插件**：全局注入，无过滤器，自动接管 `AVCaptureVideoDataOutput` / `AVCaptureVideoPreviewLayer` / `AVCapturePhoto` / `AVCaptureMovieFileOutput` 四条链路
- **控制面板**：桌面上的 `VCam` App，一个开关 + 一个「选择视频」按钮，写入全局配置

## 目录

| 文件 | 作用 |
|---|---|
| `Tweak.xm` | 插件入口：四个 hook + 启动守卫 |
| `VCConfig.h/.m` | 配置读取（开关、镜像、循环、旋转、铺满方式） |
| `VCPlayer.h/.m` | 视频解码、按挂钟时间取帧、按真实帧格式造 sample buffer |
| `VCProxy.h/.m` | 视频帧代理、录像文件代理 |
| `VCPreview.h/.m` | 预览层覆盖（AVPlayerLayer + 循环） |
| `main.m` | 控制面板 App（开关 / 选视频 / 状态显示） |
| `Resources/Info.plist` | 面板 App 的 Info.plist（含相册权限说明） |
| `VCamSettings.entitlements` | 面板 App 的 no-sandbox 权限 |
| `Makefile` | 本地编译用（tweak + application 两个 target） |
| `.github/workflows/build.yml` | CI 出包（自带 Makefile + 工具链 shim，不依赖仓库里的 Makefile） |
| `check.js` | Frida 脚本，先确认目标 App 走哪条链路（可选） |
| `ld-shim.sh` | 链接器 shim 的可读源码（CI 里以 base64 内嵌进 build.yml） |

## 出包（GitHub Actions）

推到仓库 → `Actions` → `build` → 跑完在运行详情页底部 `Artifacts` 下载 `vcamrootless-deb`（zip）→ 解压得到：

```
com.zd.vcamrootless_0.4.0_iphoneos-arm64.deb
```

> CI 里做的三件不常见的事，都是踩坑换来的：
> 1. theos on Linux 不自带交叉工具链 → 用系统 `clang` + `ld64.lld` + 源码编译的 `ldid` 做 shim
> 2. theos 传的是旧式 ld64 参数（`-iphoneos_version_min` / `-dylib_install_name` / `-lroot_oldabi`）→ shim 里翻译成 lld 认识的写法
> 3. theos 还要 `strip` → 软链到 `llvm-strip`

本地出包（有 Linux/Mac）：

```bash
bash build.sh
```

## 安装

```bash
/var/jb/usr/bin/dpkg -i com.zd.vcamrootless_0.4.0_iphoneos-arm64.deb
killall -9 SpringBoard
```

装完两样东西：

```
/var/jb/Applications/VCamSettings.app        桌面出现 VCam 图标
/var/jb/Library/MobileSubstrate/DynamicLibraries/vcamrootless.dylib   插件
```

## 使用

1. 桌面打开 **VCam**
2. 点 **选择视频** → 相册里选一个视频（H.264/HEVC、≤1080p、30fps）
3. 选完自动打开开关，提示「已设置」
4. 切到任意带相机的 App（或杀掉重开）→ 画面就是那个视频

关掉开关 → 切一下 App → 恢复真实相机。

## 数据落在哪

| 内容 | 路径 | 写入方 |
|---|---|---|
| 视频 | `/var/mobile/Library/VCam/vcam.mp4`（另在 `/var/jb/var/mobile/Media/VCam/` 硬链一份兜底） | VCam.app |
| 配置 | `/var/mobile/Library/Preferences/com.zd.vcamrootless.plist` | VCam.app |

插件读取顺序：`VideoPath`（面板写的）→ App 自己沙盒的 `tmp/vcam.mp4` → 若干全局候选路径。

## 配置项

面板只写 `Enabled` 和 `VideoPath`，其余可手动加进同一个 plist（改完切前台生效）：

| 键 | 类型 | 默认 | 说明 |
|---|---|---|---|
| `Enabled` | bool | NO | 总开关（面板控制） |
| `VideoPath` | string | — | 视频绝对路径（面板控制） |
| `Mirror` | bool | NO | 左右翻转 |
| `Loop` | bool | YES | 循环，NO 则播完定格 |
| `Orientation` | int | 0 | 0=跟随 connection，1/3/6/8=强制 EXIF 旋转 |
| `FitMode` | int | 0 | 0=铺满裁切，1=完整显示+黑边 |
| `ReplacePreview` | bool | YES | 是否接管预览层 |
| `ReplacePhoto` | bool | YES | 拍照是否换静帧 |
| `ReplaceMovieFile` | bool | NO | 录像是否整段替换 |
| `DenyBundles` | array | [] | 排除某些 App |

## 排障

| 现象 | 处理 |
|---|---|
| 桌面没有 VCam 图标 | `ls /var/jb/Applications` 看 `.app` 在不在；在的话 `uicache` 一次 |
| 点保存弹「保存失败」 | `no-sandbox` 权限没签上，检查 `VCamSettings.entitlements` 与 `_CODESIGN_FLAGS` |
| 开关开了画面没变 | `idevicesyslog \| grep vcam` 看有没有 `[vcam] 注入`；确认目标 App 已重开或切过前台 |
| 画面转了 90° | 配置里 `Orientation` 依次试 1 / 3 / 6 / 8 |
| 画面被裁 | `FitMode` 改 1 |
| 想全部停掉 | 面板关开关，或删 dylib 后 respring |

## 卸载

```bash
/var/jb/usr/bin/dpkg -r com.zd.vcamrootless
killall -9 SpringBoard
```

## 边界

- 全局注入会进到所有进程；`%ctor` 里先查 `AVCaptureSession` 类，不存在就退出，避免在守护进程里挂钩子
- 微信/抖音这类会校验帧时间戳：本工程沿用真实 PTS，但不保证所有版本都不丢帧
- 人脸核验 SDK 常读 ISP metadata 或走独立进程，不在覆盖范围
- 只换画面不换声音
- 仅用于自有设备的开发调试 / 授权测试
