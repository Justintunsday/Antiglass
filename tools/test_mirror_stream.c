// cc -std=c11 -O2 -Wall -Wextra -Werror tools/test_mirror_stream.c -o /tmp/ag-stream && /tmp/ag-stream
#ifdef __APPLE__
#define _DARWIN_C_SOURCE 1
#else
#define _POSIX_C_SOURCE 200809L
#endif
#include <assert.h>
#include <errno.h>
#include <fcntl.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <sys/stat.h>
#include <unistd.h>

static size_t allocations, peak, bytesRead;
static int readInterrupt, writeInterrupt, failAfterChunk;
static void *trackedMalloc(size_t size) {
    ++allocations;
    if (peak < size) peak = size;
    return malloc(size);
}
static ssize_t trackedRead(int fd, void *buf, size_t n) {
    if (readInterrupt) { readInterrupt = 0; errno = EINTR; return -1; }
    if (failAfterChunk && bytesRead >= 65536) { errno = EIO; return -1; }
    ssize_t result = read(fd, buf, n);
    if (result > 0) bytesRead += (size_t)result;
    return result;
}
static ssize_t trackedWrite(int fd, const void *buf, size_t n) {
    if (writeInterrupt) { writeInterrupt = 0; errno = EINTR; return -1; }
    return write(fd, buf, n > 8191 ? 8191 : n);
}
#define malloc trackedMalloc
#define read trackedRead
#define write trackedWrite
#ifdef AG_BASELINE
#include "IconMirror.h"
#else
#include "../tweak/IconMirror.h"
#endif
#undef write
#undef read
#undef malloc

// Synthetic PNG signature plus deterministic payload, no image decoder required.
static void makeFile(const char *path, size_t n, int valid) {
    FILE *f = fopen(path, "wb");
    assert(f);
    uint8_t data[4096];
    for (size_t i = 0; i < sizeof data; i++) data[i] = (uint8_t)(i * 13u);
    if (valid) memcpy(data, "\x89PNG\r\n\x1a\n", 8);
    while (n) {
        size_t count = n < sizeof data ? n : sizeof data;
        assert(fwrite(data, 1, count, f) == count);
        n -= count;
    }
    assert(fclose(f) == 0);
}

static void equalFiles(const char *a, const char *b) {
    FILE *x = fopen(a, "rb"), *y = fopen(b, "rb");
    assert(x && y);
    uint8_t u[4096], v[4096];
    for (;;) {
        size_t n = fread(u, 1, sizeof u, x);
        assert(fread(v, 1, sizeof v, y) == n && memcmp(u, v, n) == 0);
        if (!n) break;
    }
    assert(feof(x) && feof(y));
    fclose(x);
    fclose(y);
    struct stat src, dst;
    assert(!stat(a, &src) && !stat(b, &dst));
    assert(AGStatMtimeEquals(&src, &dst) && (dst.st_mode & 0777) == 0644);
}

int main(void) {
    char dir[] = "/tmp/ag-stream-XXXXXX";
    assert(mkdtemp(dir) && chdir(dir) == 0);
    assert(!mkdir("src", 0755) && !mkdir("src/dark", 0755));
    const size_t large = 16u*1024*1024;
    makeFile("src/light.png", large, 1);
    makeFile("src/dark/icon.png", 65537, 1);
    makeFile("src/bad.png", large, 0);
    AGIconMirrorResult sync = AGSyncIconMirrorDirectories("src", "dst");
    assert(sync.updated == 2 && sync.skippedCorrupt == 1);
    equalFiles("src/light.png", "dst/light.png");
    equalFiles("src/dark/icon.png", "dst/dark/icon.png");
    printf("3 changed files: %zu allocations, largest %zu bytes, invalid input read %zu bytes\n",
           allocations, peak, bytesRead - large - 65537);
#ifndef AG_BASELINE
    assert(allocations == 1 && peak == 65536 && bytesRead == large+65537+65536);
    assert(!unlink("src/bad.png"));
    allocations = bytesRead = 0;
    sync = AGSyncIconMirrorDirectories("src", "dst");
    assert(!sync.updated && !allocations && !bytesRead);
    makeFile("src/light.png", 131073, 1);
    failAfterChunk = 1;
    sync = AGSyncIconMirrorDirectories("src", "dst");
    assert(!sync.updated && !sync.removed && !sync.skippedCorrupt);
    struct stat st;
    assert(!stat("dst/light.png", &st) && (size_t)st.st_size == large);
    failAfterChunk = 0;
    readInterrupt = writeInterrupt = 1;
    sync = AGSyncIconMirrorDirectories("src", "dst");
    assert(sync.updated == 1 && !readInterrupt && !writeInterrupt);
    equalFiles("src/light.png", "dst/light.png");
#else
    assert(!unlink("src/bad.png"));
#endif
    assert(!unlink("src/light.png") && !unlink("dst/light.png"));
    assert(!unlink("src/dark/icon.png") && !unlink("dst/dark/icon.png"));
    assert(!rmdir("src/dark") && !rmdir("dst/dark") && !rmdir("src") && !rmdir("dst"));
    assert(!chdir("/") && !rmdir(dir));
}
