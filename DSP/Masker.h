#ifndef DOUBLE_ACTIVE_MASKER_H
#define DOUBLE_ACTIVE_MASKER_H

#include <stdbool.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

enum { DABandCount = 16 };
typedef struct DAMasker DAMasker;

// One instance per session. Create/destroy off the audio thread. The input,
// render and control functions can each run on a different serial queue.
DAMasker *DACreate(double outputRate, uint32_t seed);
void DADestroy(DAMasker *masker);

// Capture queue. Only the first channel is needed. No samples are retained.
void DAAnalyze(DAMasker *masker, const float *samples, uint32_t frames,
               uint32_t stride, double inputRate);

// Set while detached from an output. Input analysis may continue.
void DASetOutputRate(DAMasker *masker, double rate);

// Render thread. Non-interleaved stereo. No allocation, locks or system calls.
// Returns false and fills both channels with silence without a live input.
bool DARender(DAMasker *masker, float *left, float *right, uint32_t frames);

// Enable the extra stereo analysis only while the waveform is visible.
// Measurements are short-term mean-square signal power, before mixing with other apps.
void DASetMetering(DAMasker *masker, bool enabled);
float DAInputPower(const DAMasker *masker, int band);
float DAOutputPower(const DAMasker *masker, int band);

// Read-only telemetry. Gains are linear amplitudes relative to the mix.
float DABandHz(int band);
float DABandGain(const DAMasker *masker, int band);
uint64_t DAInputFrames(const DAMasker *masker);
uint64_t DAOutputFrames(const DAMasker *masker);

#ifdef __cplusplus
}
#endif

#endif // DOUBLE_ACTIVE_MASKER_H
