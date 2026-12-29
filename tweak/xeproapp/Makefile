TARGET := iphone:clang:16.5:15.0
ARCHS = arm64 arm64e
THEOS_PACKAGE_SCHEME ?= rootless
include $(THEOS)/makefiles/common.mk
APPLICATION_NAME = XeProApp
XeProApp_FILES = main.m XPAppDelegate.m ../Sources/XPPreferences.m ../Sources/XPVietQR.m ../Sources/XPLicense.m ../Sources/XPDiag.m
XeProApp_CFLAGS = -fobjc-arc -Wall -Wextra -Wno-unused-parameter
XeProApp_FRAMEWORKS = UIKit Speech AVFoundation CoreImage UniformTypeIdentifiers Security
XeProApp_INSTALL_PATH = /Applications
include $(THEOS_MAKE_PATH)/application.mk
