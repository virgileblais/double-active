#include "Loudness.hpp"

#include <algorithm>
#include <cmath>

namespace audio {
namespace {
constexpr double tau = 6.283185307179586;
constexpr double highPass[] = {20.598997, 20.598997, 107.65265, 737.86223};
constexpr double lowPass = 12194.217;
}

AWeighting::AWeighting(double rate) {
    // Matched poles for the A curve, normalized to exactly 0 dB at 1 kHz.
    // Fit a symmetric three-tap correction to the upper part of the curve to
    // avoid attenuating treble excessively near Nyquist on headset profiles.
    auto distance = [rate](double f) { return 2 * (1 - std::cos(tau * f / rate)); };
    lowPole = std::exp(-tau * lowPass / rate);
    auto ratio = [&](double f) {
        return ((1-lowPole)*(1-lowPole) + lowPole*distance(f)) / (1 + f*f/(lowPass*lowPass));
    };
    const double upper = std::min(10000.0, rate * 0.32);
    const double r = ratio(upper) / ratio(1000);
    correction = (1 - r) / (distance(upper) - r * distance(1000));
    const double d = distance(1000);
    normalization = ((1-lowPole)*(1-lowPole) + lowPole*d) / (1 - correction*d);
    for (unsigned i = 0; i < 4; ++i) {
        const double a = pole[i] = std::exp(-tau * highPass[i] / rate);
        normalization *= std::sqrt(((1-a)*(1-a) + a*d) / d);
    }
}

double AWeighting::measure(double x, State& s) const {
    for (unsigned i = 0; i < 4; ++i) {
        const double y = x - s.high[i];
        s.high[i] += (1 - pole[i]) * y;
        x = y;
    }
    for (auto& history : s.low) x = history = x + lowPole * history;
    const double corrected = s.z1 + correction * (x + s.z2 - 2*s.z1);
    s.z2 = s.z1;
    s.z1 = x;
    return normalization * corrected;
}

Loudness::Loudness(double rate, unsigned count)
    : channels(count), window(unsigned(std::lround(rate * 0.010))),
      ramp(unsigned(std::lround(rate * 0.003))),
      delayFrames(window + ramp), recovery(-std::expm1(-1 / (rate * 0.22))), filter(rate),
      inputStates(count), outputStates(count), energy(window * count), sums(count), gains(ramp, 1),
      delay(delayFrames * count), maxima(delayFrames + 2), gainSum(ramp) {}

void Loudness::setLevel(double target, double reference) {
    // Leave a tenth of a dB for the difference between weighting a
    // changing gain envelope and scaling a pre-weighted signal.
    constexpr double margin = 0.1;
    const double next = std::pow(10.0, (target - reference - margin) / 20);
    if (next == ceiling) return;
    // A volume increase or a lower user limit can affect samples already
    // queued for playback. Tighten their gain immediately, never boost.
    if (next < ceiling && head != tail) {
        const double required = next / std::sqrt(std::max(maxima[head].power, 1e-20));
        if (required < applied) {
            applied = requested = std::min(requested, required);
            std::fill(gains.begin(), gains.end(), applied);
            gainSum = ramp * applied;
        }
    }
    ceiling = next;
}

double Loudness::rollingMaximum(double power) {
    // A monotone ring gives the highest recent window energy in amortized
    // constant time without allocating or synchronizing with the UI.
    const unsigned size = static_cast<unsigned>(maxima.size());
    if (head != tail && maxima[head].time + delayFrames < time) head = (head + 1) % size;
    while (head != tail) {
        const unsigned prior = (tail + size - 1) % size;
        if (maxima[prior].power > power) break;
        tail = prior;
    }
    maxima[tail] = {time, power};
    tail = (tail + 1) % size;
    return maxima[head].power;
}

void Loudness::process(float* frame) {
    const unsigned pos = (time % window) * channels;
    double highest = 0;
    for (unsigned c = 0; c < channels; ++c) {
        if (!std::isfinite(frame[c])) frame[c] = 0;
        const double input = frame[c];
        const double sample = filter.measure(input, inputStates[c]);
        auto& old = energy[pos + c];
        auto& sum = sums[c];
        sum.weighted += sample * sample - old.weighted;
        sum.broadband += input * input - old.broadband;
        old.weighted = sample * sample;
        old.broadband = input * input;
        // A fast gain change can shift strong sub-bass into the audible
        // range. Keep at most 20 dB of broadband RMS headroom over the
        // weighted budget. A single digital peak never drives the gain.
        highest = std::max({highest, sum.weighted, sum.broadband * 0.01});
    }
    const double loudest = rollingMaximum(highest / window);
    const double limit = loudest > ceiling*ceiling ? ceiling / std::sqrt(loudest) : 1;
    requested += std::min(limit - requested, (limit - requested) * recovery);
    // Delay the dry signal long enough to measure a complete 10 ms window
    // and finish the 3 ms gain ramp before that window reaches the output.
    auto& prior = gains[time % ramp];
    gainSum += requested - prior;
    prior = requested;
    applied = std::clamp(gainSum / ramp, 0.0, 1.0);
    const unsigned slot = (time % delayFrames) * channels;
    double output = 0;
    for (unsigned c = 0; c < channels; ++c) {
        const float dry = frame[c];
        frame[c] = static_cast<float>(delay[slot + c] * applied);
        delay[slot + c] = dry;

        const double measured = filter.measure(frame[c], outputStates[c]);
        auto& old = energy[pos + c].output;
        sums[c].output += measured * measured - old;
        old = measured * measured;
        output = std::max(output, sums[c].output);
    }
    meanSquare = output / window;
    ++time;
}

} // namespace audio
