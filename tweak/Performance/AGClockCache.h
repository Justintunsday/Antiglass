#pragma once
#include <stdbool.h>
#include <stdint.h>
#include <string.h>

// Keep image ownership in the UIKit caller. order[0] is most recently used.
enum { AGClockSlots = 16, AGClockMaxBytes = 512 * 1024 };
typedef struct {
    double width, height, scale;
    bool dark;
} AGClockKey;

typedef struct {
    AGClockKey keys[AGClockSlots];
    uint8_t order[AGClockSlots];
    unsigned count;
} AGClockIndex;

static inline bool AGClockFits(uint64_t stride, uint64_t rows) {
    return stride && rows && stride <= AGClockMaxBytes / rows;
}

static inline int AGClockFind(AGClockIndex *index, AGClockKey key) {
    for (unsigned i = 0; i < index->count; i++) {
        uint8_t slot = index->order[i];
        AGClockKey k = index->keys[slot];
        if (k.width != key.width || k.height != key.height ||
            k.scale != key.scale || k.dark != key.dark) continue;
        if (i) {
            memmove(index->order + 1, index->order, i);
            index->order[0] = slot;
        }
        return slot;
    }
    return -1;
}

// Caller serializes changes and releases the removed image on each pop.
static inline unsigned AGClockPop(AGClockIndex *index) {
    return index->order[--index->count];
}

static inline unsigned AGClockInsert(AGClockIndex *index, AGClockKey key, bool reduced) {
    unsigned limit = reduced ? AGClockSlots / 2 : AGClockSlots;
    unsigned slot;
    if (index->count >= limit) {
        slot = AGClockPop(index);
    } else {
        unsigned used = 0;
        for (unsigned i = 0; i < index->count; i++) used |= 1u << index->order[i];
        for (slot = 0; used & (1u << slot); slot++) {}
    }
    memmove(index->order + 1, index->order, index->count);
    index->order[0] = (uint8_t)slot;
    index->keys[slot] = key;
    index->count++;
    return slot;
}
