#include "RecurringSounds.hpp"

#include <algorithm>
#include <cmath>

namespace audio {
namespace {

// Require a local rise of roughly 9 dB on both flanks of a brief impact.
constexpr double contrast = 8;
constexpr double minimumOverlap = 0.55;
constexpr double maxFraction = 0.72;
constexpr double sliceSeconds = 0.01;

} // namespace

void RecurringSounds::observe(const Bands& power) {
    ++tick;
    history[tick % history.size()] = power;
    auto ago = [&](unsigned windows) -> const Bands& {
        return history[(tick + history.size() - windows) % history.size()];
    };
    const auto& center = ago(15);
    Bands excess{};
    double peak = 0;
    for (int i = 0; i < DABandCount; ++i) {
        auto mean = [&](int first, int length) {
            double sum = 0;
            for (int n = 0; n < length; ++n) sum += ago(first + n)[i];
            return sum / length;
        };
        double observed, before, after;
        if (i < 7) {
            // Up to 500 Hz, ten milliseconds contains too few cycles to
            // tell ordinary fluctuations in steady noise from a strike.
            observed = mean(13, 5);
            before = mean(21, 10);
            after = mean(0, 10);
        } else {
            observed = center[i];
            // Near flanks see the spaces between quick taps. Far flanks
            // let a resonant strike or syllable ring out.
            before = std::min(mean(17, 3), mean(28, 3));
            after = std::min(mean(11, 3), mean(0, 3));
        }
        // Require contrast on both sides to exclude sustained on/off edges.
        // A short high-frequency click can be clear above the local noise
        // even when its peak is near the floor of the sustained path.
        const double floor = i < 7 ? powerFloor : powerFloor / 16;
        const double background = std::max({before, after, floor});
        excess[i] = std::max(0.0, observed - contrast * background);
        peak += excess[i];
    }

    // Keep the strongest slice in each band. Otherwise a long decay or
    // a strike straddling two boundaries would accumulate extra evidence.
    if (peak > 0) {
        for (int i = 0; i < DABandCount; ++i) impact[i] = std::max(impact[i], excess[i]);
        quietSlices = 0;
    } else if (quietSlices >= 0 && ++quietSlices == 2) {
        remember();
        impact = {};
        quietSlices = -1;
    }
}

void RecurringSounds::remember() {
    // Compress excess power like the steady analyzer, then compare the
    // relative distribution so louder and quieter strikes can match.
    double total = 0;
    for (double& band : impact) {
        band = std::pow(band, 0.64);
        total += band;
    }
    if (total == 0) return;
    double concentration = 0;
    for (double& band : impact) {
        band /= total;
        concentration += band * band;
    }
    // Excess already excludes the local background. Do not penalize a
    // high click because a much louder motor occupies unrelated bands.
    // Matching rises across several bands support a quieter event. Keep
    // the original knee for one band and cap this credit at four equally
    // strong bands so broadband hiss cannot earn unlimited sensitivity.
    const double support = std::min(4.0, 1 / concentration);
    const double knee = 0.0011 / (support * std::sqrt(support));
    const double level = total * total / (total * total + knee * knee);

    Profile* best = nullptr;
    Profile* replace = &profiles.front();
    double match = 0, least = 2;
    for (auto& profile : profiles) {
        if (profile.last) {
            const double score = profile.similarity(impact);
            if (score > match) {
                match = score;
                best = &profile;
            }
        }
        // A first observation is silent. Competing observations evict old
        // candidates before an established sound that still needs coverage.
        const double value = profile.last ? profile.weight(tick) +
            1.0 / (1 + double(tick - profile.last) / slicesPerWindow) : 0;
        if (value < least) {
            least = value;
            replace = &profile;
        }
    }
    if (best) best->reinforce(impact, level, match, tick);
    else *replace = Profile{impact, tick, 0, 0, 0, level};
}

double RecurringSounds::Profile::similarity(const Bands& event) const {
    // Bhattacharyya coefficient. Small pitch shifts share neighboring
    // filter responses. Only the best overlapping profile earns evidence.
    double overlap = 0;
    for (int i = 0; i < DABandCount; ++i) overlap += std::sqrt(shape[i] * event[i]);
    return std::clamp((overlap - minimumOverlap) / (1 - minimumOverlap), 0.0, 1.0);
}

double RecurringSounds::Profile::retained(double age) const {
    if (interval == 0) return 0;
    // Keep the full contribution through the next expected occurrence.
    // Tolerate missed occurrences in proportion to the history supported
    // by actual repetitions. There is no fixed lifetime or silence cutoff.
    const double expected = std::max(interval, returnInterval);
    const double late = std::max(0.0, age - expected);
    // A run of clicks can finish well before the two cascaded smoothers
    // have responded. Their combined temporal spread is the root sum of
    // their variances. Scale that support by the evidence for the run.
    const double response = std::hypot(spectrumSeconds, voiceSeconds);
    const double tolerance = std::max(expected * (1 + confidence), response * confidence)
        + 0.125 * span;
    const double missed = late / tolerance;
    return 1 / (1 + missed * missed);
}

double RecurringSounds::Profile::weight(uint64_t now) const {
    if (interval == 0) return 0;
    // A long run of matching intervals gets more of a shared budget than
    // a recent pair, even after recognition confidence has saturated.
    const double repetitions = span / interval;
    const double maturity = 1 - 0.5 / std::sqrt(1 + repetitions);
    return confidence * maturity * strength * retained((now - last) * sliceSeconds);
}

void RecurringSounds::Profile::reinforce(const Bands& event, double level, double match, uint64_t now) {
    const double gap = (now - last) * sliceSeconds;
    const double keep = retained(gap);
    const double prior = confidence * keep;
    auto agreement = [gap](double period) {
        return std::min(period, gap) / std::max(period, gap);
    };
    const double timing = std::max(agreement(interval), agreement(returnInterval));

    // Two close events are informative immediately. Repeated agreement
    // with a slower cadence builds evidence too, even at very long intervals.
    const double evidence = match * (1 / std::sqrt(gap) + timing * keep);
    confidence = 1 - (1 - prior) * std::exp(-evidence);
    // A single long silence cannot be credited as time spent recurring.
    span = keep * (span + match * timing * gap);
    if (interval == 0) interval = gap;
    else {
        // Learn the gap between runs separately from the spacing of taps
        // within a run. Decay in elapsed time, not once per tap.
        if (gap > returnInterval) returnInterval += prior * match * (gap - returnInterval);
        else returnInterval = std::max(gap, returnInterval - 0.25 * gap);
        // Average ratios so an occasional missed beat does not dominate.
        interval *= std::pow(gap / interval, 1 - 0.8 * prior);
    }
    const double update = match / (2 + 3 * prior);
    for (int i = 0; i < DABandCount; ++i) shape[i] += update * (event[i] - shape[i]);
    strength += update * (level - strength);
    last = now;
}

void RecurringSounds::blend(Bands& shares) const {
    Bands recurring{};
    double total = 0;
    for (const auto& profile : profiles) {
        if (profile.confidence == 0) continue;
        const double weight = profile.weight(tick);
        total += weight;
        for (int i = 0; i < DABandCount; ++i) recurring[i] += weight * profile.shape[i];
    }
    if (total == 0) return;
    // Use the available space in a quiet or diffuse spectrum. A single
    // dominant steady source retains at least 64% of the adaptive mix.
    const double strongest = *std::max_element(shares.begin(), shares.end());
    const double fraction = maxFraction * std::min(1.0, 1.35 * total) / (1 + strongest);
    for (int i = 0; i < DABandCount; ++i) {
        shares[i] = (1 - fraction) * shares[i] + (fraction / total) * recurring[i];
    }
}

} // namespace audio
