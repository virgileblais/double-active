#pragma once

#include "Masker.h"
#include <array>
#include <cstdint>

namespace audio {

// Capture queue only. One tick is one complete band-power measurement.
// No sample buffers survive analysis or move to the render thread.
class RecurringSounds {
public:
    using Bands = std::array<double, DABandCount>;

    // Measure before transient rejection, blend before the existing smoothers.
    void process(const Bands& power, Bands& shares);

private:
    struct Profile {
        Bands shape{};
        uint64_t last = 0;
        double interval = 0;
        double confidence = 0;
        double span = 0;
        double strength = 0;

        double similarity(const Bands& event) const;
        double retained(double age) const;
        double weight(uint64_t now) const;
        void reinforce(const Bands& event, double level, double match, uint64_t now);
    };

    std::array<Profile, 16> profiles{};
    std::array<Bands, 7> history{};
    Bands impact{};
    uint64_t tick = 0;
    bool collecting = false;

    void detect(const Bands& power);
    void remember();
};

} // namespace audio
