APP        := build/OruBar.app
BIN        := $(APP)/Contents/MacOS/OruBar
SOURCES    := $(wildcard Sources/*.swift)
RESOURCES  := Resources/Info.plist Resources/AppIcon.icns

# Put `SIGN_ID := <identity or SHA-1>` in local.mk (gitignored) to sign with your own
# certificate; otherwise the app is ad-hoc signed. A stable identity matters here: with
# ad-hoc signing macOS forgets the Accessibility grant on every rebuild.
-include local.mk
SIGN_ID    ?= -
# `make release`: Developer ID identity and notarytool keychain profile (override in local.mk).
RELEASE_ID     ?= Developer ID Application: Nesin Technologies LLP (G6F5XSRP34)
NOTARY_PROFILE ?= orubar
VERSION    := $(shell /usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' Resources/Info.plist)
MIN_MACOS  := 15.0
SWIFTFLAGS := -O -whole-module-optimization -swift-version 5 -module-cache-path build/cache

.PHONY: all clean install run test testbuild release icon

all: $(BIN)

# Unit tests for the pure parts (no XCTest; runs with the Command Line Tools).
test:
	@mkdir -p build/obj
	swiftc -swift-version 5 -module-cache-path build/cache Sources/FuzzyMatcher.swift Tests/main.swift -o build/obj/tests
	./build/obj/tests

$(BIN): $(SOURCES) $(RESOURCES)
	@mkdir -p $(APP)/Contents/MacOS $(APP)/Contents/Resources build/obj
	swiftc $(SWIFTFLAGS) -target arm64-apple-macos$(MIN_MACOS)  $(SOURCES) -o build/obj/OruBar-arm64
	swiftc $(SWIFTFLAGS) -target x86_64-apple-macos$(MIN_MACOS) $(SOURCES) -o build/obj/OruBar-x86_64
	lipo -create build/obj/OruBar-arm64 build/obj/OruBar-x86_64 -output $(BIN)
	strip -x $(BIN)
	cp Resources/Info.plist $(APP)/Contents/Info.plist
	cp Resources/AppIcon.icns $(APP)/Contents/Resources/
	codesign --force --sign "$(SIGN_ID)" $(APP)

# A copy with the scripted input driver from Sources/DebugTools.swift compiled in, for end-to-end
# testing. Signed like the normal build so it shares the Accessibility grant. Never ship this one.
TESTAPP := build/test/OruBar.app
testbuild: $(SOURCES) $(RESOURCES)
	@mkdir -p $(TESTAPP)/Contents/MacOS $(TESTAPP)/Contents/Resources build/obj
	swiftc $(SWIFTFLAGS) -D DEBUG_TOOLS $(SOURCES) -o $(TESTAPP)/Contents/MacOS/OruBar
	cp Resources/Info.plist $(TESTAPP)/Contents/Info.plist
	cp Resources/AppIcon.icns $(TESTAPP)/Contents/Resources/
	codesign --force --sign "$(SIGN_ID)" $(TESTAPP)
	@printf 'import Foundation\nDistributedNotificationCenter.default().postNotificationName(.init("io.nesin.orubar.debug"), object: CommandLine.arguments.dropFirst().joined(separator: " "), userInfo: nil, deliverImmediately: true)\nRunLoop.current.run(until: Date().addingTimeInterval(0.1))\n' > build/obj/dbg.swift
	swiftc -module-cache-path build/cache build/obj/dbg.swift -o build/obj/dbg

# Stops any running copy, installs to /Applications and starts the new build.
install: $(BIN)
	-pkill -x OruBar
	rm -rf /Applications/OruBar.app
	cp -R $(APP) /Applications/OruBar.app
	open /Applications/OruBar.app
	@echo "Installed to /Applications/OruBar.app"

# Developer ID sign + notarize + staple a copy in build/release, then zip it for download.
release: $(BIN)
	@APP="$(APP)" RELEASE_ID="$(RELEASE_ID)" NOTARY_PROFILE="$(NOTARY_PROFILE)" VERSION="$(VERSION)" scripts/release.sh

# Redraws Resources/AppIcon.icns from scripts/make-icon.swift. Only needed when the icon changes.
icon:
	swift scripts/make-icon.swift build/AppIcon.iconset
	iconutil -c icns build/AppIcon.iconset -o Resources/AppIcon.icns

run: $(BIN)
	-pkill -x OruBar
	open $(APP)

clean:
	rm -rf build
