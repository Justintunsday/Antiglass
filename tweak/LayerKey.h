#pragma once
#include <stdint.h>
#include <stdbool.h>
#include <stddef.h>
#include <string.h>

// CSI keys consist of little-endian attribute/value pairs. Preserve first
// match, missing-as-zero, trailing fragments and query terminator semantics.
static inline uint16_t AGKeyWord(const uint8_t *p) {
    return (uint16_t)(p[0] | ((uint16_t)p[1] << 8));
}

static inline bool AGMatchesLayer(const uint8_t *key, size_t bytes,
                                  const uint8_t *query, size_t pairs) {
    for (size_t i = 0; i < pairs; i++) {
        uint16_t attr = AGKeyWord(query + 4*i);
        if (!attr) break;
        uint16_t value = 0;
        for (size_t j = 0; j < bytes / 4; j++) {
            if (AGKeyWord(key + 4*j) == attr) {
                value = AGKeyWord(key + 4*j + 2);
                break;
            }
        }
        if (value != AGKeyWord(query + 4*i + 2)) return false;
    }
    return true;
}

// Common bitmap keys fit on the stack. The caller retains the original
// dynamically sized path for longer keys. Never truncate a rendition key.
static inline bool AGPadKey(uint8_t *out, size_t capacity, const void *key, size_t length) {
    if (capacity < 8 || length > capacity - 8) return false;
    if (length) memcpy(out, key, length);
    memset(out + length, 0, 8);
    return true;
}
