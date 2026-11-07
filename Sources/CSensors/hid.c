/* hid.c — IOHID thermal sensors (Apple Silicon). Read-only.
 *
 * The IOHIDEventSystemClient API is private; the declarations below are
 * intentionally kept out of the public header.
 *
 * Global state (perf): the client and its matching service list are created
 * once and reused for the process lifetime; only the per-service events are
 * copied per read. Only call from Sampler's serial context.
 */
#include "CSensors.h"

#include <stdbool.h>
#include <string.h>

#include <CoreFoundation/CoreFoundation.h>

typedef struct __IOHIDEventSystemClient *IOHIDEventSystemClientRef;
typedef struct __IOHIDServiceClient *IOHIDServiceClientRef;
typedef struct __IOHIDEvent *IOHIDEventRef;
extern IOHIDEventSystemClientRef IOHIDEventSystemClientCreate(CFAllocatorRef);
extern int IOHIDEventSystemClientSetMatching(IOHIDEventSystemClientRef, CFDictionaryRef);
extern CFArrayRef IOHIDEventSystemClientCopyServices(IOHIDEventSystemClientRef);
extern CFTypeRef IOHIDServiceClientCopyProperty(IOHIDServiceClientRef, CFStringRef);
extern IOHIDEventRef IOHIDServiceClientCopyEvent(IOHIDServiceClientRef, int64_t, int32_t, int64_t);
extern double IOHIDEventGetFloatValue(IOHIDEventRef, int32_t);

enum {
    kTemperaturePrimaryUsagePage = 0xff00,
    kTemperaturePrimaryUsage     = 5,
    kHIDEventTypeTemperature     = 15,
    kHIDFieldTemperature         = 15 << 16,
};

/* Matching dictionary: PrimaryUsagePage = 0xff00, PrimaryUsage = 5. */
static CFDictionaryRef create_matching(void)
{
    int page = kTemperaturePrimaryUsagePage;
    int usage = kTemperaturePrimaryUsage;
    const void *keys[]   = { CFSTR("PrimaryUsagePage"), CFSTR("PrimaryUsage") };
    const void *values[] = {
        CFNumberCreate(kCFAllocatorDefault, kCFNumberIntType, &page),
        CFNumberCreate(kCFAllocatorDefault, kCFNumberIntType, &usage),
    };
    CFDictionaryRef matching = CFDictionaryCreate(kCFAllocatorDefault, keys, values, 2,
                                                  &kCFTypeDictionaryKeyCallBacks,
                                                  &kCFTypeDictionaryValueCallBacks);
    CFRelease(values[0]);
    CFRelease(values[1]);
    return matching;
}

static void copy_name(CFTypeRef product, char out[64])
{
    out[0] = '\0';
    if (product && CFGetTypeID(product) == CFStringGetTypeID()) {
        CFStringGetCString((CFStringRef)product, out, 64, kCFStringEncodingUTF8);
    }
}

/* Cached once (perf): creating the client + copying the service list costs
 * ~100 ms per call, so both live for the whole process. gNoServices marks
 * the definitive "no thermal services" answer (normal on Intel). */
static IOHIDEventSystemClientRef gClient = NULL;
static CFArrayRef gServices = NULL;
static bool gNoServices = false;

static bool ensure_services(void)
{
    if (gServices) return true;
    if (gNoServices) return false;
    IOHIDEventSystemClientRef client = IOHIDEventSystemClientCreate(kCFAllocatorDefault);
    if (!client) return false;                 /* transient: retry next time */
    CFDictionaryRef matching = create_matching();
    if (!matching) { CFRelease(client); return false; }
    IOHIDEventSystemClientSetMatching(client, matching);
    CFRelease(matching);
    gServices = IOHIDEventSystemClientCopyServices(client);
    gClient = client;                          /* services need the client */
    if (!gServices) { gNoServices = true; return false; }
    return true;
}

int chid_read_temps(CHIDTemp *out, int max)
{
    if (!out || max <= 0) return -1;
    if (!ensure_services()) return 0;          /* no thermal services: normal on Intel */

    int count = 0;
    CFIndex n = CFArrayGetCount(gServices);
    for (CFIndex i = 0; i < n && count < max; i++) {
        IOHIDServiceClientRef svc = (IOHIDServiceClientRef)CFArrayGetValueAtIndex(gServices, i);
        if (!svc) continue;

        IOHIDEventRef event = IOHIDServiceClientCopyEvent(svc, kHIDEventTypeTemperature, 0, 0);
        if (!event) continue;             /* not a temperature sensor */
        double value = IOHIDEventGetFloatValue(event, kHIDFieldTemperature);
        CFRelease(event);

        CFTypeRef product = IOHIDServiceClientCopyProperty(svc, CFSTR("Product"));
        copy_name(product, out[count].name);
        if (product) CFRelease(product);

        out[count].value = value;
        count++;
    }
    return count;
}
