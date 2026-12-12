TARGET := iphone:clang:latest:15.0
ARCHS = arm64

# rootless：Dopamine / ElleKit 引导下的插件包格式
THEOS_PACKAGE_SCHEME = rootless

include $(THEOS)/makefiles/common.mk

# ---------- 插件本体（全局注入，不带过滤器） ----------
TWEAK_NAME = vcamrootless
vcamrootless_FILES = Tweak.xm VCConfig.m VCPlayer.m VCProxy.m VCPreview.m
vcamrootless_CFLAGS = -fobjc-arc -O2
vcamrootless_FRAMEWORKS = Foundation UIKit AVFoundation CoreMedia CoreVideo CoreImage QuartzCore ImageIO
include $(THEOS_MAKE_PATH)/tweak.mk

# ---------- 控制面板 App（no-sandbox，写全局配置与视频） ----------
APPLICATION_NAME = VCamSettings
VCamSettings_FILES = main.m
VCamSettings_FRAMEWORKS = UIKit Foundation MobileCoreServices
VCamSettings_RESOURCE_DIRS = Resources
VCamSettings_CODESIGN_FLAGS = -SVCamSettings.entitlements
include $(THEOS_MAKE_PATH)/application.mk
