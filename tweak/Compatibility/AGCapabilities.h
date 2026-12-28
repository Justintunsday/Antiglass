#pragma once

// AGCapabilities.h — Runtime class, selector, and Objective-C method signature verification.
// Zero UIKit and zero libsubstrate dependencies (safe in iconservicesagent and all processes).

#ifdef __OBJC__
#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#import <string.h>

// Skip ObjC type qualifiers (const, in, inout, out, bycopy, byref, oneway) and atomic prefix.
static inline const char *AGSkipTypeQualifiers(const char *enc) {
    if (!enc) return "";
    while (*enc == 'r' || *enc == 'n' || *enc == 'N' || *enc == 'o' ||
           *enc == 'O' || *enc == 'R' || *enc == 'V' || *enc == 'A') {
        ++enc;
    }
    return enc;
}

// Compare two ObjC runtime type encodings structurally for ABI compatibility.
static inline BOOL AGTypeEncodingCompatible(const char *actual, const char *expected) {
    if (!actual || !expected) return NO;
    actual = AGSkipTypeQualifiers(actual);
    expected = AGSkipTypeQualifiers(expected);
    if (!*actual || !*expected) return NO;

    // Wildcard '*' accepts any single type when a private struct name may vary.
    if (expected[0] == '*' && expected[1] == '\0') return YES;

    // Block ('@?') vs id ('@'): both are object pointers in ABI.
    if (actual[0] == '@' && expected[0] == '@') return YES;

    // BOOL ('B') vs signed char ('c') on Apple platforms.
    if ((actual[0] == 'B' || actual[0] == 'c') && (expected[0] == 'B' || expected[0] == 'c')) {
        return YES;
    }

    // Integral 64-bit signed/unsigned on arm64 (q/Q/l/L) and pointer types ('^').
    if (actual[0] == '^' && expected[0] == '^') return YES;

    // Struct match: compare opening struct name or exact layout prefix.
    if (actual[0] == '{' && expected[0] == '{') {
        const char *aeq = strchr(actual, '=');
        const char *eeq = strchr(expected, '=');
        if (aeq && eeq) {
            size_t alen = (size_t)(aeq - actual);
            size_t elen = (size_t)(eeq - expected);
            if (alen == elen && strncmp(actual, expected, alen) == 0) return YES;
        }
        return strcmp(actual, expected) == 0;
    }

    return actual[0] == expected[0];
}

// Validate a Method's argument count, return type, and explicit parameter types before hooking.
// expectedUserArgCount excludes implicit (self, _cmd). expectedArgTypes may be NULL to check only arity + return.
static inline BOOL AGMethodMatchesSignature(Method m,
                                            unsigned expectedUserArgCount,
                                            const char *expectedRetType,
                                            const char *const *expectedArgTypes) {
    if (!m) return NO;
    unsigned totalArgs = method_getNumberOfArguments(m);
    if (totalArgs != expectedUserArgCount + 2u) return NO;

    if (expectedRetType) {
        char retBuf[64] = {0};
        method_getReturnType(m, retBuf, sizeof(retBuf));
        if (!AGTypeEncodingCompatible(retBuf, expectedRetType)) return NO;
    }

    if (expectedArgTypes) {
        for (unsigned i = 0; i < expectedUserArgCount; i++) {
            if (!expectedArgTypes[i]) continue;
            char argBuf[64] = {0};
            method_getArgumentType(m, i + 2u, argBuf, sizeof(argBuf));
            if (!AGTypeEncodingCompatible(argBuf, expectedArgTypes[i])) return NO;
        }
    }
    return YES;
}

static inline BOOL AGHasInstanceMethodWithSignature(Class cls,
                                                    SEL sel,
                                                    unsigned expectedUserArgCount,
                                                    const char *expectedRetType,
                                                    const char *const *expectedArgTypes) {
    if (!cls || !sel) return NO;
    Method m = class_getInstanceMethod(cls, sel);
    return AGMethodMatchesSignature(m, expectedUserArgCount, expectedRetType, expectedArgTypes);
}

static inline BOOL AGHasClassMethodWithSignature(Class cls,
                                                 SEL sel,
                                                 unsigned expectedUserArgCount,
                                                 const char *expectedRetType,
                                                 const char *const *expectedArgTypes) {
    if (!cls || !sel) return NO;
    Method m = class_getClassMethod(cls, sel);
    return AGMethodMatchesSignature(m, expectedUserArgCount, expectedRetType, expectedArgTypes);
}

// Safe pure-ObjC instance method swizzle with signature validation and idempotency.
static inline BOOL AGSafeHookInstance(Class cls,
                                      SEL sel,
                                      IMP replacement,
                                      IMP *outOrig,
                                      unsigned expectedUserArgCount,
                                      const char *expectedRetType,
                                      const char *const *expectedArgTypes) {
    if (!cls || !sel || !replacement) return NO;
    Method m = class_getInstanceMethod(cls, sel);
    if (!m) return NO;
    if (!AGMethodMatchesSignature(m, expectedUserArgCount, expectedRetType, expectedArgTypes)) return NO;
    IMP cur = method_getImplementation(m);
    if (cur == replacement) return NO;
    if (outOrig) *outOrig = cur;
    class_replaceMethod(cls, sel, replacement, method_getTypeEncoding(m));
    return YES;
}

// Safe pure-ObjC class method swizzle with signature validation and idempotency.
static inline BOOL AGSafeHookClass(Class cls,
                                   SEL sel,
                                   IMP replacement,
                                   IMP *outOrig,
                                   unsigned expectedUserArgCount,
                                   const char *expectedRetType,
                                   const char *const *expectedArgTypes) {
    if (!cls || !sel || !replacement) return NO;
    Class meta = object_getClass((id)cls);
    if (!meta) return NO;
    Method m = class_getClassMethod(cls, sel);
    if (!m) return NO;
    if (!AGMethodMatchesSignature(m, expectedUserArgCount, expectedRetType, expectedArgTypes)) return NO;
    IMP cur = method_getImplementation(m);
    if (cur == replacement) return NO;
    if (outOrig) *outOrig = cur;
    class_replaceMethod(meta, sel, replacement, method_getTypeEncoding(m));
    return YES;
}

#endif /* __OBJC__ */
