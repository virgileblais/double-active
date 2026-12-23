#pragma once

#include "Masker.h"
#include <CoreAudio/CoreAudio.h>

#ifdef __cplusplus
extern "C" {
#endif

// A direct device plays only the masker. A checking tap observes the system
// mix without echoing it. Only a verified, muted-when-read tap is played back.
typedef enum { DAOutputDirect, DAOutputChecking, DAOutputReducing } DAOutputMode;
typedef struct DAOutputMix DAOutputMix;

DAOutputMix* DAOutputCreate(double rate, uint32_t channels, uint32_t ignoredInputs, DAOutputMode mode);
void DAOutputDestroy(DAOutputMix* mix);
void DAOutputSetLevel(DAOutputMix* mix, float targetDBA, float referenceDBA);
void DAOutputSetMasker(DAOutputMix* mix, DAMasker* masker);
void DAOutputSetPlaying(DAOutputMix* mix, bool playing);
float DAOutputMaskGain(const DAOutputMix* mix);
float DAOutputReduction(const DAOutputMix* mix);
float DAOutputMeanSquare(const DAOutputMix* mix);
bool DAOutputHasSignal(const DAOutputMix* mix);
bool DAOutputInvalid(const DAOutputMix* mix);
uint64_t DAOutputCallbacks(const DAOutputMix* mix);

// Disable the physical inputs of a duplex device before starting the IOProc.
// The tap streams, if any, are the final inputs on the private aggregate.
OSStatus DARegisterOutput(AudioDeviceID device, DAOutputMix* mix, AudioDeviceIOProcID* proc,
                          uint32_t inputCount, uint32_t tapCount);
OSStatus DAOutputRender(AudioDeviceID device, const AudioTimeStamp* now,
                        const AudioBufferList* inputs, const AudioTimeStamp* inputTime,
                        AudioBufferList* outputs, const AudioTimeStamp* outputTime, void* context);

#ifdef __cplusplus
}
#endif
