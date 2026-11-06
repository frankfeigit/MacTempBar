/* hid.c — IOHID thermal sensors (Apple Silicon). Read-only.
 *
 * The IOHIDEventSystemClient API is private; the declarations below are
 * intentionally kept out of the public header. All CF objects are released
 * inside chid_read_temps.
 *
 * Global state: none. Only call from Sampler's serial context.
 */
#include "CSensors.h"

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

int chid_read_temps(CHIDTemp *out, int max)
{
    if (!out || max <= 0) return -1;

    IOHIDEventSystemClientRef client = IOHIDEventSystemClientCreate(kCFAllocatorDefault);
    if (!client) return -1;

    CFDictionaryRef matching = create_matching();
    if (!matching) { CFRelease(client); return -1; }

    IOHIDEventSystemClientSetMatching(client, matching);
    CFRelease(matching);

    CFArrayRef services = IOHIDEventSystemClientCopyServices(client);
    if (!services) {          /* no thermal services: normal on Intel */
        CFRelease(client);
        return 0;
    }

    int count = 0;
    CFIndex n = CFArrayGetCount(services);
    for (CFIndex i = 0; i < n && count < max; i++) {
        IOHIDServiceClientRef svc = (IOHIDServiceClientRef)CFArrayGetValueAtIndex(services, i);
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
    CFRelease(services);
    CFRelease(client);
    return count;
}
