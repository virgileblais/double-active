.PHONY: test

test: .build/MaskerTests
	.build/MaskerTests

.build/MaskerTests: Tests/MaskerTests.cpp DSP/Masker.cpp DSP/Masker.h
	mkdir -p .build
	xcrun clang++ -std=c++17 -Wall -Wextra -Werror -O2 -IDSP DSP/Masker.cpp Tests/MaskerTests.cpp -o $@
