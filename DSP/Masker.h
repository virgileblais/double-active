#ifndef DOUBLE_ACTIVE_MASKER_H
#define DOUBLE_ACTIVE_MASKER_H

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

// Control thread. Level and match are fractions. A peak of 0 dBFS disables
// the user limit but still prevents samples outside the digital range.
void DAConfigure(DAMasker *masker, float level, float match, float peakDBFS);

// Slider position that preserves nominal RMS when disabling the peak limit.
float DAUncappedLevel(float level, float peakDBFS);

// Capture queue. Only the first channel is needed. No samples are retained.
void DAAnalyze(DAMasker *masker, const float *samples, uint32_t frames,
               uint32_t stride, double inputRate);

// Render thread. Non-interleaved stereo. No allocation, locks or system calls.
void DARender(DAMasker *masker, float *left, float *right, uint32_t frames);

// Read-only telemetry. Values are linear amplitudes relative to the mix.
float DABandHz(int band);
float DABandGain(const DAMasker *masker, int band);
uint64_t DAInputFrames(const DAMasker *masker);
uint64_t DAOutputFrames(const DAMasker *masker);

#ifdef __cplusplus
}
#endif

#endif // DOUBLE_ACTIVE_MASKER_H
