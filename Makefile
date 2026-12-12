SOURCES := $(wildcard Sources/TrackCrate/*.swift)
APP := .build/TrackCrate.app
FLAGS := -enable-bare-slash-regex -module-cache-path .build/cache
.PHONY: build run test
build:
	mkdir -p $(APP)/Contents/MacOS $(APP)/Contents/Resources
	swiftc $(FLAGS) $(SOURCES) -o $(APP)/Contents/MacOS/TrackCrate
	cp Resources/Info.plist $(APP)/Contents/
	cp Resources/TrackCrate.icns $(APP)/Contents/Resources/
	cp -R Resources/Playlists $(APP)/Contents/Resources/
	codesign --force --sign - $(APP)
	codesign --verify $(APP)

run: build
	open $(APP)

test:
	mkdir -p .build
	swiftc $(FLAGS) Sources/TrackCrate/Engine.swift Sources/TrackCrate/Bilibili.swift Tests/main.swift -o .build/tests
	.build/tests
