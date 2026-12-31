// cc -std=c11 -O2 -Wall -Wextra -Werror tools/test_clock_cache.c -o /tmp/test-clock && /tmp/test-clock
#include <assert.h>
#include <stdio.h>
#include "../tweak/Performance/AGClockCache.h"

static AGClockKey face(unsigned n) {
    return (AGClockKey){60 + n, 60 + n, 3, false};
}

static void verify(const AGClockIndex *index, unsigned limit) {
    assert(index->count <= limit);
    unsigned seen = 0;
    for (unsigned i = 0; i < index->count; i++) {
        unsigned slot = index->order[i];
        assert(slot < AGClockSlots && !(seen & (1u << slot)));
        seen |= 1u << slot;
    }
}

static void replay(unsigned variants) {
    // Integral dimensions make the old rounded keys unambiguous.
    // Alternate one frequently used face with a rotation of other sizes.
    AGClockIndex index = {0};
    bool old[33] = {0};
    unsigned count = 0, before = 0, after = 0;
    for (unsigned i = 0; i < 100000; i++) {
        unsigned n = i % 2 ? 1 + (i / 2) % variants : 0;
        if (!old[n]) {
            before++;
            if (count == 16) {
                memset(old, 0, sizeof old);
                count = 0;
            }
            old[n] = true;
            count++;
        }
        if (AGClockFind(&index, face(n)) < 0) {
            after++;
            AGClockInsert(&index, face(n), false);
        }
    }
    printf("100000 requests, %u sizes: misses %u -> %u\n", variants + 1, before, after);
    if (variants <= 15) assert(before == variants + 1 && after == before);
    else assert(after == 50001 && after < before);
}

int main(void) {
    assert(AGClockFits(1024, 512) && !AGClockFits(1024, 513));
    assert(!AGClockFits(UINT64_MAX, 2) && !AGClockFits(1, 0) && !AGClockFits(0, 1));
    AGClockIndex index = {0};
    for (unsigned i = 0; i < 16; i++) AGClockInsert(&index, face(i), false);
    assert(AGClockFind(&index, (AGClockKey){60.1,60,3,false}) < 0);
    assert(AGClockFind(&index, (AGClockKey){60,60.1,3,false}) < 0);
    assert(AGClockFind(&index, (AGClockKey){60,60,3.1,false}) < 0);
    assert(AGClockFind(&index, (AGClockKey){60,60,3,true}) < 0);
    assert(AGClockFind(&index, face(0)) == 0);
    assert(AGClockInsert(&index, face(16), false) == 1);
    while (index.count > 8) AGClockPop(&index);
    assert(AGClockFind(&index, face(0)) == 0);
    for (unsigned i = 17; i < 50; i++) {
        unsigned slot = AGClockInsert(&index, face(i), i < 25);
        assert(AGClockFind(&index, face(i)) == (int)slot);
        verify(&index, i < 25 ? 8 : 16);
    }
    assert(index.count == 16);
    while (index.count) AGClockPop(&index);
    assert(AGClockFind(&index, face(49)) < 0);
    replay(1);
    replay(15);
    replay(16);
    replay(32);
}
