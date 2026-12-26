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
    uint64_t clock = 0;
    float left[block], right[block];

    explicit Fixture(double rate = 48000)
        : state(DACreate(rate, 42), DADestroy), m(state.get()) {
        assert(m);
    }

    void render() { DARender(m, left, right, block); }

    void listen(double hz, double otherHz = 0, int blocks = 2800) {
        float samples[block * 2];
        for (int b = 0; b < blocks; b++) {
            for (int i = 0; i < block; i++) {
                const double t = double(clock++) / 48000;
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

    double measure(int blocks = 100) {
        double sum = 0;
        for (int b = 0; b < blocks; b++) {
            render();
            for (auto channel : {left, right}) {
                for (int i = 0; i < block; i++) {
                    assert(std::isfinite(channel[i]));
                    assert(std::abs(channel[i]) < 1);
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
        f.listen(125, 4000, 1);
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

void recurringPlayback() {
    // A steady motor with irregular, decaying metallic strikes. Measure the
    // actual stereo output immediately BEFORE the first strike after a gap.
    Fixture f;
    DASetMetering(f.m, true);
    struct Reading {
        double first = 0, second = 0, energy = 0;
        double rms() const { return std::sqrt(energy / (2 * block * 200)); }
    };
    Reading baseline, running, gap, faded;
    int hit = 0;
    double next = 30.028;
    double previous[DABandCount];
    for (int i = 0; i < DABandCount; ++i) previous[i] = DABandGain(f.m, i);

    for (int b = 0; b < 22000; ++b) {
        float samples[block];
        for (int i = 0; i < block; ++i) {
            const double t = double(b * block + i) / 48000;
            if (t >= next + 0.05) {
                ++hit;
                next += 1.3 * (1 + 0.083 * std::sin(hit * 2.6));
                if (next >= 104 && next < 116) next = 116.017;
                else if (next > 116.017) next = 1000;
            }
            samples[i] = 0.075 * std::sin(tau * 125 * t);
            const double age = t - next;
            if (age >= 0 && age < 0.043) {
                const double phase = tau * (1 + 0.035 * std::cos(hit * 1.87)) * age;
                samples[i] += (0.16 + 0.06 * std::cos(hit)) * std::exp(-age / 0.016) *
                    (std::sin(2830 * phase) + 0.86 * std::sin(4040 * phase + 0.8));
            }
        }
        DAAnalyze(f.m, samples, block, 1, 48000);
        f.render();
        double power = 0;
        for (int i = 0; i < DABandCount; ++i) {
            const double gain = DABandGain(f.m, i);
            assert(std::abs(20 * std::log10(gain / previous[i])) < 0.014);
            previous[i] = gain;
            power += gain * gain;
        }
        assert(std::abs(power - 1) < 1e-5);
        if (b >= 2800) assert(f.dominant() == 2);

        Reading* measurement = nullptr;
        if (b >= 2800 && b < 3000) measurement = &baseline;
        if (b >= 10000 && b < 10200) measurement = &running;
        if (b >= 11400 && b < 11600) measurement = &gap;
        if (b >= 21800) measurement = &faded;
        if (!measurement) continue;
        measurement->first += DAOutputPower(f.m, 11) / 200;
        measurement->second += DAOutputPower(f.m, 12) / 200;
        for (auto channel : {f.left, f.right}) {
            for (int i = 0; i < block; ++i) measurement->energy += channel[i] * channel[i];
        }
    }
    for (auto reading : {baseline, running, gap, faded}) {
        assert(std::abs(reading.rms() / 0.04 - 1) < 0.06);
    }
    assert(running.first > baseline.first * 5 && running.second > baseline.second * 5);
    assert(gap.first > running.first * 0.65 && gap.second > running.second * 0.65);
    assert(faded.first < running.first * 0.25 && faded.second < running.second * 0.25);
    std::cout << "PASS: stereo masking power before the next clank "
              << 10 * std::log10(gap.first / baseline.first) << " and "
              << 10 * std::log10(gap.second / baseline.second)
              << " dB above motor-only mix, RMS " << gap.rms() << "\n";
}

void levels() {
    Fixture f;
    assert(f.measure() == 0);
    f.listen(0, 0, 250);
    const auto quiet = f.measure(90);
    assert(std::abs(quiet / 0.04 - 1) < 0.06);
    f.listen(1000, 0, 2200);
    const auto shaped = f.measure(90);
    assert(std::abs(shaped / 0.04 - 1) < 0.06);
    f.measure(10);
    assert(f.measure() == 0); // No static playback after a stalled capture.
    f.listen(1000, 0, 1);
    assert(f.measure(10) > 0);
}

void meters() {
    Fixture f, reference;
    auto strongest = [&](auto read) {
        int peak = 0;
        for (int i = 0; i < DABandCount; ++i) {
            assert(std::isfinite(read(f.m, i)) && read(f.m, i) >= 0);
            if (read(f.m, i) > read(f.m, peak)) peak = i;
        }
        return peak;
    };
    DASetMetering(f.m, true);
    f.listen(125, 0, 2600);
    reference.listen(125, 0, 2600);
    for (int i = 0; i < block; ++i) {
        assert(f.left[i] == reference.left[i] && f.right[i] == reference.right[i]);
    }
    assert(strongest(DAInputPower) == 2 && strongest(DAOutputPower) == 2);
    // A sudden change moves the input meter first. The output continues
    // tracking the spectrum of the generated PCM through the transition.
    f.listen(4000, 0, 100);
    assert(strongest(DAInputPower) == 12 && strongest(DAOutputPower) == 2);
    f.listen(4000, 0, 2500);
    assert(strongest(DAOutputPower) == 12);
    DASetMetering(f.m, false);
    f.render();
    for (int i = 0; i < DABandCount; ++i) assert(DAOutputPower(f.m, i) == 0);
    DASetMetering(f.m, true);
    f.listen(4000, 0, 300);
    assert(strongest(DAOutputPower) == 12);
    f.measure(110);
    for (int i = 0; i < DABandCount; ++i) assert(DAOutputPower(f.m, i) == 0);
    assert(DAInputPower(f.m, -1) == 0 && DAOutputPower(f.m, 100) == 0);
}

void resilience() {
    assert(!DACreate(0, 1) && !DACreate(NAN, 1));
    for (double rate : {8000, 16000, 44100, 48000, 96000, 192000, 384000}) {
        Fixture f(rate);
        float bad[block] = {INFINITY, NAN, -INFINITY, 400};
        for (double inputRate : {0, 8000, 44100, 192000}) {
            DAAnalyze(f.m, bad, block, 1, inputRate);
            f.measure(10);
        }
        f.measure(20);
    }
    Fixture f;
    std::thread input([&] {
        float samples[block] = {0.5};
        for (int i = 0; i < 1000; i++) DAAnalyze(f.m, samples, block, 1, 44100);
    });
    std::thread control([&] {
        for (int i = 0; i < 10000; i++) {
            DASetMetering(f.m, (i % 2) == 0);
            assert(std::isfinite(DAInputPower(f.m, i % DABandCount)));
            assert(std::isfinite(DAOutputPower(f.m, i % DABandCount)));
            assert(std::isfinite(DABandGain(f.m, i % DABandCount)));
        }
    });
    f.measure(1000);
    input.join();
    control.join();
}
} // namespace

int main() {
    adaptation();
    smoothing();
    recurringPlayback();
    levels();
    meters();
    resilience();
    std::cout << "PASS: frequency tracking, smooth transitions, transient rejection, mixed PCM, quiet fallback, capture gating, stereo metering, "
                 "RMS, rate changes and concurrent access\n";
}
