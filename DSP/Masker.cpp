#include "Masker.h"

#include <algorithm>
#include <atomic>
#include <cmath>
#include <new>

namespace {
constexpr int count = DABandCount;
constexpr double pi = 3.141592653589793;
constexpr float frequencies[count] = {
    62.5f, 88.4f, 125, 176.8f, 250, 353.6f, 500, 707.1f,
    1000, 1414, 2000, 2828, 4000, 5657, 8000, 11314
};
static_assert(std::atomic<float>::is_always_lock_free);
static_assert(std::atomic<uint64_t>::is_always_lock_free);
constexpr auto relaxed = std::memory_order_relaxed;

bool validRate(double rate) {
    return rate >= 8000 && rate <= 384000;
}

float bounded(float value, float low, float high, float fallback) {
    return std::isfinite(value) ? std::clamp(value, low, high) : fallback;
}

// Constant-peak bandpass, Q chosen for roughly half-octave spacing. Double
// precision keeps the low bands stable even with 192 kHz interfaces.
struct Bandpass {
    double b = 0, a1 = 0, a2 = 0;
    double z1 = 0, z2 = 0;

    void tune(double center, double rate) {
        *this = {};
        if (center >= rate * 0.46) return;
        const double w = 2 * pi * center / rate;
        const double alpha = std::sin(w) / (2 * 2.8);
        b = alpha / (1 + alpha);
        a1 = -2 * std::cos(w) / (1 + alpha);
        a2 = (1 - alpha) / (1 + alpha);
    }

    double process(double x) {
        const double y = b * x + z1;
        z1 = z2 - a1 * y;
        z2 = -b * x - a2 * y;
        return y;
    }
};

struct AnalysisBand {
    // A second stage reduces leakage from distant, louder neighbors.
    Bandpass first, second;
    double sum = 0;
    // Five 50 ms measurements. A sudden isolated tap or keyboard click
    // shouldn't cause the masker to follow it for the next several seconds.
    double history[5]{};
    double share = 0;

    double medianPower(int slot, int frames) {
        history[slot] = sum / frames;
        sum = 0;
        double sorted[5];
        std::copy_n(history, 5, sorted);
        std::sort(sorted, sorted + 5);
        return sorted[2];
    }
};

struct Output {
    float amplitude;
    float ceiling;
};
static_assert(std::atomic<Output>::is_always_lock_free);

float fullLevel(float ceiling) {
    return std::min(0.16f, ceiling * 0.27f);
}

float peakFromDB(float db) {
    return std::pow(10.0f, bounded(db, -60, 0, -18) / 20);
}

struct Voice {
    Bandpass mid, side;
    float normalization = 0;
    float bed = 0;
    double gain = 0;
    float target = 0;
};

// Keep the transfer linear through the first 80% of the range. The rational
// knee approaches the ceiling asymptotically and has a continuous first derivative.
float limit(float x, float ceiling) {
    const float magnitude = std::abs(x);
    const float knee = ceiling * 0.8f;
    if (magnitude <= knee) return x;
    const float tail = ceiling - knee;
    return std::copysign(ceiling - tail * tail / (tail + magnitude - knee), x);
}
} // namespace

struct DAMasker {
    // Capture queue only
    AnalysisBand input[count];
    double inputRate = 0;
    int windowFrames = 0, collected = 0, historySlot = 0;

    // Shared scalars. A partially updated spectrum is harmless: the renderer
    // normalizes each snapshot and slews toward it sample by sample.
    std::atomic<float> spectrum[count]{};
    std::atomic<float> gains[count]{};
    std::atomic<Output> output{Output{0, 0.125f}};
    std::atomic<float> match{0};
    std::atomic<uint64_t> inputFrames{0}, outputFrames{0};

    // Render thread only
    Voice voices[count];
    uint32_t random;
    float amplitude = 0;
    double gainStep, slew;
    float volumeStep;

    DAMasker(double rate, uint32_t seed) : random(seed ? seed : 1) {
        // A slow second stage runs at the output sample rate, with each voice
        // limited to 1 dB per second before common power normalization.
        gainStep = -std::expm1(-1 / (rate * 5));
        slew = std::expm1(std::log(10.0) / (20 * rate));
        volumeStep = 1 - std::exp(-1 / (rate * 0.018));
        float total = 0;
        for (int i = 0; i < count; i++) {
            auto &v = voices[i];
            v.mid.tune(frequencies[i], rate);
            v.side = v.mid;
            if (v.mid.b == 0) continue;
            // A unit-variance white input has output variance b. The uniform
            // generator has variance 1/3. Compensate before applying mix weights.
            v.normalization = std::sqrt(3 / v.mid.b);
            // A gentle downward tilt and rolled-off extremes in a quiet room.
            v.bed = std::pow(0.92f, float(i)) * (i == 0 ? 0.55f : 1)
                * (i >= 13 ? 0.45f : 1);
            total += v.bed;
        }
        for (int i = 0; i < count; i++) {
            auto &v = voices[i];
            v.bed /= total;
            v.gain = std::sqrt(v.bed);
            gains[i].store(v.gain, relaxed);
        }
    }

    void analyzeWindow() {
        double weights[count];
        double total = 0;
        for (int i = 0; i < count; i++) {
            auto &band = input[i];
            const double power = band.medianPower(historySlot, collected);
            weights[i] = std::pow(std::max(0.0, power - 6.3e-8), 0.64);
            total += weights[i];
        }
        collected = 0;
        historySlot = (historySlot + 1) % 5;
        // Smooth normalized shares, not raw power. A loud sound has bounded
        // influence and can't drown out the next several seconds of input.
        const double step = -std::expm1(-windowFrames / (4 * inputRate));
        for (int i = 0; i < count; i++) {
            double weight = 0.72 * weights[i];
            if (i > 0) weight += 0.14 * weights[i - 1];
            if (i + 1 < count) weight += 0.14 * weights[i + 1];
            // The extra denominator gradually returns to the bed in quiet.
            auto &share = input[i].share;
            share += (weight / (total + 0.0004) - share) * step;
            spectrum[i].store(float(share), relaxed);
        }
    }

    float noise() {
        random ^= random << 13;
        random ^= random >> 17;
        random ^= random << 5;
        return float(random >> 8) * (1.0f / 8388608.0f) - 1;
    }

    void setTargets() {
        float sum = 0;
        for (int i = 0; i < count; i++) {
            auto &v = voices[i];
            v.target = v.bed > 0 ? spectrum[i].load(relaxed) : 0;
            sum += v.target;
        }
        // Always leave some broadband noise. A loud environment (including
        // playback picked up by the mic) cannot raise the target RMS.
        const float depth = 0.90f * match.load(relaxed) * std::min(1.0f, sum);
        const float scale = sum > 0 ? depth / sum : 0;
        for (auto &v : voices) {
            v.target = std::sqrt((1 - depth) * v.bed + scale * v.target);
        }
    }
};

DAMasker *DACreate(double rate, uint32_t seed) {
    return validRate(rate) ? new (std::nothrow) DAMasker(rate, seed) : nullptr;
}

void DADestroy(DAMasker *m) {
    delete m;
}

void DAConfigure(DAMasker *m, float level, float match, float peakDBFS) {
    const float ceiling = peakFromDB(peakDBFS);
    const float gain = std::pow(bounded(level, 0, 1, 0), 1.35f);
    m->output.store({gain * fullLevel(ceiling), ceiling}, relaxed);
    m->match.store(bounded(match, 0, 1, 0), relaxed);
}

float DAUncappedLevel(float level, float peakDBFS) {
    const float headroom = fullLevel(peakFromDB(peakDBFS)) / fullLevel(1);
    return bounded(level, 0, 1, 0) * std::pow(headroom, 1 / 1.35f);
}

void DAAnalyze(DAMasker *m, const float *samples, uint32_t frames, uint32_t stride, double rate) {
    if (!samples || !stride || !validRate(rate)) return;
    if (rate != m->inputRate) {
        m->inputRate = rate;
        m->collected = 0;
        m->historySlot = 0;
        m->windowFrames = int(rate * 0.05);
        for (int i = 0; i < count; i++) {
            m->input[i] = {};
            m->input[i].first.tune(frequencies[i], rate);
            m->input[i].second = m->input[i].first;
        }
    }
    for (uint32_t n = 0; n < frames; n++) {
        const double x = bounded(samples[size_t(n) * stride], -1, 1, 0);
        for (auto &band : m->input) {
            const double y = band.second.process(band.first.process(x));
            band.sum += y * y;
        }
        if (++m->collected == m->windowFrames) m->analyzeWindow();
    }
    m->inputFrames.fetch_add(frames, relaxed);
}

void DARender(DAMasker *m, float *left, float *right, uint32_t frames) {
    m->setTargets();
    if (frames == 0) return;
    float normalization = 1;
    const auto [target, ceiling] = m->output.load(relaxed);
    for (uint32_t n = 0; n < frames; n++) {
        float mid = 0, side = 0, power = 0;
        for (auto &v : m->voices) {
            const double delta = (v.target - v.gain) * m->gainStep;
            const double maxStep = v.gain * m->slew;
            v.gain += std::clamp(delta, -maxStep, maxStep);
            const float gain = float(v.gain);
            power += gain * gain;
            const float weight = gain * v.normalization;
            mid += weight * float(v.mid.process(m->noise()));
            side += weight * float(v.side.process(m->noise()));
        }
        m->amplitude += (target - m->amplitude) * m->volumeStep;
        // Keep the sound centered, with a little stereo width. Coefficients
        // have unit squared norm so either channel has the requested RMS.
        // Keep total power constant through a long change in timbre.
        normalization = 1 / std::sqrt(power);
        mid *= 0.916515f * normalization;
        side *= 0.4f * normalization;
        left[n] = limit((mid + side) * m->amplitude, ceiling);
        right[n] = limit((mid - side) * m->amplitude, ceiling);
    }
    for (int i = 0; i < count; i++) m->gains[i].store(float(m->voices[i].gain) * normalization, relaxed);
    m->outputFrames.fetch_add(frames, relaxed);
}

float DABandHz(int i) {
    return i >= 0 && i < count ? frequencies[i] : 0;
}

float DABandGain(const DAMasker *m, int i) {
    return i >= 0 && i < count ? m->gains[i].load(relaxed) : 0;
}

uint64_t DAInputFrames(const DAMasker *m) { return m->inputFrames.load(relaxed); }
uint64_t DAOutputFrames(const DAMasker *m) { return m->outputFrames.load(relaxed); }
