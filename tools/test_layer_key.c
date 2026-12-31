#include "../tweak/LayerKey.h"
#include <assert.h>
#include <stdio.h>
#include <stdlib.h>

static void keys(void) {
    uint8_t key[300], out[256], expected[300];
    for (size_t i = 0; i < sizeof key; i++) key[i] = (uint8_t)(i*37);
    for (size_t n = 0; n <= 260; n++) {
        memset(expected, 0, sizeof expected);
        memcpy(expected, key, n);
        assert(AGPadKey(out, sizeof out, key, n) == (n <= 248));
        if (n <= 248) assert(!memcmp(expected, out, n + 8));
    }
    assert(!AGPadKey(out, sizeof out, key, SIZE_MAX));
    const uint8_t list[] = {17,0,47,1, 7,0,1,0, 7,0,2,0, 55};
    uint8_t q[] = {7,0,1,0, 17,0,47,1, 3,0,0,0, 0,0,0,0, 7,0,2,0};
    assert(AGMatchesLayer(list, sizeof list, q, 5));
    q[2] = 2;
    assert(!AGMatchesLayer(list, sizeof list, q, 5));
    q[2] = 1;
    q[10] = 1;
    assert(!AGMatchesLayer(list, sizeof list, q, 5));
    assert(AGMatchesLayer(NULL, 0, NULL, 0));
}

int main(void) {
    keys();
    uint8_t src[272] = {0}, out[280];
    unsigned padded = 0;
    for (size_t i = 0; i < 100000; i++) {
        size_t n = (i % 69)*4;
        padded += AGPadKey(out, sizeof out, src, n);
        assert(!memcmp(out, src, n));
    }
    assert(padded == 100000);
    printf("CSI keys, 0..68 pairs: %u stack copies, zero dynamic fallbacks.\n", padded);
}
