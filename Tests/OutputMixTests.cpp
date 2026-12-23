#include "OutputMix.h"

#include <algorithm>
#include <array>
#include <atomic>
#include <cassert>
#include <cmath>
#include <cstdio>
#include <thread>

namespace {
constexpr int frames = 1024;
constexpr double tau = 6.283185307179586;
using Stereo = std::array<float, 2 * frames>;

struct IO {
    Stereo dry{}, wet{};
    AudioBufferList in{1, {{2, sizeof(dry), dry.data()}}};
    AudioBufferList out{1, {{2, sizeof(wet), wet.data()}}};

    void render(DAOutputMix* bus) {
        assert(DAOutputRender(0, nullptr, &in, nullptr, &out, nullptr, bus) == noErr);
    }
};

void checkSignalGate() {
    auto* bus = DAOutputCreate(48000, 2, 0, DAOutputChecking);
    IO io;
    io.render(bus);
    assert(!DAOutputHasSignal(bus));
    io.dry.fill(0.02f);
    io.render(bus);
    assert(DAOutputHasSignal(bus));
    for (auto x : io.wet) assert(x == 0);
    assert(!DAOutputInvalid(bus));
    DAOutputDestroy(bus);
}

void checkMix() {
    auto* bus = DAOutputCreate(48000, 2, 0, DAOutputReducing);
    auto* mask = DACreate(48000, 1);
    DAOutputSetLevel(bus, 75, 95);
    DAOutputSetMasker(bus, mask);
    DAOutputSetPlaying(bus, true);
    IO io;
    std::array<float, frames> room{};
    for (int n = 0; n < 100; ++n) {
        for (int i = 0; i < frames; ++i) {
            const double t = (n * frames + i) / 48000.0;
            io.dry[2*i] = 0.7 * std::sin(tau * 1000 * t);
            room[i] = 0.08 * std::sin(tau * 250 * t);
        }
        DAAnalyze(mask, room.data(), frames, 1, 48000);
        io.render(bus);
    }
    assert(DAOutputCallbacks(bus) == 100);
    assert(DAOutputFrames(mask) == 100 * frames);
    assert(DAOutputMaskGain(bus) == 1);
    assert(std::abs(DAOutputMeanSquare(bus) - 0.01f) < 0.001f);
    assert(DAOutputReduction(bus) > 0.18 && DAOutputReduction(bus) < 0.21);
    double left = 0, right = 0;
    for (int i = 0; i < frames; ++i) {
        left += io.wet[2*i] * io.wet[2*i];
        right += io.wet[2*i+1] * io.wet[2*i+1];
    }
    // External audio only in L. R contains the same gain applied to the mask.
    assert(std::abs(std::sqrt(left/frames) - 0.1) < 0.005);
    assert(std::sqrt(right/frames) > 0.0004 && std::sqrt(right/frames) < 0.004);
    DAOutputSetPlaying(bus, false);
    for (int i = 0; i < 6; ++i) io.render(bus);
    DAOutputSetMasker(bus, nullptr);
    DADestroy(mask);
    io.render(bus);
    assert(DAOutputMaskGain(bus) == 0);
    assert(DAOutputReduction(bus) < 0.22);
    for (int i = 0; i < frames; ++i) assert(io.wet[2*i+1] == 0);
    DAOutputDestroy(bus);
}

void checkLayouts() {
    auto* bus = DAOutputCreate(48000, 2, 1, DAOutputReducing);
    DAOutputSetLevel(bus, 75, 85);
    struct List { UInt32 count; AudioBuffer data[3]; };
    std::array<float, frames> physical{}, l{}, r{};
    physical.fill(0.9f);
    l.fill(0.003f);
    r.fill(-0.008f);
    List streams{3, {{1, sizeof(physical), physical.data()}, {1, sizeof(l), l.data()}, {1, sizeof(r), r.data()}}};
    IO io;
    auto* in = reinterpret_cast<AudioBufferList*>(&streams);
    DAOutputRender(0, nullptr, in, nullptr, &io.out, nullptr, bus);
    assert(!DAOutputInvalid(bus));
    for (int i = 624; i < frames; ++i) {
        assert(io.wet[2*i] == l[i] && io.wet[2*i+1] == r[i]);
    }
    streams.data[2].mDataByteSize -= sizeof(float);
    DAOutputRender(0, nullptr, in, nullptr, &io.out, nullptr, bus);
    assert(DAOutputInvalid(bus));
    for (float x : io.wet) assert(x == 0);
    streams.data[2].mDataByteSize += sizeof(float);
    DAOutputRender(0, nullptr, in, nullptr, &io.out, nullptr, bus);
    assert(!DAOutputInvalid(bus));
    DAOutputDestroy(bus);
    assert(!DAOutputCreate(0, 2, 0, DAOutputReducing));
    assert(!DAOutputCreate(48000, 33, 0, DAOutputReducing));
}

void checkDetach() {
    auto* direct = DAOutputCreate(24000, 2, 0, DAOutputDirect);
    IO io;
    io.dry.fill(0.25f);
    io.render(direct);
    for (auto x : io.wet) assert(x == 0);
    std::atomic<bool> done{false};
    std::thread callback([&] { while (!done.load()) io.render(direct); });
    std::array<float, frames> samples{};
    for (unsigned i = 0; i < 100; ++i) {
        auto* mask = DACreate(48000, i);
        DAAnalyze(mask, samples.data(), frames, 1, 48000);
        DAOutputSetMasker(direct, mask);
        DAOutputSetPlaying(direct, true);
        while (!DAOutputFrames(mask)) std::this_thread::yield();
        DAOutputSetMasker(direct, nullptr);
        DADestroy(mask);
    }
    done.store(true);
    callback.join();
    DAOutputDestroy(direct);
}
}

int main() {
    checkSignalGate();
    checkMix();
    checkLayouts();
    checkDetach();
    std::puts("PASS: permission gate, linked app + masking mix, independent pause, duplex isolation, format faults and concurrent detachment");
}
