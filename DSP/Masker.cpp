#include "Masker.h"
#include "RecurringSounds.hpp"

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
// Relative power per half octave. Keep the middle of the spectrum covered
// before an unpredictable first tap or syllable. Roll off both extremes.
constexpr float coverage[count] = {
    0.10f, 0.15f, 0.70f, 1.20f, 1.40f, 1.25f, 1.25f, 1.10f,
    0.95f, 0.80f, 0.65f, 0.55f, 0.40f, 0.25f, 0.10f, 0.05f
};
static_assert(std::atomic<bool>::is_always_lock_free);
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

// Use identical cascaded filters for both traces so their centers and
// bandwidths agree. The display follows the signal before adaptive smoothing.
struct BandMeter {
    Bandpass first, second;

    void tune(double hz, double rate) {
        first.tune(hz, rate);
        second = first;
    }

    double power(double x) {
        const double y = second.process(first.process(x));
        return y * y;
    }
};

struct AnalysisBand {
    BandMeter meter;
    double displayed = 0;
    double sum = 0, slice = 0;
    // Five 50 ms measurements. A sudden isolated tap or keyboard click
    // shouldn't cause the masker to follow it for the next several seconds.
    double history[5]{};
    double share = 0;

    struct Estimate {
        double steady;
        double changing;
    };

    Estimate measure(int slot, int frames) {
        history[slot] = sum / frames;
        sum = 0;
        double sorted[5];
        std::copy_n(history, 5, sorted);
        std::sort(sorted, sorted + 5);
        // A syllable can span several measurements and flow straight into
        // the next one. Measure how far the median rose above a local lull.
        // A single short impulse cannot raise the median by itself.
        // The multi-band agreement check allows a lower local floor for
        // soft changing sounds without changing the steady noise estimate.
        const double valley = std::max(audio::powerFloor / 8, sorted[0]);
        return {sorted[2], std::max(0.0, sorted[2] - 5 * valley)};
    }
};

// Concentrate on moving groups of bands without following individual
// syllables. A fourth root keeps weaker components represented alongside
// strong vowels. The same coverage curve shapes the broadband reserve.
void blendChanges(const audio::RecurringSounds::Bands& changes,
                  audio::RecurringSounds::Bands& weights) {
    double total = 0, squared = 0;
    for (double change : changes) {
        total += change;
        squared += change * change;
    }
    if (squared == 0) return;
    // Effective number of equally strong bands. A tone and its nearest
    // neighbor alone get no extra share. Four or more get full weight.
    const double breadth = total * total / squared;
    const double confidence = std::clamp((breadth - 2) / 2, 0.0, 1.0);
    const double fraction = 0.9 * confidence * total / (total + 0.08);
    for (int i = 0; i < count; ++i) {
        weights[i] += fraction * (changes[i] / total - weights[i]);
    }
}

struct PlaybackBand {
    BandMeter left, right;
    double sum = 0, displayed = 0;
};

struct Voice {
    Bandpass mid, side;
    float normalization = 0;
    float bed = 0;
    double gain = 0;
    float target = 0;
};

} // namespace

struct DAMasker {
    // Capture queue only
    AnalysisBand input[count];
    audio::RecurringSounds recurring;
    double inputRate = 0;
    int windowFrames = 0, collected = 0, historySlot = 0;
    int sliceStart = 0, slices = 0;

    // Shared scalars. A partially updated spectrum is harmless: the renderer
    // normalizes each snapshot and slews toward it sample by sample.
    std::atomic<float> spectrum[count]{};
    std::atomic<float> gains[count]{};
    std::atomic<float> ambientPower[count]{}, playbackPower[count]{};
    std::atomic<bool> metering{false};
    std::atomic<uint64_t> inputFrames{0}, outputFrames{0};

    // Render thread only
    Voice voices[count];
    PlaybackBand meter[count];
    int meterFrames = 0;
    int meterWindow;
    bool measuring = false;
    uint32_t random;
    double gainStep, slew;
    uint64_t lastInput = 0, stale = 0;
    uint64_t staleLimit;
    double outputRate = 0;

    DAMasker(double rate, uint32_t seed) : random(seed ? seed : 1) { configure(rate); }

    void configure(double rate) {
        if (outputRate == rate) return;
        outputRate = rate;
        meterWindow = int(rate * 0.05);
        staleLimit = uint64_t(rate);
        stale = 0;
        resetMeter();
        // A slow second stage runs at the output sample rate, with each voice
        // limited to 1 dB per second before common power normalization.
        gainStep = -std::expm1(-1 / (rate * audio::voiceSeconds));
        slew = std::expm1(std::log(10.0) / (20 * rate));
        float total = 0;
        for (int i = 0; i < count; i++) {
            auto &v = voices[i];
            v = {};
            v.mid.tune(frequencies[i], rate);
            v.side = v.mid;
            meter[i].left.tune(frequencies[i], rate);
            meter[i].right.tune(frequencies[i], rate);
            if (v.mid.b == 0) continue;
            // A unit-variance white input has output variance b. The uniform
            // generator has variance 1/3. Compensate before applying mix weights.
            v.normalization = std::sqrt(3 / v.mid.b);
            v.bed = coverage[i];
            total += v.bed;
        }
        for (int i = 0; i < count; i++) {
            auto &v = voices[i];
            v.bed /= total;
            v.gain = std::sqrt(v.bed);
            gains[i].store(v.gain, relaxed);
        }
    }

    void analyzeSlice() {
        audio::RecurringSounds::Bands power;
        for (int i = 0; i < count; ++i) {
            auto& band = input[i];
            power[i] = band.slice / (collected - sliceStart);
            band.sum += band.slice;
            band.slice = 0;
        }
        recurring.observe(power);
        sliceStart = collected;
        if (++slices == audio::RecurringSounds::slicesPerWindow) {
            slices = sliceStart = 0;
            analyzeWindow();
        }
    }

    void analyzeWindow() {
        audio::RecurringSounds::Bands weights, changes;
        double total = 0;
        for (int i = 0; i < count; i++) {
            auto &band = input[i];
            band.displayed += (band.sum / collected - band.displayed) * 0.22;
            ambientPower[i].store(float(band.displayed), relaxed);
            const auto estimate = band.measure(historySlot, collected);
            weights[i] = std::pow(std::max(0.0, estimate.steady - audio::powerFloor), 0.64);
            changes[i] = coverage[i] * std::sqrt(std::sqrt(estimate.changing));
            total += weights[i];
        }
        collected = 0;
        historySlot = (historySlot + 1) % 5;
        // The extra denominator gradually returns to the bed in quiet.
        for (double& weight : weights) weight /= total + 0.0004;
        recurring.blend(weights);
        blendChanges(changes, weights);
        // Smooth normalized shares, not raw power. A loud sound has bounded
        // influence and can't drown out the next several seconds of input.
        const double step = -std::expm1(-windowFrames / (audio::spectrumSeconds * inputRate));
        for (int i = 0; i < count; i++) {
            double weight = 0.72 * weights[i];
            if (i > 0) weight += 0.14 * weights[i - 1];
            if (i + 1 < count) weight += 0.14 * weights[i + 1];
            auto &share = input[i].share;
            share += (weight - share) * step;
            spectrum[i].store(float(share), relaxed);
        }
    }

    void meterSample(float left, float right) {
        for (auto &band : meter) {
            band.sum += band.left.power(left) + band.right.power(right);
        }
        if (++meterFrames < meterWindow) return;
        for (int i = 0; i < count; ++i) {
            auto &band = meter[i];
            // Longer averaging on the noise trace reduces statistical flutter.
            band.displayed += (band.sum / (2 * meterFrames) - band.displayed) * 0.08;
            playbackPower[i].store(float(band.displayed), relaxed);
            band.sum = 0;
        }
        meterFrames = 0;
    }

    void resetMeter() {
        if (!measuring) return;
        measuring = false;
        meterFrames = 0;
        for (int i = 0; i < count; ++i) {
            auto &band = meter[i];
            band.sum = band.displayed = 0;
            for (auto filter : {&band.left.first, &band.left.second, &band.right.first, &band.right.second}) {
                filter->z1 = filter->z2 = 0;
            }
            playbackPower[i].store(0, relaxed);
        }
    }

    float noise() {
        random ^= random << 13;
        random ^= random >> 17;
        random ^= random << 5;
        return float(random >> 8) * (1.0f / 8388608.0f) - 1;
    }

    void setTargets() {
        float sum = 0, peak = 0;
        for (int i = 0; i < count; i++) {
            auto &v = voices[i];
            v.target = v.bed > 0 ? spectrum[i].load(relaxed) : 0;
            sum += v.target;
            peak = std::max(peak, v.target);
        }
        // If one band takes more than a third of the spectrum, keep a
        // larger broadband reserve for the first impact over a motor.
        // Only redistribute power. The overall RMS target stays fixed.
        const float reserve = 0.16f * std::max(0.0f, 3 * peak - sum);
        const float depth = 0.90f * std::min(1.0f, sum) - reserve;
        const float scale = sum > 0 ? depth / sum : 0;
        for (auto &v : voices) {
            v.target = std::sqrt((1 - depth) * v.bed + scale * v.target);
        }
    }
};

DAMasker *DACreate(double rate, uint32_t seed) {
    return validRate(rate) ? new (std::nothrow) DAMasker(rate, seed) : nullptr;
}

void DASetOutputRate(DAMasker *m, double rate) {
    if (validRate(rate)) m->configure(rate);
}

void DADestroy(DAMasker *m) {
    delete m;
}

void DAAnalyze(DAMasker *m, const float *samples, uint32_t frames, uint32_t stride, double rate) {
    if (!samples || !stride || !validRate(rate)) return;
    if (rate != m->inputRate) {
        m->inputRate = rate;
        m->collected = 0;
        m->slices = m->sliceStart = 0;
        m->historySlot = 0;
        m->recurring = {};
        m->windowFrames = int(rate * 0.05);
        for (int i = 0; i < count; i++) {
            m->input[i] = {};
            m->input[i].meter.tune(frequencies[i], rate);
            m->ambientPower[i].store(0, relaxed);
        }
    }
    for (uint32_t n = 0; n < frames; n++) {
        const double x = bounded(samples[size_t(n) * stride], -1, 1, 0);
        for (auto &band : m->input) band.slice += band.meter.power(x);
        // Divide the original 50 ms window exactly even at fractional rates.
        if (++m->collected * audio::RecurringSounds::slicesPerWindow >=
            (m->slices + 1) * m->windowFrames) m->analyzeSlice();
    }
    m->inputFrames.fetch_add(frames, relaxed);
}

bool DARender(DAMasker *m, float *left, float *right, uint32_t frames) {
    if (!frames) return false;
    const uint64_t input = m->inputFrames.load(relaxed);
    m->stale = input == m->lastInput ? m->stale + frames : 0;
    m->lastInput = input;
    if (!input || m->stale >= m->staleLimit) {
        m->resetMeter();
        std::fill_n(left, frames, 0);
        std::fill_n(right, frames, 0);
        m->outputFrames.fetch_add(frames, relaxed);
        return false;
    }

    m->setTargets();
    if (m->metering.load(relaxed)) m->measuring = true;
    else m->resetMeter();
    float normalization = 1;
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
        // Keep the sound centered, with a little stereo width. Coefficients
        // have unit squared norm so either channel has the requested RMS.
        // Keep total power constant through a long change in timbre.
        normalization = 1 / std::sqrt(power);
        mid *= 0.916515f * normalization;
        side *= 0.4f * normalization;
        // Leave headroom for summing with other applications downstream.
        constexpr float rms = 0.04f;
        left[n] = (mid + side) * rms;
        right[n] = (mid - side) * rms;
        if (m->measuring) m->meterSample(left[n], right[n]);
    }
    for (int i = 0; i < count; i++) m->gains[i].store(float(m->voices[i].gain) * normalization, relaxed);
    m->outputFrames.fetch_add(frames, relaxed);
    return true;
}

void DASetMetering(DAMasker *m, bool enabled) { m->metering.store(enabled, relaxed); }

float DAInputPower(const DAMasker *m, int i) {
    return i >= 0 && i < count ? m->ambientPower[i].load(relaxed) : 0;
}

float DAOutputPower(const DAMasker *m, int i) {
    return i >= 0 && i < count ? m->playbackPower[i].load(relaxed) : 0;
}

float DABandHz(int i) {
    return i >= 0 && i < count ? frequencies[i] : 0;
}

float DABandGain(const DAMasker *m, int i) {
    return i >= 0 && i < count ? m->gains[i].load(relaxed) : 0;
}

uint64_t DAInputFrames(const DAMasker *m) { return m->inputFrames.load(relaxed); }
uint64_t DAOutputFrames(const DAMasker *m) { return m->outputFrames.load(relaxed); }
