#pragma once

#include <cstdint>
#include <vector>

namespace audio {

// The weighting filter is only in the detector. Playback retains the original
// frequency response. Coefficients and all history are prepared off the IO thread.
struct AWeighting {
    struct State {
        double high[4]{};
        double low[2]{};
        double z1 = 0, z2 = 0;
    };

    explicit AWeighting(double sampleRate);
    double measure(double input, State& state) const;

private:
    double pole[4], lowPole, correction, normalization;
};

// A linked gain across the entire output preserves stereo balance. The
// loudest channel sets the gain, even for out-of-phase audio.
class Loudness {
public:
    static constexpr unsigned maxChannels = 32;
    Loudness(double sampleRate, unsigned channels);
    unsigned latency() const { return delayFrames; }
    double gain() const { return applied; }
    // Actual A-weighted output power, measured after the gain ramp.
    double power() const { return meanSquare; }

    // Both calls are serialized on the real-time thread. The reference is
    // the route's estimated dBA at unity RMS at the current device gain.
    void setLevel(double targetDBA, double referenceDBA);
    void process(float* frame);

private:
    struct Energy { double weighted = 0, broadband = 0, output = 0; };
    struct Maximum { uint64_t time; double power; };
    const unsigned channels, window, ramp, delayFrames;
    const double recovery;
    AWeighting filter;
    std::vector<AWeighting::State> inputStates, outputStates;
    std::vector<Energy> energy, sums;
    std::vector<double> gains;
    std::vector<float> delay;
    std::vector<Maximum> maxima;
    uint64_t time = 0;
    unsigned head = 0, tail = 0;
    double ceiling = 1, requested = 1, applied = 1, gainSum, meanSquare = 0;

    double rollingMaximum(double sample);
};

} // namespace audio
