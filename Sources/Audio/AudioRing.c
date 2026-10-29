#include "AudioRing.h"

#include <stdatomic.h>
#include <stdlib.h>
#include <string.h>

struct PVAudioRing {
    float *samples;
    uint32_t capacity;   // power of two
    uint32_t mask;
    _Atomic uint64_t written;
    _Atomic uint32_t sampleRateBits;
};

PVAudioRing *PVAudioRingCreate(uint32_t capacity) {
    uint32_t c = 1024;
    while (c < capacity && c < (1u << 30)) c <<= 1;
    PVAudioRing *ring = calloc(1, sizeof(PVAudioRing));
    if (!ring) return NULL;
    ring->samples = calloc(c, sizeof(float));
    if (!ring->samples) {
        free(ring);
        return NULL;
    }
    ring->capacity = c;
    ring->mask = c - 1;
    atomic_init(&ring->written, 0);
    atomic_init(&ring->sampleRateBits, 0);
    return ring;
}

void PVAudioRingDestroy(PVAudioRing *ring) {
    if (!ring) return;
    free(ring->samples);
    free(ring);
}

uint32_t PVAudioRingCapacity(const PVAudioRing *ring) { return ring->capacity; }

void PVAudioRingWriteDownmix(PVAudioRing *ring, const AudioBufferList *list) {
    if (!ring || !list || list->mNumberBuffers == 0) return;
    // Frames = the shortest buffer; channels = all channels of all buffers.
    uint32_t frames = UINT32_MAX;
    uint32_t channels = 0;
    for (uint32_t b = 0; b < list->mNumberBuffers; b++) {
        const AudioBuffer *buf = &list->mBuffers[b];
        if (!buf->mData || buf->mNumberChannels == 0) continue;
        uint32_t n = buf->mDataByteSize / (uint32_t)(sizeof(float) * buf->mNumberChannels);
        if (n < frames) frames = n;
        channels += buf->mNumberChannels;
    }
    if (channels == 0 || frames == UINT32_MAX || frames == 0) return;

    const float scale = 1.0f / (float)channels;
    uint64_t start = atomic_load_explicit(&ring->written, memory_order_relaxed);
    for (uint32_t i = 0; i < frames; i++) {
        float sum = 0;
        for (uint32_t b = 0; b < list->mNumberBuffers; b++) {
            const AudioBuffer *buf = &list->mBuffers[b];
            if (!buf->mData || buf->mNumberChannels == 0) continue;
            const float *data = (const float *)buf->mData + (size_t)i * buf->mNumberChannels;
            for (uint32_t c = 0; c < buf->mNumberChannels; c++) sum += data[c];
        }
        ring->samples[(start + i) & ring->mask] = sum * scale;
    }
    atomic_store_explicit(&ring->written, start + frames, memory_order_release);
}

void PVAudioRingWriteMono(PVAudioRing *ring, const float *samples, uint32_t count) {
    if (!ring || !samples) return;
    uint64_t start = atomic_load_explicit(&ring->written, memory_order_relaxed);
    for (uint32_t i = 0; i < count; i++) ring->samples[(start + i) & ring->mask] = samples[i];
    atomic_store_explicit(&ring->written, start + count, memory_order_release);
}

uint64_t PVAudioRingWritten(const PVAudioRing *ring) {
    return atomic_load_explicit(&ring->written, memory_order_acquire);
}

void PVAudioRingCopy(const PVAudioRing *ring, uint64_t from, float *dst, uint32_t count) {
    for (uint32_t i = 0; i < count; i++) dst[i] = ring->samples[(from + i) & ring->mask];
}

void PVAudioRingSetSampleRate(PVAudioRing *ring, float rate) {
    uint32_t bits;
    memcpy(&bits, &rate, sizeof bits);
    atomic_store_explicit(&ring->sampleRateBits, bits, memory_order_relaxed);
}

float PVAudioRingSampleRate(const PVAudioRing *ring) {
    uint32_t bits = atomic_load_explicit(&ring->sampleRateBits, memory_order_relaxed);
    float rate;
    memcpy(&rate, &bits, sizeof rate);
    return rate;
}
