#include "OutputMix.h"
#include <Accelerate/Accelerate.h>
#include <algorithm>
#include <cassert>
#include <cmath>
#include <cstdio>
#include <random>

namespace {
constexpr double tau = 6.283185307179586;

// Measure the final device buffer independently of the masker's filters,
// telemetry, stereo-to-mono conversion and the loudness detector.
struct Reading {
    double energy = 0, total = 0, target = 0;
    unsigned samples = 0;

    double fraction() const { return target / total; }
    double rms() const { return std::sqrt(energy / samples); }
};

struct Spectrum {
    static constexpr int size = 1024;
    FFTSetupD fft = vDSP_create_fftsetupD(10, kFFTRadix2);
    double window[size], real[size], imag[size];
    int position = 0;

    Spectrum() {
        assert(fft);
        vDSP_hann_windowD(window, size, vDSP_HANN_DENORM);
    }
    ~Spectrum() { vDSP_destroy_fftsetupD(fft); }

    void measure(Reading& result, float value, int rate, int low, int high) {
        assert(std::isfinite(value));
        result.energy += value * value;
        ++result.samples;
        real[position] = value * window[position];
        if (++position != size) return;
        position = 0;
        std::fill_n(imag, size, 0);
        DSPDoubleSplitComplex signal{real, imag};
        vDSP_fft_zipD(fft, &signal, 1, 10, kFFTDirection_Forward);
        for (int i = 1; i < size / 2; ++i) {
            const double hz = double(rate * i) / size;
            const double power = real[i] * real[i] + imag[i] * imag[i];
            result.total += power;
            if (hz >= low && hz < high) result.target += power;
        }
    }
};

enum class Source { taps, clanks, syllables };

struct Room {
    std::mt19937 random{921};
    std::uniform_real_distribution<double> noise{-1, 1};
    int hit = 0;
    double next = 0.013;

    double foreground(Source source, double t) {
        if (t < 0 || t >= 24) return 0;
        if (source == Source::syllables) {
            // Voiced peaks move independently. A noisy consonant joins
            // them briefly. No two syllables have to match exactly.
            const int n = int(t / 0.227);
            const double phase = (t - n * 0.227) / 0.227;
            const double envelope = std::pow(std::sin(phase * tau / 2), 2);
            const double pitch = tau * t * (1 + 0.08 * std::sin(2.71 * n));
            return 0.023 * envelope * (std::sin(172 * pitch)
                + 0.62 * std::sin((n % 2 ? 425 : 645) * pitch)
                + 0.38 * std::cos((n % 3 ? 1150 : 1690) * pitch)
                + 0.23 * std::sin(2440 * pitch)
                + (phase > 0.73 ? 0.6 * noise(random) : 0));
        }
        const bool tap = source == Source::taps;
        if (t > next + (tap ? 0.018 : 0.48)) {
            ++hit;
            if (tap) next += hit % 6 ? 0.077 + 0.021 * std::sin(hit * 1.7) : 3.6;
            else next += 1.7 + 0.64 * std::cos(2.93 * hit) + 0.34 * std::sin(4.77 * hit);
        }
        if (t < next) return 0;
        const double age = t - next;
        const double phase = tau * age * (1 + 0.13 * std::cos(hit * 1.68));
        const double level = 0.026 + 0.011 * std::sin(0.81 * hit);
        if (tap) {
            return level * std::exp(-age / 0.0015) * (std::cos(1970 * phase)
                + std::sin(3690 * phase) + 0.8 * std::cos(5350 * phase) + noise(random));
        }
        const double decay = 0.12 * (1 + 0.37 * std::sin(3.7 * hit));
        return level * std::exp(-age / decay) * (0.6 * std::sin(910 * phase)
            + std::sin(2170 * phase) + 0.8 * std::cos(3190 * phase)
            + 0.4 * std::sin(4840 * phase) + 0.3 * noise(random));
    }
};

void check(const char* name, Source source, int rate, bool motor, int low, int high,
           double minimum, double amplitude = 1) {
    auto* masker = DACreate(rate, 1289);
    auto* mix = DAOutputCreate(rate, 1, 0, DAOutputReducing);
    assert(masker && mix);
    DAOutputSetLevel(mix, 75, 116);
    DAOutputSetMasker(mix, masker);
    DAOutputSetPlaying(mix, true);
    // A mono headset with no other app audio. Never register an IOProc.
    constexpr int capacity = 240;
    const int frames = rate / 100;
    assert(frames <= capacity);
    float input[capacity], silent[capacity]{}, output[capacity];
    const auto bytes = UInt32(frames * sizeof(float));
    AudioBufferList in{1, {{1, bytes, silent}}}, out{1, {{1, bytes, output}}};
    Spectrum fft;
    Room room;
    Reading before, early, active, gap;
    for (int b = -2400; b < 2800; ++b) {
        for (int i = 0; i < frames; ++i) {
            const double t = double(b * frames + i) / rate;
            const double hum = 0.04 * std::sin(tau * 125 * t) + 0.01 * std::sin(tau * 250 * t);
            const double background = (motor ? hum : 0) + 0.00032 * room.noise(room.random);
            input[i] = background + amplitude * room.foreground(source, t);
        }
        DAAnalyze(masker, input, frames, 1, rate);
        assert(DAOutputRender(0, nullptr, &in, nullptr, &out, nullptr, mix) == noErr);
        assert(!DAOutputInvalid(mix));
        Reading* read = nullptr;
        if (b >= -400 && b < 0) read = &before;
        if (b >= 0 && b < 600) read = &early;
        if (b >= 1600 && b < 2400) read = &active;
        if (b >= 2600) read = &gap;
        if (!read) {
            fft.position = 0;
            continue;
        }
        if (b == 0) fft.position = 0;
        for (int i = 0; i < frames; ++i) fft.measure(*read, output[i], rate, low, high);
    }
    DAOutputSetMasker(mix, nullptr);
    DAOutputDestroy(mix);
    DADestroy(masker);
    std::printf("%s at %d Hz, %d–%d Hz power share before %.3f, first 6 s %.3f, active %.3f, gap %.3f\n",
                name, rate, low, high, before.fraction(), early.fraction(), active.fraction(), gap.fraction());
    for (auto reading : {before, early, active, gap}) {
        // Stereo RMS × output gain × mid coefficient after folding to mono.
        constexpr double monoRMS = 0.04 * 0.2 * 0.916515;
        assert(std::abs(reading.rms() / monoRMS - 1) < 0.06);
    }
    // Prevent both a permanently brighter background and a learned target
    // that disappears before it can reach the speakers.
    assert(early.fraction() > before.fraction() + 0.01);
    assert(active.fraction() > 1.8 * before.fraction());
    assert(active.fraction() > minimum);
    assert(gap.fraction() > 0.8 * active.fraction());
}
} // namespace

int main() {
    check("Rapid clicks over motor", Source::taps, 24000, true, 1200, 9000, 0.30);
    check("Clicks 20 dB softer", Source::taps, 24000, true, 1200, 9000, 0.20, 0.1);
    check("Rapid clicks in quiet", Source::taps, 16000, false, 1200, 7400, 0.55);
    check("Ringing clanks", Source::clanks, 24000, true, 840, 6700, 0.30);
    check("Changing syllables", Source::syllables, 24000, true, 400, 3500, 0.55);
    std::puts("PASS: final mono masking coverage, early response, gap retention and unchanged RMS");
}
