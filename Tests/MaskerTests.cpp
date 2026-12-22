#include "Masker.h"

#include <algorithm>
#include <cassert>
#include <cmath>
#include <iostream>
#include <memory>
#include <thread>
#include <vector>

namespace {
constexpr int block = 480;
constexpr double tau = 6.283185307179586;

struct Fixture {
    std::unique_ptr<DAMasker, decltype(&DADestroy)> state;
    DAMasker *m;
    float left[block], right[block];

    explicit Fixture(double rate = 48000)
        : state(DACreate(rate, 42), DADestroy), m(state.get()) {
        assert(m);
        DAConfigure(m, 0.6f, 1, -18);
    }

    void render() { DARender(m, left, right, block); }

    void listen(double hz, double otherHz = 0, int blocks = 2800) {
        float samples[block * 2];
        for (int b = 0; b < blocks; b++) {
            for (int i = 0; i < block; i++) {
                const double t = double(b * block + i) / 48000;
                samples[2 * i] = 0.14 * (std::sin(tau * hz * t) + std::sin(tau * otherHz * t));
                samples[2 * i + 1] = NAN;
            }
            DAAnalyze(m, samples, block, 2, 48000);
            render();
        }
    }

    int dominant() const {
        int best = 0;
        for (int i = 1; i < DABandCount; i++) {
            if (DABandGain(m, i) > DABandGain(m, best)) best = i;
        }
        return best;
    }

    double measure(float peakDBFS, int blocks = 100) {
        double sum = 0;
        for (int b = 0; b < blocks; b++) {
            render();
            for (auto channel : {left, right}) {
                for (int i = 0; i < block; i++) {
                    assert(std::isfinite(channel[i]));
                    assert(std::abs(channel[i]) <= std::pow(10., peakDBFS / 20.) + 1e-7);
                    sum += channel[i] * channel[i];
                }
            }
        }
        return std::sqrt(sum / (2 * block * blocks));
    }
};

void adaptation() {
    Fixture f;
    for (int i = 0; i < DABandCount; i++) {
        f.listen(DABandHz(i));
        assert(f.dominant() == i);
        for (int j = 0; j < DABandCount; j++) assert(DABandGain(f.m, j) > 0.015);
    }
    f.listen(125, 4000);
    for (int i : {2, 12}) assert(DABandGain(f.m, i) > 2 * DABandGain(f.m, 7));
    // Feed actual rendered PCM to a fresh analyzer to verify synthesis as well
    // as the internal coefficients. Both spectral peaks must be present.
    Fixture receiver;
    for (int b = 0; b < 2500; b++) {
        f.render();
        DAAnalyze(receiver.m, f.left, block, 1, 48000);
        receiver.render();
    }
    for (int i : {2, 12}) assert(DABandGain(receiver.m, i) > 1.45 * DABandGain(receiver.m, 7));
    assert(DAInputFrames(receiver.m) == 2500 * block);
    assert(DAOutputFrames(receiver.m) == 2500 * block);
    f.listen(0, 0, 4000);
    Fixture quiet;
    for (int i = 0; i < DABandCount; i++) {
        assert(std::abs(DABandGain(f.m, i) - DABandGain(quiet.m, i)) < 0.01);
    }
    DAConfigure(f.m, 0.5, 0, -18);
    f.listen(8000);
    assert(f.dominant() == quiet.dominant());
}

void smoothing() {
    Fixture f;
    const int band = 12;
    const auto before = DABandGain(f.m, band);
    f.listen(4000, 0, 5); // 50 ms
    f.listen(0, 0, 200);
    assert(std::abs(DABandGain(f.m, band) - before) < 0.001);
    f.listen(4000, 0, 100);
    assert(DABandGain(f.m, band) < before * 1.08);
    double previous[DABandCount];
    for (int i = 0; i < DABandCount; ++i) previous[i] = DABandGain(f.m, i);
    for (int second = 0; second < 60; second++) {
        f.listen(second < 30 ? 4000 : 125, 0, 100);
        double power = 0;
        for (int i = 0; i < DABandCount; ++i) {
            const double gain = DABandGain(f.m, i);
            assert(std::abs(20 * std::log10(gain / previous[i])) < 1.35);
            power += gain * gain;
            previous[i] = gain;
        }
        assert(std::abs(power - 1) < 1e-5);
        if (second == 29) assert(f.dominant() == 12);
    }
    assert(f.dominant() == 2);
}

void levels() {
    Fixture f;
    DAConfigure(f.m, 1, 1, 0);
    const auto unlimited = f.measure(0);
    assert(unlimited > 0.14 && unlimited < 0.18);
    for (float db : {-42, -30, -18, -12, -6, -3}) {
        DAConfigure(f.m, 1, 1, db);
        f.measure(db, 25); // A lower limit must hold from the first sample.
        const double rms = f.measure(db);
        const double target = std::min(0.16, 0.27 * std::pow(10., db / 20));
        assert(std::abs(rms / target - 1) < 0.08);
        DAConfigure(f.m, DAUncappedLevel(1, db), 1, 0);
        const double uncapped = f.measure(0);
        assert(std::abs(uncapped / rms - 1) < 0.08);
        DAConfigure(f.m, 1, 1, db);
        f.listen(1000);
        const double shaped = f.measure(db);
        assert(std::abs(shaped / target - 1) < 0.1);
    }
    DAConfigure(f.m, 0, 1, -18);
    f.measure(-18);
    assert(f.measure(-18) < 1e-8);
}

void resilience() {
    assert(!DACreate(0, 1) && !DACreate(NAN, 1));
    for (double rate : {8000, 16000, 44100, 48000, 96000, 192000, 384000}) {
        Fixture f(rate);
        float bad[block] = {INFINITY, NAN, -INFINITY, 400};
        for (double inputRate : {0, 8000, 44100, 192000}) {
            DAAnalyze(f.m, bad, block, 1, inputRate);
            f.measure(-18, 10);
        }
        DAConfigure(f.m, NAN, INFINITY, NAN);
        f.measure(-18, 20);
    }
    Fixture f;
    std::thread input([&] {
        float samples[block] = {0.5};
        for (int i = 0; i < 1000; i++) DAAnalyze(f.m, samples, block, 1, 44100);
    });
    std::thread control([&] {
        for (int i = 0; i < 10000; i++) {
            DAConfigure(f.m, float(i % 100) / 100, 0.8f, -18 - i % 12);
            assert(std::isfinite(DABandGain(f.m, i % DABandCount)));
        }
    });
    f.measure(-18, 1000);
    input.join();
    control.join();
}
} // namespace

int main() {
    adaptation();
    smoothing();
    levels();
    resilience();
    std::cout << "PASS: frequency tracking, smooth transitions, transient rejection, mixed PCM, quiet fallback, peak limits, "
                 "RMS, rate changes and concurrent access\n";
}
