/* ioreport.c — "Energy Model" power channels via libIOReport (Apple Silicon).
 *
 * libIOReport is private: loaded with dlopen/dlsym, never linked in
 * Package.swift. If the library or any symbol is missing, cior_open returns -1.
 *
 * Global state: dylib handle, subscription, previous sample.
 * Only call from Sampler's serial context.
 */
#include "CSensors.h"

#include <dlfcn.h>
#include <string.h>
#include <time.h>

#include <CoreFoundation/CoreFoundation.h>

typedef CFDictionaryRef (*FnCopyChannels)(CFStringRef, CFStringRef, uint64_t, uint64_t, uint64_t);
typedef void *(*FnCreateSubscription)(void *, CFMutableDictionaryRef, CFMutableDictionaryRef *, uint64_t, CFTypeRef);
typedef CFDictionaryRef (*FnCreateSamples)(void *, CFMutableDictionaryRef, CFTypeRef);
typedef CFDictionaryRef (*FnCreateSamplesDelta)(CFDictionaryRef, CFDictionaryRef, CFTypeRef);
typedef int64_t (*FnGetIntegerValue)(CFDictionaryRef, int32_t);
typedef CFStringRef (*FnChannelGetString)(CFDictionaryRef);

static void *gHandle;
static FnCopyChannels pCopyChannels;
static FnCreateSubscription pCreateSubscription;
static FnCreateSamples pCreateSamples;
static FnCreateSamplesDelta pCreateSamplesDelta;
static FnGetIntegerValue pGetIntegerValue;
static FnChannelGetString pGetChannelName;
static FnChannelGetString pGetGroup;
static FnChannelGetString pGetUnitLabel;

static void *gSub;
static CFMutableDictionaryRef gSubbed;
static CFDictionaryRef gPrev;          /* retained previous sample */
static double gPrevTime;

static double monotonic_seconds(void)
{
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (double)ts.tv_sec + (double)ts.tv_nsec * 1e-9;
}

/* Resolve all symbols; returns 0 when every one was found. */
static int load_symbols(void)
{
    pCopyChannels       = (FnCopyChannels)dlsym(gHandle, "IOReportCopyChannelsInGroup");
    pCreateSubscription = (FnCreateSubscription)dlsym(gHandle, "IOReportCreateSubscription");
    pCreateSamples      = (FnCreateSamples)dlsym(gHandle, "IOReportCreateSamples");
    pCreateSamplesDelta = (FnCreateSamplesDelta)dlsym(gHandle, "IOReportCreateSamplesDelta");
    pGetIntegerValue    = (FnGetIntegerValue)dlsym(gHandle, "IOReportSimpleGetIntegerValue");
    pGetChannelName     = (FnChannelGetString)dlsym(gHandle, "IOReportChannelGetChannelName");
    pGetGroup           = (FnChannelGetString)dlsym(gHandle, "IOReportChannelGetGroup");
    pGetUnitLabel       = (FnChannelGetString)dlsym(gHandle, "IOReportChannelGetUnitLabel");
    return pCopyChannels && pCreateSubscription && pCreateSamples && pCreateSamplesDelta &&
           pGetIntegerValue && pGetChannelName && pGetGroup && pGetUnitLabel ? 0 : -1;
}

int cior_open(void)
{
    if (gSub) return 0;

    gHandle = dlopen("/usr/lib/libIOReport.dylib", RTLD_LAZY);
    if (!gHandle) return -1;
    if (load_symbols() != 0) { dlclose(gHandle); gHandle = NULL; return -1; }

    /* Intel machines have no "Energy Model" channels: normal failure path. */
    CFDictionaryRef channels = pCopyChannels(CFSTR("Energy Model"), NULL, 0, 0, 0);
    if (!channels) { dlclose(gHandle); gHandle = NULL; return -1; }

    /* The subscription wants a mutable copy of the channel dictionary. */
    CFMutableDictionaryRef mutable =
        CFDictionaryCreateMutableCopy(kCFAllocatorDefault, 0, channels);
    CFRelease(channels);
    if (!mutable) { dlclose(gHandle); gHandle = NULL; return -1; }

    gSub = pCreateSubscription(NULL, mutable, &gSubbed, 0, NULL);
    CFRelease(mutable);   /* Create functions retain their arguments */
    if (!gSub || !gSubbed) { gSub = NULL; dlclose(gHandle); gHandle = NULL; return -1; }

    gPrevTime = 0;
    return 0;
}

static void copy_string(CFStringRef s, char *out, size_t cap)
{
    out[0] = '\0';
    if (s) CFStringGetCString(s, out, (CFIndex)cap, kCFStringEncodingUTF8);
}

/* mJ / uJ / nJ -> joules (AGENTS.md); "mJ" is the Energy Model default. */
static double to_joules(int64_t raw, const char *unit)
{
    if (strcmp(unit, "nJ") == 0) return (double)raw / 1e9;
    if (strcmp(unit, "uJ") == 0) return (double)raw / 1e6;
    if (strcmp(unit, "J")  == 0) return (double)raw;
    return (double)raw / 1e3;
}

int cior_sample(CIOREnergy *out, int max, double *elapsedSeconds)
{
    if (!gSub || !out || max <= 0) return -1;

    CFDictionaryRef cur = pCreateSamples(gSub, gSubbed, NULL);
    if (!cur) return -1;
    double now = monotonic_seconds();

    if (!gPrev) {                       /* first call: baseline only */
        gPrev = CFRetain(cur);
        gPrevTime = now;
        CFRelease(cur);
        if (elapsedSeconds) *elapsedSeconds = 0;
        return 0;
    }

    int count = 0;
    CFDictionaryRef delta = pCreateSamplesDelta(gPrev, cur, NULL);
    if (delta) {
        CFArrayRef channels = (CFArrayRef)CFDictionaryGetValue(delta, CFSTR("IOReportChannels"));
        if (channels && CFGetTypeID(channels) == CFArrayGetTypeID()) {
            CFIndex n = CFArrayGetCount(channels);
            for (CFIndex i = 0; i < n && count < max; i++) {
                CFDictionaryRef item = (CFDictionaryRef)CFArrayGetValueAtIndex(channels, i);
                if (!item) continue;
                copy_string(pGetGroup(item), out[count].group, sizeof(out[count].group));
                copy_string(pGetChannelName(item), out[count].channel, sizeof(out[count].channel));
                copy_string(pGetUnitLabel(item), out[count].unit, sizeof(out[count].unit));
                out[count].joules = to_joules(pGetIntegerValue(item, 0), out[count].unit);
                count++;
            }
        }
        CFRelease(delta);
    }

    CFRelease(gPrev);
    gPrev = cur;                        /* transfer ownership */
    if (elapsedSeconds) *elapsedSeconds = now - gPrevTime;
    gPrevTime = now;
    return count;
}

void cior_close(void)
{
    if (gPrev) { CFRelease(gPrev); gPrev = NULL; }
    if (gSubbed) { CFRelease(gSubbed); gSubbed = NULL; }
    gSub = NULL;
    if (gHandle) { dlclose(gHandle); gHandle = NULL; }
}
