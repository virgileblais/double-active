.PHONY: test test-release

test: test-release .build/OutputMixTests .build/LoudnessTests .build/WaveformTests .build/RouteTests .build/MaskerTests .build/EngineTests .build/PlayerTests .build/ShortcutTests
	.build/OutputMixTests
	.build/LoudnessTests
	.build/WaveformTests
	.build/RouteTests
	.build/MaskerTests
	.build/EngineTests
	.build/PlayerTests
	.build/ShortcutTests

test-release:
	xcrun python3 -B Tests/ReleaseTests.py

.build/LoudnessTests: Tests/LoudnessTests.cpp DSP/Loudness.cpp DSP/Loudness.hpp
	mkdir -p .build
	xcrun clang++ -std=c++17 -Wall -Wextra -Werror -O2 -IDSP DSP/Loudness.cpp Tests/LoudnessTests.cpp -o $@

.build/MaskerTests: Tests/MaskerTests.cpp DSP/Masker.cpp DSP/Masker.h
	mkdir -p .build
	xcrun clang++ -std=c++17 -Wall -Wextra -Werror -O2 -IDSP DSP/Masker.cpp Tests/MaskerTests.cpp -o $@

SWIFT_FLAGS = -swift-version 6 -target $(shell uname -m)-apple-macosx26.0 -module-cache-path .build/SwiftCache
AUDIO_SOURCES = $(wildcard App/Audio/*.swift)
WAVEFORM_SOURCES = $(wildcard App/Views/*Waveform*.swift)
DSP_OBJECTS = .build/Masker.o .build/Loudness.o .build/OutputMix.o

.build/OutputMixTests: Tests/OutputMixTests.cpp $(DSP_OBJECTS)
	xcrun clang++ -std=c++17 -Wall -Wextra -Werror -O2 -IDSP $^ -framework CoreAudio -o $@

.build/Loudness.o: DSP/Loudness.cpp DSP/Loudness.hpp
	mkdir -p .build
	xcrun clang++ -std=c++17 -mmacosx-version-min=26.0 -O2 -c $< -o $@

.build/OutputMix.o: DSP/OutputMix.cpp DSP/OutputMix.h DSP/Masker.h DSP/Loudness.hpp DSP/Bridge.h
	mkdir -p .build
	xcrun clang++ -std=c++17 -mmacosx-version-min=26.0 -O2 -c $< -o $@

.build/Masker.o: DSP/Masker.cpp DSP/Masker.h
	mkdir -p .build
	xcrun clang++ -std=c++17 -mmacosx-version-min=26.0 -O2 -c $< -o $@

.build/WaveformTests: Tests/WaveformTests.swift App/Views/WaveformGeometry.swift $(AUDIO_SOURCES) $(DSP_OBJECTS)
	xcrun swiftc $(SWIFT_FLAGS) -import-objc-header DSP/Bridge.h $^ -lc++ -o $@

.build/RouteTests: Tests/RouteTests.swift App/Audio/AudioRoute.swift
	mkdir -p .build
	xcrun swiftc $(SWIFT_FLAGS) $^ -o $@

.build/EngineTests: Tests/EngineTests.swift $(AUDIO_SOURCES) $(DSP_OBJECTS)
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

.PHONY: gallery
gallery: .build/Gallery
	"$(shell xcode-select -p)/../Applications/Icon Composer.app/Contents/Executables/ictool" App/AppIcon.icon --export-image --output-file .build/Icon.png --platform macOS --rendition Default --width 512 --height 512 --scale 1
	.build/Gallery

.build/Gallery: Tests/Gallery.swift $(wildcard App/*/*.swift) $(DSP_OBJECTS)
	xcrun swiftc $(SWIFT_FLAGS) -import-objc-header DSP/Bridge.h $^ -lc++ -o $@

.build/ShortcutTests: Tests/ShortcutTests.swift App/System/GlobalShortcut.swift
	mkdir -p .build
	xcrun swiftc $(SWIFT_FLAGS) $^ -o $@

APP = .build/Xcode/Build/Products/Release/Double Active.app

.PHONY: smoke
smoke: build .build/LaunchTests
	.build/LaunchTests "$(APP)"

.build/LaunchTests: Tests/LaunchTests.swift
	mkdir -p .build
	xcrun swiftc $(SWIFT_FLAGS) -parse-as-library $< -o $@

.PHONY: test-output
test-output: .build/OutputTests
	.build/OutputTests

.build/OutputTests: Tests/OutputTests.swift $(AUDIO_SOURCES) $(DSP_OBJECTS)
	xcrun swiftc $(SWIFT_FLAGS) -import-objc-header DSP/Bridge.h $^ -lc++ -o $@

.PHONY: dmg
dmg: build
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
