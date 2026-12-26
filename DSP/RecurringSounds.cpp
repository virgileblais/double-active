#include "RecurringSounds.hpp"

#include <algorithm>
#include <cmath>

namespace audio {
namespace {

// Use the same floor and compression as the sustained spectrum. Require
// a local rise of roughly 9 dB on both flanks to isolate a brief impact.
constexpr double noiseFloor = 6.3e-8;
constexpr double contrast = 8;
constexpr double minimumOverlap = 0.55;
constexpr double maxFraction = 0.36;

} // namespace

void RecurringSounds::observe(const Bands& power) {
    ++tick;
    history[tick % history.size()] = power;
    auto ago = [&](unsigned windows) -> const Bands& {
        return history[(tick + history.size() - windows) % history.size()];
    };
    const auto& center = ago(15);
    Bands excess{};
    double total = 0, peak = 0;
    for (int i = 0; i < DABandCount; ++i) {
        // Near flanks see the spaces between quick taps. Far flanks let a
        // resonant strike or syllable ring out. Require contrast on both
        // sides so starting or stopping a steady source cannot count twice.
        auto flank = [&](int offset) {
            const int index = 15 + offset;
            return (ago(index - 1)[i] + ago(index)[i] + ago(index + 1)[i]) / 3;
        };
        const double before = std::min(flank(3), flank(14));
        const double after = std::min(flank(-3), flank(-14));
        const double background = std::max({before, after, noiseFloor});
        total += center[i];
        excess[i] = std::max(0.0, center[i] - contrast * background);
        peak += excess[i];
    }

    // Keep the strongest slice in each band. Otherwise a long decay or
    // a strike straddling two boundaries would accumulate extra evidence.
    if (peak > 0) {
        for (int i = 0; i < DABandCount; ++i) impact[i] = std::max(impact[i], excess[i]);
        peakFraction = std::max(peakFraction, peak / total);
        quietSlices = 0;
    } else if (peakFraction > 0 && ++quietSlices == 2) {
        remember();
        impact = {};
        peakFraction = 0;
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
    for (double& band : impact) band /= total;
    // A brief high-frequency clink can stand out in its own bands while a
    // motor dominates the total energy. Reduce its share continuously.
    const double prominence = peakFraction / (peakFraction + 0.01);
    const double level = prominence * total / (total + 0.0004);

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
    const double late = std::max(0.0, age - interval);
    const double tolerance = interval * (1 + confidence) + 0.125 * span;
    const double missed = late / tolerance;
    return 1 / (1 + missed * missed);
}

double RecurringSounds::Profile::weight(uint64_t now) const {
    if (interval == 0) return 0;
    // A long run of matching intervals gets more of a shared budget than
    // a recent pair, even after recognition confidence has saturated.
    const double repetitions = span / interval;
    const double maturity = 1 - 0.5 / std::sqrt(1 + repetitions);
    return confidence * confidence * maturity * strength * retained(double(now - last));
}

void RecurringSounds::Profile::reinforce(const Bands& event, double level, double match, uint64_t now) {
    const double gap = double(now - last);
    const double keep = retained(gap);
    const double prior = confidence * keep;
    const double agreement = std::min(interval, gap) / std::max(interval, gap);

    // Two close events are informative immediately. Repeated agreement
    // with a slower cadence builds evidence too, even at very long intervals.
    const double evidence = match * (2 / std::sqrt(gap / slicesPerWindow) + agreement * keep);
    confidence = 1 - (1 - prior) * std::exp(-evidence);
    // A single long silence cannot be credited as time spent recurring.
    span = keep * (span + match * agreement * std::min(gap, interval));
    if (interval == 0) interval = gap;
    else {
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
    // Allocate a bounded portion of the mix across all recurring profiles.
    // Leave at least 64% for the original sustained and quiet-room mix.
    const double fraction = maxFraction * std::min(1.0, total);
    for (int i = 0; i < DABandCount; ++i) {
        shares[i] = (1 - fraction) * shares[i] + (fraction / total) * recurring[i];
    }
}

} // namespace audio
