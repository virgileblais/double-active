#include "RecurringSounds.hpp"
#include <cassert>
#include <cmath>
#include <iostream>
#include <numeric>

namespace {
using Bands = audio::RecurringSounds::Bands;
constexpr int second = 20; // 50 ms per measurement

Bands tone(int index, double power = 0.003) {
    Bands input{};
    input[index] = power;
    return input;
}

struct Series {
    audio::RecurringSounds tracker;
    Bands mix{};

    double total() const { return std::accumulate(mix.begin(), mix.end(), 0.0); }

    void step(const Bands& power = {}, const Bands& steady = {}) {
        mix = steady;
        for (int i = 0; i < audio::RecurringSounds::slicesPerWindow; ++i) tracker.observe(power);
        tracker.blend(mix);
        for (double weight : mix) assert(std::isfinite(weight) && weight >= 0);
        assert(total() <= 1.000001);
    }

    void quiet(int windows) {
        assert(windows >= 0);
        while (windows-- > 0) step();
    }

    // Complete the impact, including the measurements of its trailing edge.
    void strike(const Bands& power) {
        step(power);
        quiet(4);
    }

    void repeat(int count, int interval, int band = 11) {
        for (int i = 0; i < count; ++i) {
            if (i) quiet(interval - 5);
            strike(tone(band));
        }
    }
};

void isolated() {
    Series split;
    split.step(tone(11));
    split.step(tone(11));
    split.quiet(10 * second);
    assert(split.total() == 0);
    split.strike(tone(3));
    assert(split.total() == 0); // An unrelated second impact is not a repeat.
    for (int i = 0; i < 6; ++i) {
        for (int n = 0; n < 100; ++n) {
            split.step(tone(8), tone(8, 0.7));
            assert(split.mix == tone(8, 0.7));
        }
        split.quiet(second);
        assert(split.total() == 0);
    }
}

void fastAndRinging() {
    // Both inputs average to the same power in every steady-path window.
    // Only one has a series of distinct taps separated by quiet slices.
    audio::RecurringSounds train, sustained, ringing, bass;
    for (int n = 0; n < 200; ++n) {
        train.observe(n % 5 == 0 ? tone(12) : Bands{});
        sustained.observe(tone(12, 0.003 / 5));
        // The same sub-window variation in a narrow bass band is
        // unreliable. Each 10 ms slice contains just over one cycle.
        bass.observe(n % 5 == 0 ? tone(2) : tone(2, 0.0002));
        // A slower resonance does not return to baseline between hits.
        ringing.observe(tone(10, 0.003 * std::exp(-(n % 58) / 6.0)));
    }
    Bands taps{}, constant{}, rings{}, low{};
    train.blend(taps);
    sustained.blend(constant);
    ringing.blend(rings);
    bass.blend(low);
    assert(low == Bands{});
    assert(taps[12] > 0.25 && constant == Bands{});
    assert(rings[10] > 0.1);
}

void runsOfTaps() {
    // Six taps at 80 ms spacing, then a four-second lull. The interval
    // within a run must not determine when the next run becomes exposed.
    Series footsteps;
    auto run = [&] {
        for (int i = 0; i < 48; ++i) {
            footsteps.tracker.observe(i % 8 == 0 ? tone(12) : Bands{});
        }
        footsteps.quiet(4); // complete the final tap
    };
    run();
    const double burst = footsteps.total();
    footsteps.quiet(4 * second);
    const double firstGap = footsteps.total();
    assert(burst > 0 && firstGap > 0.60 * burst);
    for (int i = 0; i < 8; ++i) {
        run();
        footsteps.quiet(4 * second);
    }
    const double familiarGap = footsteps.total();
    assert(familiarGap > 1.2 * firstGap);
    footsteps.quiet(120 * second);
    assert(footsteps.total() < 0.03 * familiarGap);
}

double pair(const Bands& secondHit, int gap) {
    Series series;
    series.strike(tone(11));
    assert(series.total() == 0);
    series.quiet(gap - 5);
    series.strike(secondHit);
    return series.total();
}

void recognition() {
    auto partial = tone(11, 0.0018);
    partial[12] = 0.0012;
    const double exact = pair(tone(11), second);
    const double quieter = pair(tone(11, 0.0003), second);
    const double related = pair(partial, second);
    assert(exact > 0 && quieter > exact * 0.95);
    assert(related > 0 && related < quieter);
    assert(pair(tone(4), second) == 0);
    assert(exact > pair(tone(11), 45 * second));
    assert(pair(tone(11), 90 * second) > 0);

    // An occasional but predictable hit can build strong evidence, even
    // if every pair of successive strikes is several minutes apart.
    Series sparse;
    sparse.repeat(8, 180 * second);
    const double active = sparse.total();
    assert(active > 0.25);
    sparse.quiet(180 * second - 5);
    assert(sparse.total() == active); // Before the next impact, not after.
}

double overMotor(double level) {
    Series series;
    for (int t = 0; t < 12 * second; ++t) {
        auto measured = tone(2);
        if (t % second == 0) measured[11] = level;
        series.step(measured, tone(2, 1));
        assert(series.mix[2] >= 0.64);
    }
    return series.mix[11];
}

void prominence() {
    // Even when a motor has over 100 times the energy, a recurring clink
    // can be prominent against the local background at high frequencies.
    const double faint = overMotor(0.000001);
    const double soft = overMotor(0.000018);
    const double strong = overMotor(0.003);
    assert(overMotor(0) == 0);
    assert(faint < 0.01 && soft > 0.04 && strong > soft * 2);
}

void prevention() {
    Series shortRun, dryer;
    shortRun.repeat(6, 2 * second);
    shortRun.quiet(30 * second);
    // About 30 minutes of clanks with varying pitch balance and timing.
    for (int i = 0; i < 900; ++i) {
        if (i) dryer.quiet(int(std::lround(40 + 10 * std::sin(17.35 * i))) - 5);
        const double balance = 0.75 + 0.21 * std::sin(6.7883 * i);
        auto hit = tone(11, 0.003 * balance);
        hit[12] = 0.003 * (1 - balance);
        dryer.strike(hit);
    }
    const double active = dryer.total();
    assert(active > 0.30 && dryer.mix[11] > dryer.mix[12] && dryer.mix[12] > 0);
    dryer.quiet(30 * second);
    assert(dryer.total() > 0.90 * active && shortRun.total() < 0.10 * active);
    dryer.quiet(90 * second);
    assert(dryer.total() > 0.50 * active);
    dryer.quiet(30 * 60 * second);
    assert(dryer.total() < 0.03 * active);
}

void competition() {
    Series both;
    // Two interleaved sources with the same level and different cadences.
    for (int t = 0; t < 120 * second; ++t) {
        if (t % 10 == 0) both.step(tone(11));
        else if (t % 100 == 5) both.step(tone(6));
        else both.step();
        assert(both.total() <= 0.720001);
    }
    assert(both.total() > 0.70); // No dominant motor to compete with.
    assert(both.mix[11] > both.mix[6] && both.mix[6] > 0.1);
    both.step({}, tone(2, 1));
    assert(both.mix[2] >= 0.64 && std::abs(both.total() - 1) < 1e-8);

    // Exhaust the candidate pool. Novel patterns must not erase a well
    // established one or gain any share merely by arriving in succession.
    Series pressure;
    pressure.repeat(150, second, 12);
    for (int i = 0; i < DABandCount; ++i) {
        if (i != 12) pressure.strike(tone(i));
    }
    Bands broadband;
    broadband.fill(0.002);
    pressure.strike(broadband);
    assert(pressure.mix[12] > 0.25 && pressure.total() == pressure.mix[12]);
}
} // namespace

int main() {
    isolated();
    fastAndRinging();
    runsOfTaps();
    recognition();
    prominence();
    prevention();
    competition();
    std::cout << "PASS: isolated hits, similarity, slow and variable repetitions, active gap coverage, decay and competition\n";
}
