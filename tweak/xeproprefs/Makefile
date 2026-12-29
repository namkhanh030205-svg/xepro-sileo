TARGET := iphone:clang:16.5:15.0
ARCHS = arm64 arm64e
THEOS_PACKAGE_SCHEME ?= rootless

include $(THEOS)/makefiles/common.mk

BUNDLE_NAME = XeProPrefs

XeProPrefs_FILES = XPRootListController.m XPAppPickerController.m ../Sources/XPPreferences.m
XeProPrefs_CFLAGS = -fobjc-arc -Wall -Wextra -Wno-unused-parameter
XeProPrefs_FRAMEWORKS = UIKit
XeProPrefs_PRIVATE_FRAMEWORKS = Preferences
XeProPrefs_INSTALL_PATH = /Library/PreferenceBundles

include $(THEOS_MAKE_PATH)/bundle.mk
