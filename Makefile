SOURCES := $(wildcard Sources/TrackCrate/*.swift)
ASSETS := Resources/Assets.xcassets/Contents.json $(wildcard Resources/Assets.xcassets/AppIcon.appiconset/*)
OUT := .build
APP := $(OUT)/TrackCrate.app
BINARY := $(APP)/Contents/MacOS/TrackCrate
ASSETS_CAR := $(APP)/Contents/Resources/Assets.car
FLAGS := -enable-bare-slash-regex -module-cache-path .build/cache
SIGN_IDENTITY ?= -
MACOS_MIN := $(shell plutil -extract LSMinimumSystemVersion raw Resources/Info.plist)
# 0.1.0-0dc3c5d: the version in Info.plist and the commit it is built from, with -dirty for uncommitted changes.
VERSION = $(shell plutil -extract CFBundleShortVersionString raw Resources/Info.plist)$(addprefix -,$(shell git describe --always --dirty --abbrev=7 --exclude '*' 2>/dev/null))
# Counts up, so macOS opens catalogs with the newest copy of the app.
BUILD_NUMBER = $(or $(shell git rev-list --count HEAD 2>/dev/null),1)
.DEFAULT_GOAL := build
.PHONY: build run test test-collection test-finder test-ui test-catalog-live release

$(ASSETS_CAR): $(ASSETS) Resources/Info.plist
	mkdir -p $(APP)/Contents/Resources
	xcrun actool Resources/Assets.xcassets --compile $(APP)/Contents/Resources --platform macosx --minimum-deployment-target $(MACOS_MIN) --app-icon AppIcon --output-partial-info-plist $(OUT)/assetcatalog_info.plist >/dev/null

build: $(ASSETS_CAR)
	mkdir -p $(APP)/Contents/MacOS $(APP)/Contents/Resources
ifeq ($(UNIVERSAL),1)
	swiftc $(FLAGS) -O -whole-module-optimization -target arm64-apple-macosx$(MACOS_MIN) $(SOURCES) -o $(OUT)/TrackCrate-arm64
	swiftc $(FLAGS) -O -whole-module-optimization -target x86_64-apple-macosx$(MACOS_MIN) $(SOURCES) -o $(OUT)/TrackCrate-x86_64
	xcrun lipo -create $(OUT)/TrackCrate-arm64 $(OUT)/TrackCrate-x86_64 -output $(BINARY)
else
	swiftc $(FLAGS) $(SOURCES) -o $(BINARY)
endif
	cp Resources/Info.plist $(APP)/Contents/
	plutil -replace CFBundleShortVersionString -string "$(VERSION)" $(APP)/Contents/Info.plist
	plutil -replace CFBundleVersion -string "$(BUILD_NUMBER)" $(APP)/Contents/Info.plist
	cp Resources/TrackCrate.icns $(APP)/Contents/Resources/
	cp -R Resources/Playlists $(APP)/Contents/Resources/
	codesign --force --sign "$(SIGN_IDENTITY)" $(if $(filter-out -,$(SIGN_IDENTITY)),--options runtime --timestamp) $(APP)
	codesign --verify --strict $(APP)

release:
	$(MAKE) build OUT=.build/release UNIVERSAL=1

run: build
	open $(APP)

test-collection:
	mkdir -p .build
	swiftc $(FLAGS) $(addprefix Sources/TrackCrate/,Engine.swift Sites.swift Subscription.swift Bilibili.swift Collection.swift CatalogFile.swift LocalTrack.swift) Tests/AppleCatalog.swift Tests/CollectionTests.swift Tests/CatalogTests.swift -o .build/collection-tests
	.build/collection-tests

test-finder:
	mkdir -p .build
	swiftc $(FLAGS) $(addprefix Sources/TrackCrate/,Engine.swift Sites.swift Subscription.swift Bilibili.swift Collection.swift Finding.swift VideoClues.swift RecordingRanker.swift CatalogFile.swift LocalTrack.swift) Tests/FinderTests.swift Tests/DiscoveryTests.swift -o .build/finder-tests
	.build/finder-tests

# Opt in to a real catalog run. No media or model requests.
test-catalog-live:
	mkdir -p .build
	swiftc $(FLAGS) -O $(addprefix Sources/TrackCrate/,Engine.swift Sites.swift Subscription.swift Bilibili.swift Collection.swift CatalogFile.swift LocalTrack.swift RecordingRanker.swift) Tests/AppleCatalog.swift Tests/CatalogBenchmark.swift -o .build/catalog-benchmark
	.build/catalog-benchmark

test: test-collection test-finder
	mkdir -p .build
	swiftc $(FLAGS) $(addprefix Sources/TrackCrate/,Engine.swift Sites.swift Subscription.swift Bilibili.swift Collection.swift CatalogFile.swift LocalTrack.swift) Tests/main.swift -o .build/tests
	.build/tests

test-ui:
	mkdir -p .build
	swiftc $(FLAGS) -D PANEL_TESTS $(SOURCES) Tests/PanelTests.swift Tests/FlowTests.swift -o .build/panel-tests
	.build/panel-tests
