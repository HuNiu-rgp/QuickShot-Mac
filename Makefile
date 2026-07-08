APP_NAME := QuickShot
BUILD_DIR := build
DIST_DIR := dist
APP_DIR := $(BUILD_DIR)/$(APP_NAME).app
ZIP_PATH := $(DIST_DIR)/$(APP_NAME)-mac-test.zip
DMG_PATH := $(DIST_DIR)/$(APP_NAME).dmg
DMG_ROOT := $(DIST_DIR)/dmg-root
CODE_SIGN_IDENTITY ?= -
MODULE_CACHE_DIR := $(BUILD_DIR)/ModuleCache
CONTENTS_DIR := $(APP_DIR)/Contents
MACOS_DIR := $(CONTENTS_DIR)/MacOS
RESOURCES_DIR := $(CONTENTS_DIR)/Resources
ASSET_BUILD_DIR := $(BUILD_DIR)/CompiledAssets
ASSET_INFO_DIR := $(BUILD_DIR)/AssetInfo
SOURCES := $(shell find Sources/$(APP_NAME) -name '*.swift' | sort)
ASSETS := $(shell find Resources/Assets.xcassets -type f | sort)

.PHONY: all app sign package dmg install-local clean run

all: app

app: $(MACOS_DIR)/$(APP_NAME)

$(MACOS_DIR)/$(APP_NAME): $(SOURCES) Resources/Info.plist Resources/logo-source.png $(ASSETS)
	mkdir -p "$(MACOS_DIR)" "$(RESOURCES_DIR)" "$(MODULE_CACHE_DIR)" "$(ASSET_BUILD_DIR)" "$(ASSET_INFO_DIR)"
	xcrun actool Resources/Assets.xcassets \
		--compile "$(ASSET_BUILD_DIR)" \
		--platform macosx \
		--minimum-deployment-target 13.0 \
		--app-icon AppIcon \
		--output-partial-info-plist "$(ASSET_INFO_DIR)/asset-info.plist"
	cp Resources/Info.plist "$(CONTENTS_DIR)/Info.plist"
	cp Resources/logo-source.png "$(RESOURCES_DIR)/logo-source.png"
	cp "$(ASSET_BUILD_DIR)/AppIcon.icns" "$(RESOURCES_DIR)/AppIcon.icns"
	cp "$(ASSET_BUILD_DIR)/Assets.car" "$(RESOURCES_DIR)/Assets.car"
	swiftc $(SOURCES) \
		-module-cache-path "$(MODULE_CACHE_DIR)" \
		-framework AVFoundation \
		-framework AppKit \
		-framework Carbon \
		-framework ScreenCaptureKit \
		-framework UserNotifications \
		-o "$(MACOS_DIR)/$(APP_NAME)"

run: app
	open "$(APP_DIR)"

sign: app
	codesign --force --deep --options runtime --sign "$(CODE_SIGN_IDENTITY)" "$(APP_DIR)"
	codesign --verify --deep --strict --verbose=2 "$(APP_DIR)"

package: sign
	mkdir -p "$(DIST_DIR)"
	ditto -c -k --keepParent "$(APP_DIR)" "$(ZIP_PATH)"

dmg: sign
	rm -rf "$(DMG_ROOT)" "$(DMG_PATH)"
	mkdir -p "$(DMG_ROOT)"
	ditto "$(APP_DIR)" "$(DMG_ROOT)/$(APP_NAME).app"
	ln -s /Applications "$(DMG_ROOT)/Applications"
	hdiutil create -volname "$(APP_NAME)" -srcfolder "$(DMG_ROOT)" -ov -format UDZO "$(DMG_PATH)"

install-local: sign
	mkdir -p "/Applications"
	rm -rf "/Applications/$(APP_NAME).app"
	ditto "$(APP_DIR)" "/Applications/$(APP_NAME).app"
	open "/Applications/$(APP_NAME).app"

clean:
	rm -rf "$(BUILD_DIR)"
