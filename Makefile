.PHONY: test test-isolated test-release

test: test-isolated .build/ShortcutTests
	.build/ShortcutTests

# No visible windows, global shortcut registration, microphone or output device access.
test-isolated: test-release test-startup test-masking .build/OutputMixTests .build/LoudnessTests .build/WaveformTests .build/RouteTests .build/EngineTests .build/PlayerTests .build/QuickMenuTests
	.build/OutputMixTests
	.build/LoudnessTests
	.build/WaveformTests
	.build/RouteTests
	.build/EngineTests
	.build/PlayerTests
	.build/QuickMenuTests

test-release:
	xcrun python3 -B Tests/ReleaseTests.py

.PHONY: test-startup
test-startup: .build/StartupTests .build/StreamStartupTests
	.build/StartupTests
	.build/StreamStartupTests

.build/LoudnessTests: Tests/LoudnessTests.cpp DSP/Loudness.cpp DSP/Loudness.hpp
	mkdir -p .build
	xcrun clang++ -std=c++17 -Wall -Wextra -Werror -O2 -IDSP DSP/Loudness.cpp Tests/LoudnessTests.cpp -o $@

.PHONY: test-masking
test-masking: .build/MaskerTests .build/RecurringSoundsTests .build/MaskingCoverageTests
	.build/MaskerTests
	.build/RecurringSoundsTests
	.build/MaskingCoverageTests

.build/RecurringSoundsTests: Tests/RecurringSoundsTests.cpp DSP/RecurringSounds.cpp DSP/RecurringSounds.hpp DSP/Masker.h
	mkdir -p .build
	xcrun clang++ -std=c++17 -Wall -Wextra -Werror -O2 -IDSP DSP/RecurringSounds.cpp $< -o $@

.build/MaskerTests: Tests/MaskerTests.cpp DSP/Masker.cpp DSP/Masker.h DSP/RecurringSounds.cpp DSP/RecurringSounds.hpp
	mkdir -p .build
	xcrun clang++ -std=c++17 -Wall -Wextra -Werror -O2 -IDSP DSP/Masker.cpp DSP/RecurringSounds.cpp Tests/MaskerTests.cpp -o $@

SWIFT_FLAGS = -swift-version 6 -target $(shell uname -m)-apple-macosx26.0 -module-cache-path .build/SwiftCache
AUDIO_SOURCES = $(wildcard App/Audio/*.swift)
WAVEFORM_SOURCES = $(wildcard App/Views/*Waveform*.swift) App/Views/PlayerSize.swift
DSP_OBJECTS = .build/Masker.o .build/RecurringSounds.o .build/Loudness.o .build/OutputMix.o

.build/OutputMixTests: Tests/OutputMixTests.cpp $(DSP_OBJECTS)
	xcrun clang++ -std=c++17 -Wall -Wextra -Werror -O2 -IDSP $^ -framework CoreAudio -o $@

.build/MaskingCoverageTests: Tests/MaskingCoverageTests.cpp $(DSP_OBJECTS)
	xcrun clang++ -std=c++17 -Wall -Wextra -Werror -O2 -IDSP $^ -framework CoreAudio -framework Accelerate -o $@

.build/Loudness.o: DSP/Loudness.cpp DSP/Loudness.hpp
	mkdir -p .build
	xcrun clang++ -std=c++17 -mmacosx-version-min=26.0 -O2 -c $< -o $@

.build/OutputMix.o: DSP/OutputMix.cpp DSP/OutputMix.h DSP/Masker.h DSP/Loudness.hpp DSP/Bridge.h
	mkdir -p .build
	xcrun clang++ -std=c++17 -mmacosx-version-min=26.0 -O2 -c $< -o $@

.build/RecurringSounds.o: DSP/RecurringSounds.cpp DSP/RecurringSounds.hpp DSP/Masker.h
	mkdir -p .build
	xcrun clang++ -std=c++17 -mmacosx-version-min=26.0 -O2 -c $< -o $@

.build/Masker.o: DSP/Masker.cpp DSP/Masker.h DSP/RecurringSounds.hpp
	mkdir -p .build
	xcrun clang++ -std=c++17 -mmacosx-version-min=26.0 -O2 -c $< -o $@

.build/WaveformTests: Tests/WaveformTests.swift App/Views/WaveformGeometry.swift $(AUDIO_SOURCES) $(DSP_OBJECTS)
	xcrun swiftc $(SWIFT_FLAGS) -import-objc-header DSP/Bridge.h $^ -lc++ -o $@

.build/RouteTests: Tests/RouteTests.swift App/Audio/AudioRoute.swift
	mkdir -p .build
	xcrun swiftc $(SWIFT_FLAGS) $^ -o $@

.build/EngineTests: Tests/EngineTests.swift $(AUDIO_SOURCES) $(DSP_OBJECTS)
	xcrun swiftc $(SWIFT_FLAGS) -import-objc-header DSP/Bridge.h $^ -lc++ -o $@

.build/StreamStartupTests: Tests/StreamStartupTests.swift $(AUDIO_SOURCES) $(DSP_OBJECTS)
	xcrun swiftc $(SWIFT_FLAGS) -import-objc-header DSP/Bridge.h $^ -lc++ -o $@

.build/PlayerTests: Tests/PlayerTests.swift $(AUDIO_SOURCES) $(wildcard App/Model/*.swift) $(DSP_OBJECTS)
	xcrun swiftc $(SWIFT_FLAGS) -import-objc-header DSP/Bridge.h $^ -lc++ -o $@

.PHONY: build debug
XCODEBUILD = xcodebuild -project "Double Active.xcodeproj" -scheme "Double Active" -derivedDataPath .build/Xcode -destination "platform=macOS,arch=$(shell uname -m)" -quiet

build:
	@set -e; stamp="$$(xcrun python3 -B Scripts/release.py prepare)"; \
	$(XCODEBUILD) -configuration Release build; \
	xcrun python3 -B Scripts/release.py record "$(APP)" "$$stamp"

debug:
	$(XCODEBUILD) -configuration Debug build

# The asset compiler can reuse a service from another working directory.
# Bind both the catalog and all generated files to the current checkout.
GALLERY_CATALOG = xcrun actool "$(CURDIR)/App/Assets.xcassets" --compile "$(CURDIR)/.build" --platform macosx --target-device mac --minimum-deployment-target 26.0 --warnings --notices --output-format human-readable-text
ICON_COMPOSER = "$(shell xcode-select -p)/../Applications/Icon Composer.app/Contents/Executables/ictool" App/AppIcon.icon --export-image --platform macOS --width 512 --height 512 --scale 1

.PHONY: gallery
gallery: .build/Gallery
	$(GALLERY_CATALOG)
	$(ICON_COMPOSER) --rendition Default --output-file .build/Icon.png
	$(ICON_COMPOSER) --rendition Dark --output-file .build/IconDark.png
	.build/Gallery

.build/GalleryAssets.swift: $(wildcard App/Assets.xcassets/*/Contents.json) Makefile
	mkdir -p .build
	$(GALLERY_CATALOG) --bundle-identifier com.virgileblais.DoubleActive --generate-swift-asset-symbol-extensions NO --generate-swift-asset-symbols "$(CURDIR)/$@" --generate-objc-asset-symbols "$(CURDIR)/.build/GalleryAssets.h" --generate-asset-symbol-index "$(CURDIR)/.build/GalleryAssets.plist"

.build/Gallery: Tests/Gallery.swift .build/GalleryAssets.swift $(wildcard App/*/*.swift) $(DSP_OBJECTS)
	xcrun swiftc $(SWIFT_FLAGS) -import-objc-header DSP/Bridge.h $^ -lc++ -o $@

.build/QuickMenuTests: Tests/QuickMenuTests.swift .build/GalleryAssets.swift $(wildcard App/*/*.swift) $(DSP_OBJECTS)
	xcrun swiftc $(SWIFT_FLAGS) -import-objc-header DSP/Bridge.h $^ -lc++ -o $@

.build/StartupTests: Tests/StartupTests.swift .build/GalleryAssets.swift $(wildcard App/*/*.swift) $(DSP_OBJECTS)
	xcrun swiftc $(SWIFT_FLAGS) -import-objc-header DSP/Bridge.h $^ -lc++ -o $@

.build/ShortcutTests: Tests/ShortcutTests.swift App/System/GlobalShortcut.swift
	mkdir -p .build
	xcrun swiftc $(SWIFT_FLAGS) $^ -o $@

APP = .build/Xcode/Build/Products/Release/Double Active.app

.PHONY: smoke
smoke: build .build/LaunchTests
	.build/LaunchTests "$(APP)"

.build/LaunchTests: Tests/LaunchTests.swift App/Views/PlayerSize.swift
	mkdir -p .build
	xcrun swiftc $(SWIFT_FLAGS) -parse-as-library $^ -o $@

.PHONY: test-output
test-output: .build/OutputTests
	.build/OutputTests

.build/OutputTests: Tests/OutputTests.swift $(AUDIO_SOURCES) $(DSP_OBJECTS)
	xcrun swiftc $(SWIFT_FLAGS) -import-objc-header DSP/Bridge.h $^ -lc++ -o $@

.build/BrandingTests: Tests/BrandingTests.swift
	mkdir -p .build
	xcrun swiftc $(SWIFT_FLAGS) -parse-as-library $< -o $@

.PHONY: test-branding dmg
test-branding: build .build/BrandingTests
	.build/BrandingTests "$(APP)"

dmg: test-branding
	Scripts/package.sh "$(APP)"

.PHONY: test-waveform
test-waveform: .build/WaveformRenderingTests
	.build/WaveformRenderingTests

.build/WaveformRenderingTests: Tests/WaveformRenderingTests.swift $(WAVEFORM_SOURCES) $(AUDIO_SOURCES) $(DSP_OBJECTS)
	xcrun swiftc $(SWIFT_FLAGS) -O -import-objc-header DSP/Bridge.h $^ -lc++ -o $@

# Opt-in. Shows the macOS system audio permission dialog for a separate test app.
.PHONY: test-access
test-access: build .build/AccessTests
	Scripts/test-access.sh "$(APP)"

.build/AccessTests: Tests/AccessTests.swift $(AUDIO_SOURCES) $(DSP_OBJECTS)
	xcrun swiftc $(SWIFT_FLAGS) -import-objc-header DSP/Bridge.h $^ -lc++ -o $@

# Opt-in only. Use a dedicated desktop session. This test opens a popover and Settings.
MENU_TEST = .build/MenuBarTests.app/Contents
.PHONY: test-menu-bar-ui
test-menu-bar-ui: $(MENU_TEST)/MacOS/MenuBarTests
	$(MENU_TEST)/MacOS/MenuBarTests

$(MENU_TEST)/MacOS/MenuBarTests: Tests/MenuBarTests.swift .build/GalleryAssets.swift $(wildcard App/*/*.swift) $(DSP_OBJECTS) Config/App-Info.plist
	mkdir -p $(MENU_TEST)/MacOS $(MENU_TEST)/Resources
	$(GALLERY_CATALOG)
	cp .build/Assets.car $(MENU_TEST)/Resources/
	cp Config/App-Info.plist $(MENU_TEST)/Info.plist
	plutil -insert CFBundleIdentifier -string com.virgileblais.DoubleActive.MenuBarTests $(MENU_TEST)/Info.plist
	plutil -insert CFBundleExecutable -string MenuBarTests $(MENU_TEST)/Info.plist
	plutil -insert CFBundlePackageType -string APPL $(MENU_TEST)/Info.plist
	xcrun swiftc $(SWIFT_FLAGS) -j 4 -import-objc-header DSP/Bridge.h $(filter %.swift %.o,$^) -lc++ -o $@
