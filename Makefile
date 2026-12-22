.PHONY: test

test: .build/MaskerTests .build/EngineTests .build/PlayerTests
	.build/MaskerTests
	.build/EngineTests
	.build/PlayerTests

.build/MaskerTests: Tests/MaskerTests.cpp DSP/Masker.cpp DSP/Masker.h
	mkdir -p .build
	xcrun clang++ -std=c++17 -Wall -Wextra -Werror -O2 -IDSP DSP/Masker.cpp Tests/MaskerTests.cpp -o $@

SWIFT_FLAGS = -swift-version 6 -target $(shell uname -m)-apple-macosx26.0 -module-cache-path .build/SwiftCache
AUDIO_SOURCES = $(wildcard App/Audio/*.swift)

.build/Masker.o: DSP/Masker.cpp DSP/Masker.h
	mkdir -p .build
	xcrun clang++ -std=c++17 -mmacosx-version-min=26.0 -O2 -c $< -o $@

.build/EngineTests: Tests/EngineTests.swift $(AUDIO_SOURCES) .build/Masker.o
	xcrun swiftc $(SWIFT_FLAGS) -import-objc-header DSP/Masker.h $^ -lc++ -o $@

.build/PlayerTests: Tests/PlayerTests.swift $(AUDIO_SOURCES) $(wildcard App/Model/*.swift) .build/Masker.o
	xcrun swiftc $(SWIFT_FLAGS) -import-objc-header DSP/Masker.h $^ -lc++ -o $@
