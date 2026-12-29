TARGET := iphone:clang:latest:15.0
ARCHS = arm64
INSTALL_TARGET_PROCESSES = Instagram Basel Edits Reddit Preferences
THEOS_PACKAGE_SCHEME = rootless
GO_EASY_ON_ME = 1

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = IGFarmShield

IGFarmShield_FILES = Tweak.x
IGFarmShield_CFLAGS = -fobjc-arc -Wno-deprecated-declarations -Wno-unused-variable -Wno-unused-function -Wno-error
IGFarmShield_FRAMEWORKS = UIKit Foundation CoreFoundation QuartzCore AVFoundation

include $(THEOS_MAKE_PATH)/tweak.mk

SUBPROJECTS += igfarmshieldprefs
include $(THEOS_MAKE_PATH)/aggregate.mk

after-stage::
	@chmod 755 $(THEOS_STAGING_DIR)/DEBIAN/postinst 2>/dev/null || true
