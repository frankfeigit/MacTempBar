/* battery.c — AppleSmartBattery registry properties. Read-only.
 *
 * These properties are not public API and may change; callers must have a
 * fallback. No global state. Only call from Sampler's serial context.
 */
#include "CSensors.h"

#include <string.h>

#include <CoreFoundation/CoreFoundation.h>
#include <IOKit/IOKitLib.h>

/* Registry numbers may be stored as unsigned 64-bit even when they represent
 * signed values (e.g. InstantAmperage); interpret via two's complement. */
static int cfnum_to_i64(CFNumberRef n, int64_t *out)
{
    if (CFNumberGetValue(n, kCFNumberSInt64Type, out)) return 1;
    double d;
    if (CFNumberGetValue(n, kCFNumberFloat64Type, &d)) {
        if (d >= 9223372036854775808.0) d -= 18446744073709551616.0;
        *out = (int64_t)d;
        return 1;
    }
    return 0;
}

static int dict_get_number(CFDictionaryRef dict, CFStringRef key, int64_t *out)
{
    CFTypeRef v = CFDictionaryGetValue(dict, key);
    if (v && CFGetTypeID(v) == CFNumberGetTypeID())
        return cfnum_to_i64((CFNumberRef)v, out);
    if (v && CFGetTypeID(v) == CFBooleanGetTypeID()) {
        *out = CFBooleanGetValue((CFBooleanRef)v) ? 1 : 0;
        return 1;
    }
    return 0;
}

/* Copy the (owning) property dictionary of the AppleSmartBattery service. */
static int read_properties(CFDictionaryRef *outDict)
{
    io_service_t svc = IOServiceGetMatchingService(kIOMainPortDefault,
                                                   IOServiceMatching("AppleSmartBattery"));
    if (svc == IO_OBJECT_NULL) return -1;   /* no battery service (e.g. Mac mini) */

    CFMutableDictionaryRef props = NULL;
    kern_return_t kr = IORegistryEntryCreateCFProperties(svc, &props, kCFAllocatorDefault, 0);
    IOObjectRelease(svc);
    if (kr != KERN_SUCCESS || !props) {
        if (props) CFRelease(props);
        return -1;
    }
    *outDict = props;
    return 0;
}

int cbat_read(CBattery *out)
{
    if (!out) return -1;

    CFDictionaryRef props = NULL;
    if (read_properties(&props) != 0) return -1;

    memset(out, 0, sizeof(*out));

    CFTypeRef telemetry = CFDictionaryGetValue(props, CFSTR("PowerTelemetryData"));
    if (telemetry && CFGetTypeID(telemetry) == CFDictionaryGetTypeID()) {
        CFDictionaryRef t = (CFDictionaryRef)telemetry;
        int64_t v;
        out->hasTelemetry = 1;
        if (dict_get_number(t, CFSTR("SystemLoad"), &v))
            out->systemLoadW = (double)v / 1000.0;          /* mW -> W */
        if (dict_get_number(t, CFSTR("SystemPowerIn"), &v))
            out->systemPowerInW = (double)v / 1000.0;       /* mW -> W */
    }

    int64_t v;
    if (dict_get_number(props, CFSTR("Voltage"), &v))
        out->voltageV = (double)v / 1000.0;                 /* mV -> V */
    if (dict_get_number(props, CFSTR("InstantAmperage"), &v))
        out->amperageA = (double)v / 1000.0;                /* mA -> A, signed */
    if (dict_get_number(props, CFSTR("ExternalConnected"), &v))
        out->externalConnected = (int)v;

    /* Mac mini exposes the service without a physical battery. */
    int64_t installed;
    if (dict_get_number(props, CFSTR("BatteryInstalled"), &installed))
        out->batteryInstalled = (int)installed;
    else
        out->batteryInstalled = out->voltageV > 0 ? 1 : 0;   /* fallback */

    CFRelease(props);
    return 0;
}
