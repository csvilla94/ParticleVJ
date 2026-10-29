// Lock-free single-producer / single-consumer ring of mono float samples (M2.1).
// The producer is the Core Audio IO thread (real time: no locks, no allocation, no
// Objective-C/Swift runtime), so writing lives in C. The consumer is the render thread.
#ifndef AudioRing_h
#define AudioRing_h

#include <CoreAudio/CoreAudioTypes.h>
#include <stdint.h>

typedef struct PVAudioRing PVAudioRing;

/// Capacity is rounded up to a power of two.
PVAudioRing *PVAudioRingCreate(uint32_t capacity);
void PVAudioRingDestroy(PVAudioRing *ring);
uint32_t PVAudioRingCapacity(const PVAudioRing *ring);

/// IO thread: averages every channel of every buffer (interleaved or not) into mono and
/// appends it. Assumes 32-bit float samples, the HAL's format for IOProcs.
void PVAudioRingWriteDownmix(PVAudioRing *ring, const AudioBufferList *list);
/// Appends mono samples as they are (tests, and any producer that's already mono).
void PVAudioRingWriteMono(PVAudioRing *ring, const float *samples, uint32_t count);

/// Total samples ever written. Samples [written - capacity, written) are readable.
uint64_t PVAudioRingWritten(const PVAudioRing *ring);
/// Consumer: copies samples [from, from + count). The caller keeps `from` within the last
/// half of the ring so the producer can't overwrite them during the copy.
void PVAudioRingCopy(const PVAudioRing *ring, uint64_t from, float *dst, uint32_t count);

/// Sample rate of what's being written (0 when nothing is running).
void PVAudioRingSetSampleRate(PVAudioRing *ring, float rate);
float PVAudioRingSampleRate(const PVAudioRing *ring);

#endif
