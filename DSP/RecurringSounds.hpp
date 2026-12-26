#pragma once

#include "Masker.h"
#include <array>
#include <cstdint>

namespace audio {

inline constexpr double powerFloor = 6.3e-8;

// The two smoothing stages also determine how long a burst must contribute
// to the target to make its way through to the output.
inline constexpr double spectrumSeconds = 4;
inline constexpr double voiceSeconds = 5;

// Capture queue only. One tick is a 10 ms band-power measurement.
// No sample buffers survive analysis or move to the render thread.
class RecurringSounds {
public:
    using Bands = std::array<double, DABandCount>;

    // Observe before averaging into the steady path. Blend at its slower rate.
    static constexpr int slicesPerWindow = 5;
    void observe(const Bands& power);
    void blend(Bands& shares) const;

private:
    struct Profile {
        Bands shape{};
        uint64_t last = 0;
        double interval = 0;
        double confidence = 0;
        double span = 0;
        double strength = 0;
        double returnInterval = 0;

        double similarity(const Bands& event) const;
        double retained(double age) const;
        double weight(uint64_t now) const;
        void reinforce(const Bands& event, double level, double match, uint64_t now);
    };

    std::array<Profile, 16> profiles{};
    std::array<Bands, 31> history{};
    Bands impact{};
    uint64_t tick = 0;
    int quietSlices = -1;

    void remember();
};

} // namespace audio
