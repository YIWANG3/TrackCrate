AGENTS := Localization.swift Agents.swift AgentSession.swift Subscription.swift
SOURCES := $(wildcard Sources/TrackCrate/*.swift)
ASSETS := Resources/Assets.xcassets/Contents.json $(wildcard Resources/Assets.xcassets/*/*)
OUT := .build
APP := $(OUT)/TrackCrate.app
BINARY := $(APP)/Contents/MacOS/TrackCrate
ASSETS_CAR := $(APP)/Contents/Resources/Assets.car
EXTENSION := $(OUT)/TrackCrate-Chrome
ICONS := Resources/Assets.xcassets/AppIcon.appiconset
FLAGS := -enable-bare-slash-regex -module-cache-path .build/cache
SIGN_IDENTITY ?= -
MACOS_MIN := $(shell plutil -extract LSMinimumSystemVersion raw Resources/Info.plist)
# Development builds identify the commit and any uncommitted changes.
RELEASE_VERSION := $(shell plutil -extract CFBundleShortVersionString raw Resources/Info.plist)
VERSION = $(RELEASE_VERSION)$(addprefix -,$(shell git describe --always --dirty --abbrev=7 --exclude '*' 2>/dev/null))
# Counts up, so macOS opens catalogs with the newest copy of the app.
BUILD_NUMBER = $(or $(shell git rev-list --count HEAD 2>/dev/null),1)
.DEFAULT_GOAL := build
.PHONY: setup-bili test-bili extension test-browser build run test test-collection test-finder test-ui test-catalog-live release standalone verify-standalone test-interface icons
BUNDLED := .build/bundled/TrackCrate.app
MEDIA_TOOLS := $(BUNDLED)/Contents/Resources/MediaTools

# Keep the CLI and its matching Python runtime private to this checkout.
setup-bili:
	UV_CACHE_DIR="$(CURDIR)/.build/uv-cache" uv venv --allow-existing --python 3.13 .build/bili-env
	UV_CACHE_DIR="$(CURDIR)/.build/uv-cache" uv pip install --python .build/bili-env/bin/python 'bilibili-cli @ https://github.com/jackwener/bilibili-cli/archive/0bb2470d44fb26b794d4e160411f36ea7c07d832.zip' 'bilibili-api-python==17.1.4' 'aiohttp==3.14.3'
	.build/bili-env/bin/bili --version

test-bili:
	.build/bili-env/bin/python -I -B Tests/BiliMediaTests.py

$(ASSETS_CAR): $(ASSETS) Resources/Info.plist
	mkdir -p $(APP)/Contents/Resources
	xcrun actool Resources/Assets.xcassets --compile $(APP)/Contents/Resources --platform macosx --minimum-deployment-target $(MACOS_MIN) --app-icon AppIcon --accent-color AccentColor --output-partial-info-plist $(OUT)/assetcatalog_info.plist >/dev/null

extension:
	mkdir -p $(EXTENSION)
	cp Browser/manifest.json Browser/*.js Browser/*.mjs $(EXTENSION)/
	cp -R Browser/_locales $(EXTENSION)/
	cp $(ICONS)/icon_16x16.png $(EXTENSION)/icon16.png
	cp $(ICONS)/icon_32x32.png $(EXTENSION)/icon32.png
	cp $(ICONS)/icon_32x32@2x.png $(EXTENSION)/icon64.png
	cp $(ICONS)/icon_128x128.png $(EXTENSION)/icon128.png

test-browser: extension
	node --test Tests/BrowserTests.mjs
	cp Resources/bili_media.py $(OUT)/
	swiftc $(FLAGS) -D PANEL_TESTS $(SOURCES) Tests/BrowserTests.swift -o $(OUT)/browser-tests
	$(OUT)/browser-tests

build: $(ASSETS_CAR) extension
	mkdir -p $(APP)/Contents/MacOS $(APP)/Contents/Resources
ifeq ($(UNIVERSAL),1)
	swiftc $(FLAGS) -O -whole-module-optimization -target arm64-apple-macosx$(MACOS_MIN) $(SOURCES) -o $(OUT)/TrackCrate-arm64
	swiftc $(FLAGS) -O -whole-module-optimization -target x86_64-apple-macosx$(MACOS_MIN) $(SOURCES) -o $(OUT)/TrackCrate-x86_64
	xcrun lipo -create $(OUT)/TrackCrate-arm64 $(OUT)/TrackCrate-x86_64 -output $(BINARY)
else
	swiftc $(FLAGS) $(SOURCES) -o $(BINARY)
endif
	cp Resources/Info.plist $(APP)/Contents/
	cp -R Resources/*.lproj $(APP)/Contents/Resources/
	plutil -replace CFBundleShortVersionString -string "$(VERSION)" $(APP)/Contents/Info.plist
	plutil -replace CFBundleVersion -string "$(BUILD_NUMBER)" $(APP)/Contents/Info.plist
	cp Resources/bili_media.py Resources/TrackCrate.icns $(APP)/Contents/Resources/
	mkdir -p $(APP)/Contents/Resources/Browser
	cp -R $(EXTENSION)/_locales $(APP)/Contents/Resources/Browser/
	cp $(EXTENSION)/*.json $(EXTENSION)/*.js $(EXTENSION)/*.mjs $(EXTENSION)/*.png $(APP)/Contents/Resources/Browser/
	cp -R Resources/Playlists $(APP)/Contents/Resources/
	codesign --force --sign "$(SIGN_IDENTITY)" $(if $(filter-out -,$(SIGN_IDENTITY)),--options runtime --timestamp) $(APP)
	codesign --verify --strict $(APP)

# Keep the universal build separate from the architecture-specific runtime.
standalone: $(MEDIA_TOOLS)/media-requirements.txt
	$(MAKE) build OUT=.build/bundled UNIVERSAL=0
	$(MAKE) verify-standalone

$(MEDIA_TOOLS)/media-requirements.txt: Scripts/bundle_tools.py Scripts/media-requirements.txt
	python3 -I -B Scripts/bundle_tools.py "$(MEDIA_TOOLS)" "$(SIGN_IDENTITY)"
	touch "$@"

verify-standalone:
	python3 -I -B Scripts/bundle_tools.py "$(MEDIA_TOOLS)" --verify
	codesign --verify --deep --strict "$(BUNDLED)"

release:
	$(MAKE) build OUT=.build/release UNIVERSAL=1 VERSION="$(RELEASE_VERSION)"

run: build
	open $(APP)

test-collection:
	mkdir -p .build
	swiftc $(FLAGS) $(addprefix Sources/TrackCrate/,Engine.swift Platforms.swift BiliCLI.swift Sites.swift $(AGENTS) Bilibili.swift Collection.swift CatalogFile.swift Tags.swift LocalTrack.swift) Tests/AppleCatalog.swift Tests/CollectionTests.swift Tests/CatalogTests.swift -o .build/collection-tests
	.build/collection-tests

test-finder:
	mkdir -p .build
	swiftc $(FLAGS) $(addprefix Sources/TrackCrate/,Engine.swift Platforms.swift BiliCLI.swift Sites.swift $(AGENTS) Bilibili.swift Collection.swift Finding.swift CluePicture.swift VideoClues.swift RecordingRanker.swift CatalogFile.swift Tags.swift LocalTrack.swift) Tests/FinderTests.swift Tests/DiscoveryTests.swift Tests/AgentTests.swift -o .build/finder-tests
	.build/finder-tests

# Opt in to a real catalog run. No media or model requests.
test-catalog-live:
	mkdir -p .build
	swiftc $(FLAGS) -O $(addprefix Sources/TrackCrate/,Engine.swift Platforms.swift BiliCLI.swift Sites.swift $(AGENTS) Bilibili.swift Collection.swift CatalogFile.swift Tags.swift LocalTrack.swift RecordingRanker.swift) Tests/AppleCatalog.swift Tests/CatalogBenchmark.swift -o .build/catalog-benchmark
	.build/catalog-benchmark

icons:
	mkdir -p .build/ui-review
	cat Sources/TrackCrate/PlayInOrder.swift Scripts/IconReview.swift > .build/ui-review/icons.swift
	swift -module-cache-path .build/cache .build/ui-review/icons.swift

test-interface:
	mkdir -p .build/interface
	cp -R Resources/*.lproj .build/interface/
	swiftc $(FLAGS) Sources/TrackCrate/Localization.swift Sources/TrackCrate/Icons.swift Sources/TrackCrate/PlayInOrder.swift Tests/InterfaceTests.swift -o .build/interface/check
	.build/interface/check

test: test-collection test-finder test-interface
	mkdir -p .build
	swiftc $(FLAGS) $(addprefix Sources/TrackCrate/,Engine.swift Platforms.swift BiliCLI.swift Sites.swift $(AGENTS) Bilibili.swift Collection.swift CatalogFile.swift Tags.swift LocalTrack.swift) Tests/main.swift -o .build/tests
	.build/tests

test-ui:
	mkdir -p .build
	cp Resources/bili_media.py .build/
	swiftc $(FLAGS) -D PANEL_TESTS $(SOURCES) Tests/PanelTests.swift Tests/FlowTests.swift Tests/MCPTests.swift -o .build/panel-tests
	.build/panel-tests
