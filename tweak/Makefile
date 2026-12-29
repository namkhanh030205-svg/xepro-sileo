TARGET := iphone:clang:16.5:15.0
ARCHS = arm64 arm64e
INSTALL_TARGET_PROCESSES = SpringBoard CarPlay
THEOS_PACKAGE_SCHEME ?= rootless

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = XePro

XePro_FILES = Sources/Tweak.m Sources/XPPreferences.m Sources/XPSpeedBubbleView.m Sources/XPOverlayController.m Sources/XPAppBridge.m Sources/XPDiag.m Sources/XPVietQR.m Sources/XPLicense.m Sources/XPAppScale.m
XePro_CFLAGS = -fobjc-arc -Wall -Wextra -Wno-unused-parameter
XePro_FRAMEWORKS = UIKit CoreLocation QuartzCore AVFoundation CoreImage Security

include $(THEOS_MAKE_PATH)/tweak.mk

before-all::
	python3 scripts/generate-icons.py

SUBPROJECTS += xeproprefs xeproapp
include $(THEOS_MAKE_PATH)/aggregate.mk
