#include "Loudness.hpp"

#include <algorithm>
#include <cassert>
#include <cmath>
#include <cstdio>
#include <limits>

namespace {
constexpr double tau = 6.283185307179586;

double tone(double f, double rate, int i, double rms) {
    return rms * std::sqrt(2.0) * std::sin(tau * f * i / rate);
}

double decibels(double rms) { return 20 * std::log10(rms); }

void checkWeighting(int rate) {
    audio::AWeighting filter(rate);
    constexpr std::pair<double, double> reference[] = {
        {31.5, -39.4}, {63, -26.2}, {125, -16.1}, {250, -8.6}, {500, -3.2},
        {1000, 0}, {2000, 1.2}, {3150, 1.2}, {4000, 1}, {8000, -1.1}, {12500, -4.3}
    };
    for (auto [frequency, db] : reference) {
        if (frequency >= rate * 0.4) continue;
        audio::AWeighting::State state;
        double sum = 0;
        for (int i = -rate/4; i < rate; ++i) {
            double x = filter.measure(tone(frequency, rate, i, 1), state);
            if (i >= 0) sum += x*x;
        }
        const double measured = decibels(std::sqrt(sum / rate));
        assert(std::abs(measured - db) < 0.55);
    }
}

void checkReduction(int rate) {
    audio::Loudness gain(rate, 2);
    const int delay = static_cast<int>(gain.latency());
    assert(std::abs(double(delay)/rate - 0.013) < 0.00015);
    gain.setLevel(80, 100); // Unity RMS at this volume corresponds to 100 dBA.
    double sum = 0;
    for (int i = 0; i < rate; ++i) {
        const float x = tone(1000, rate, i, 0.5);
        float frame[2] = { x * -0.25f, x };
        gain.process(frame);
        assert(frame[0] == -0.25f * frame[1]);
        assert(gain.gain() <= 1 && gain.gain() >= 0);
        if (i < delay) assert(frame[1] == 0);
        if (i >= rate/2) sum += frame[1] * frame[1];
    }
    const double level = 100 + decibels(std::sqrt(sum / (rate / 2)));
    assert(level <= 80.01 && level > 79.85);

    // Tightening the setting and raising hardware volume both cut queued audio.
    gain.setLevel(75, 100);
    assert(gain.gain() < 0.114);
    gain.setLevel(75, 110);
    assert(gain.gain() < 0.036);
    const double prior = gain.gain();
    gain.setLevel(80, 90);
    assert(gain.gain() == prior);
    for (int i = 0; i < rate*3; ++i) {
        float frame[2] = {};
        gain.process(frame);
        if (i < rate / 100) assert(gain.gain() < 0.08);
    }
    assert(gain.gain() > 0.9999 && gain.gain() <= 1);
}

// Measure the *rendered samples* with a second filter and independent
// rolling window. Turning down a loud passage over sustained sub-bass
// used to generate a brief, more audible modulation of the underlying bass.
void checkPostGainPower(int rate) {
    const unsigned window = std::lround(rate * 0.01);
    for (double hz : {20.0, 50.0, 125.0}) {
        for (double target : {55.0, 75.0}) {
            audio::Loudness gain(rate, 1);
            gain.setLevel(target, 116);
            audio::AWeighting meter(rate);
            audio::AWeighting::State state;
            std::vector<double> energy(window);
            double sum = 0, peak = 0;
            for (int i = 0; i < rate; ++i) {
                const double t = tau * i / rate;
                float sample = 0.5 * std::cos(hz * t);
                if (i >= rate/2 && i < rate*3/4) sample += 0.5 * std::cos(1000 * t);
                gain.process(&sample);
                const double weighted = meter.measure(sample, state);
                auto& old = energy[i % window];
                sum += weighted * weighted - old;
                old = weighted * weighted;
                const double power = std::max(0.0, sum) / window;
                assert(std::abs(power - gain.power()) < 1e-12);
                peak = std::max(peak, power);
            }
            const double level = 116 + 10 * std::log10(peak);
            assert(level <= target && level > target - 0.5);
        }
    }
}

void checkQuietAndBursts() {
    constexpr int rate = 48000;
    for (double hz : {63.0, 1000.0}) {
        audio::Loudness gain(rate, 1);
        gain.setLevel(80, 100);
        const int delay = static_cast<int>(gain.latency());
        const double rms = hz == 63 ? 0.45 : 0.045;
        for (int i = 0; i < rate; ++i) {
            float x = tone(hz, rate, i, rms);
            gain.process(&x);
            assert(x == (i < delay ? 0 : float(tone(hz, rate, i - delay, rms))));
        }
    }

    // The same digital peak can represent a click or sustained energy.
    // A short, isolated sample below the energy budget passes untouched.
    audio::Loudness gain(rate, 2);
    gain.setLevel(80, 100);
    double energy = 0;
    for (unsigned i = 0; i < rate; ++i) {
        float x[2] = {i == 0 ? 0.7f : 0.f, 0};
        if (i >= 5000 && i < 5480) x[0] = tone(1000, rate, i - 5000, 0.495);
        gain.process(x);
        if (i == gain.latency()) assert(x[0] == 0.7f);
        if (i >= 5000 + gain.latency() && i < 5480 + gain.latency()) energy += x[0] * x[0];
        assert(x[1] == 0);
    }
    assert(std::sqrt(energy / 480) < 0.103);
    float invalid[] = {NAN, std::numeric_limits<float>::infinity()};
    gain.process(invalid);
    assert(std::isfinite(gain.power()));
}
}

int main() {
    for (int rate : {8000, 16000, 24000, 44100, 48000, 96000, 192000}) {
        checkWeighting(rate);
        checkReduction(rate);
        checkPostGainPower(rate);
    }
    checkQuietAndBursts();
    std::puts("PASS: A-weighting, linked loudness reduction, 13 ms lookahead, quiet audio, bursts over bass, measured output, device gain and release");
}
