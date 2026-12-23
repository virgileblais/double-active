#include "OutputMix.h"
#include "Loudness.hpp"

#include <algorithm>
#include <atomic>
#include <cmath>
#include <cstddef>
#include <cstdlib>
#include <cstring>
#include <new>
#include <thread>

namespace {
constexpr unsigned blockSize = 512;
constexpr unsigned maxChannels = audio::Loudness::maxChannels;
constexpr auto relaxed = std::memory_order_relaxed;

struct Buffers {
    struct Channel { float* data; unsigned stride; } channels[maxChannels];
    unsigned frames = 0;

    bool map(const AudioBufferList* list, unsigned offset, unsigned count) {
        if (!list || list->mNumberBuffers <= offset) return false;
        unsigned mapped = 0;
        for (unsigned i = offset; i < list->mNumberBuffers; ++i) {
            const auto& buffer = list->mBuffers[i];
            const auto stride = buffer.mNumberChannels;
            if (!buffer.mData || !stride || stride > count - mapped) return false;
            const unsigned length = buffer.mDataByteSize / (sizeof(float) * stride);
            if (!length || (frames && frames != length)) return false;
            frames = length;
            for (unsigned ch = 0; ch < stride; ++ch) {
                channels[mapped++] = {static_cast<float*>(buffer.mData) + ch, stride};
            }
        }
        return mapped == count;
    }

    float& sample(unsigned channel, unsigned frame) {
        return channels[channel].data[frame * channels[channel].stride];
    }
};
}

struct DAOutputMix {
    const double rate;
    const unsigned channels, ignored;
    const DAOutputMode mode;
    audio::Loudness reducer;
    std::atomic<DAMasker*> source{nullptr}, reading{nullptr};
    std::atomic<bool> playing{false}, verified{false}, invalid{false};
    std::atomic<uint64_t> callbacks{0};
    std::atomic<float> threshold{-40}, reduction{1}, power{0}, maskGain{0};

    // Render thread only.
    float left[blockSize]{}, right[blockSize]{};
    float level = 0;
    double average = 0;
    const double meterStep;
    float previousThreshold = 0;

    DAOutputMix(double rate, unsigned count, unsigned ignored, DAOutputMode mode)
        : rate(rate), channels(count), ignored(ignored), mode(mode),
          reducer(rate, count), meterStep(-std::expm1(-1 / (rate * 0.4))) {}

    void render(Buffers& input, Buffers& output) {
        const float limit = threshold.load(relaxed);
        if (mode != DAOutputDirect && limit != previousThreshold) {
            reducer.setLevel(limit, 0);
            previousThreshold = limit;
        }
        DAMasker* masker = source.load();
        reading.store(masker);
        if (masker != source.load()) masker = nullptr;
        const bool on = masker && playing.load(relaxed);
        const float step = 1.0 / (rate * (on ? 0.8 : 0.065));
        bool fresh = false;
        float values[maxChannels];
        for (unsigned start = 0; start < output.frames; start += blockSize) {
            const unsigned length = std::min(blockSize, output.frames - start);
            const bool sound = masker && DARender(masker, left, right, length);
            for (unsigned i = 0; i < length; ++i) {
                const unsigned frame = start + i;
                for (unsigned c = 0; c < channels; ++c) {
                    const float external = mode == DAOutputDirect ? 0 : input.sample(c, frame);
                    if (std::isfinite(external) && std::abs(external) > 1e-8f) fresh = true;
                    values[c] = mode == DAOutputReducing ? external : 0;
                }
                level = on ? std::min(1.f, level + step) : std::max(0.f, level - step);
                if (sound) {
                    // Masking is an ordinary quiet stereo source. The level
                    // setting is applied once, to the combined mix below.
                    const float gain = 0.2f * level * level * (3 - 2*level);
                    if (channels == 1) values[0] += 0.5f * gain * (left[i] + right[i]);
                    else {
                        values[0] += gain * left[i];
                        values[1] += gain * right[i];
                    }
                }
                if (mode != DAOutputDirect) {
                    reducer.process(values);
                    average += meterStep * (reducer.power() * reducer.gain() * reducer.gain() - average);
                }
                for (unsigned c = 0; c < channels; ++c) output.sample(c, frame) = values[c];
            }
        }
        reading.store(nullptr);
        if (fresh) verified.store(true, relaxed);
        maskGain.store(level, relaxed);
        reduction.store(reducer.gain(), relaxed);
        power.store(average, relaxed);
        callbacks.fetch_add(1, relaxed);
    }
};

static_assert(std::atomic<DAMasker*>::is_always_lock_free);
static_assert(std::atomic<float>::is_always_lock_free);

DAOutputMix* DAOutputCreate(double rate, uint32_t count, uint32_t ignored, DAOutputMode mode) {
    if (!(rate >= 8000 && rate <= 384000) || !count || count > maxChannels) return nullptr;
    return new (std::nothrow) DAOutputMix(rate, count, ignored, mode);
}

void DAOutputDestroy(DAOutputMix* mix) { delete mix; }

void DAOutputSetLevel(DAOutputMix* mix, float target, float reference) {
    if (std::isfinite(target) && std::isfinite(reference)) {
        mix->threshold.store(std::clamp(target - reference, -130.f, 12.f), relaxed);
    }
}

void DAOutputSetMasker(DAOutputMix* mix, DAMasker* next) {
    // Only the control side can wait. Each IOProc is serial. A read after
    // this exchange sees null, a read already in progress finishes before
    // Swift releases the old source or retunes it for another device.
    auto* old = mix->source.exchange(nullptr);
    while (old && mix->reading.load() == old) std::this_thread::yield();
    if (next) {
        DASetOutputRate(next, mix->rate);
        mix->source.store(next);
    }
}

void DAOutputSetPlaying(DAOutputMix* mix, bool playing) { mix->playing.store(playing, relaxed); }
float DAOutputMaskGain(const DAOutputMix* mix) { return mix->maskGain.load(relaxed); }
float DAOutputReduction(const DAOutputMix* mix) { return mix->reduction.load(relaxed); }
float DAOutputMeanSquare(const DAOutputMix* mix) { return mix->power.load(relaxed); }
bool DAOutputHasSignal(const DAOutputMix* mix) { return mix->verified.load(relaxed); }
bool DAOutputInvalid(const DAOutputMix* mix) { return mix->invalid.load(relaxed); }
uint64_t DAOutputCallbacks(const DAOutputMix* mix) { return mix->callbacks.load(relaxed); }

OSStatus DARegisterOutput(AudioDeviceID device, DAOutputMix* mix, AudioDeviceIOProcID* proc,
                          uint32_t count, uint32_t taps) {
    if (count < taps || count > 1024) return kAudioHardwareIllegalOperationError;
    const auto registration = AudioDeviceCreateIOProcID(device, DAOutputRender, mix, proc);
    if (registration != noErr || count == taps) return registration;
    const auto size = offsetof(AudioHardwareIOProcStreamUsage, mStreamIsOn) + count * sizeof(UInt32);
    auto* usage = static_cast<AudioHardwareIOProcStreamUsage*>(std::calloc(1, size));
    if (!usage) return kAudioHardwareUnspecifiedError;
    usage->mIOProc = reinterpret_cast<void*>(*proc);
    usage->mNumberStreams = count;
    for (unsigned i = count - taps; i < count; ++i) usage->mStreamIsOn[i] = 1;
    AudioObjectPropertyAddress key = {
        kAudioDevicePropertyIOProcStreamUsage, kAudioObjectPropertyScopeInput, kAudioObjectPropertyElementMain
    };
    const auto status = AudioObjectSetPropertyData(device, &key, 0, nullptr, UInt32(size), usage);
    std::free(usage);
    return status;
}

OSStatus DAOutputRender(AudioDeviceID, const AudioTimeStamp*, const AudioBufferList* inputs,
                        const AudioTimeStamp*, AudioBufferList* outputs, const AudioTimeStamp*, void* context) {
    auto* mix = static_cast<DAOutputMix*>(context);
    Buffers input, output;
    if (!output.map(outputs, 0, mix->channels) ||
        (mix->mode != DAOutputDirect &&
         (!input.map(inputs, mix->ignored, mix->channels) || input.frames != output.frames))) {
        if (outputs) {
            for (unsigned i = 0; i < outputs->mNumberBuffers; ++i) {
                const auto& b = outputs->mBuffers[i];
                if (b.mData) std::memset(b.mData, 0, b.mDataByteSize);
            }
        }
        mix->invalid.store(true, relaxed);
        return noErr;
    }
    // A Bluetooth profile switch can deliver a single empty cycle followed
    // by a valid layout. Report current health, not a stale startup fault.
    mix->invalid.store(false, relaxed);
    mix->render(input, output);
    return noErr;
}
