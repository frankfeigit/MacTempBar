/* smc.c — AppleSMC reads via IOConnectCallStructMethod. Read-only.
 *
 * Global state: one io_connect_t. Only call from Sampler's serial context.
 */
#include "CSensors.h"

#include <string.h>

#include <IOKit/IOKitLib.h>

/* Struct layout is fixed by AGENTS.md; must match the kernel's SMCParam. */
typedef struct { char major, minor, build, reserved[1]; uint16_t release; } SMCVers;
typedef struct { uint16_t version; uint16_t length; uint32_t cpuPLimit; uint32_t gpuPLimit; uint32_t memPLimit; } SMCPLimit;
typedef struct { uint32_t dataSize; uint32_t dataType; char dataAttributes; } SMCKeyInfo;
typedef struct {
    uint32_t   key;
    SMCVers    vers;
    SMCPLimit  pLimitData;
    SMCKeyInfo keyInfo;
    char       result;
    char       status;
    char       data8;
    uint32_t   data32;
    uint8_t    bytes[32];
} SMCParam;
_Static_assert(sizeof(SMCParam) == 80, "SMCParam must be 80 bytes");

/* data8 command codes */
enum {
    kSMCReadKeyInfo     = 9,
    kSMCReadBytes       = 5,
    kSMCGetKeyFromIndex = 8,
};

static io_connect_t gConn = 0;
/* Reference count: every successful csmc_open() adds one, every csmc_close()
 * drops one; the kernel connection closes only when the count reaches 0, so
 * one client's deinit cannot cut off the others. */
static int gOpenCount = 0;

static uint32_t fourcc(const char *c)
{
    return ((uint32_t)(uint8_t)c[0] << 24) | ((uint32_t)(uint8_t)c[1] << 16) |
           ((uint32_t)(uint8_t)c[2] << 8)  |  (uint32_t)(uint8_t)c[3];
}

static void fourcc_to_str(uint32_t v, char out[5])
{
    out[0] = (char)((v >> 24) & 0xFF);
    out[1] = (char)((v >> 16) & 0xFF);
    out[2] = (char)((v >> 8) & 0xFF);
    out[3] = (char)(v & 0xFF);
    out[4] = '\0';
}

/* Low-level call on selector 2; returns 0 when the kernel call succeeded. */
static int smc_call(const SMCParam *in, SMCParam *out)
{
    if (gConn == 0) return -1;
    size_t outSize = sizeof(SMCParam);
    kern_return_t kr = IOConnectCallStructMethod(gConn, 2, in, sizeof(SMCParam), out, &outSize);
    return (kr == KERN_SUCCESS) ? 0 : -2;
}

/* One command round-trip. Returns 0 ok, -3 when the SMC rejected it. */
static int smc_command(SMCParam *in, SMCParam *out)
{
    if (smc_call(in, out) != 0) return -2;
    if (out->result != 0) return -3;   /* e.g. key does not exist */
    return 0;
}

/* Open AppleSMC; prefer the AppleSMCKeysEndpoint entry when present. */
static io_service_t find_smc_service(void)
{
    CFMutableDictionaryRef matching = IOServiceMatching("AppleSMC");
    if (!matching) return IO_OBJECT_NULL;

    io_iterator_t it = IO_OBJECT_NULL;
    if (IOServiceGetMatchingServices(kIOMainPortDefault, matching, &it) != KERN_SUCCESS) {
        CFRelease(matching);   /* not consumed on failure */
        return IO_OBJECT_NULL;
    }

    io_service_t first = IO_OBJECT_NULL, chosen = IO_OBJECT_NULL;
    io_service_t svc;
    while ((svc = IOIteratorNext(it)) != IO_OBJECT_NULL) {
        if (first == IO_OBJECT_NULL) first = svc;
        char name[128] = {0};
        if (IORegistryEntryGetName(svc, name) == KERN_SUCCESS &&
            strcmp(name, "AppleSMCKeysEndpoint") == 0) {
            chosen = svc;
            if (first != svc) IOObjectRelease(first);
            break;
        }
    }
    if (chosen == IO_OBJECT_NULL) chosen = first;
    IOObjectRelease(it);
    return chosen;
}

/* Cached key info (perf): dataSize + dataType per key, so a steady-state
 * read is ONE round-trip instead of two. Key types never change at runtime;
 * the cache is cleared when the last client closes. Slot key 0 = empty
 * (no real SMC key is "\0\0\0\0"). */
typedef struct { uint32_t key; uint32_t dataSize; uint32_t dataType; } SMCCachedKey;
#define SMC_CACHE_SLOTS 1024
static SMCCachedKey gCache[SMC_CACHE_SLOTS];
static int gCacheUsed = 0;

static void cache_clear(void)
{
    memset(gCache, 0, sizeof(gCache));
    gCacheUsed = 0;
}

static SMCCachedKey *cache_find(uint32_t key)
{
    uint32_t slot = (key >> 3) % SMC_CACHE_SLOTS;
    for (int i = 0; i < SMC_CACHE_SLOTS; i++) {
        SMCCachedKey *e = &gCache[slot];
        if (e->key == key) return e;
        if (e->key == 0) return NULL;
        slot = (slot + 1) % SMC_CACHE_SLOTS;
    }
    return NULL;
}

static SMCCachedKey *cache_insert(uint32_t key)
{
    if (gCacheUsed >= SMC_CACHE_SLOTS) return NULL;   /* full: read uncached */
    uint32_t slot = (key >> 3) % SMC_CACHE_SLOTS;
    for (int i = 0; i < SMC_CACHE_SLOTS; i++) {
        SMCCachedKey *e = &gCache[slot];
        if (e->key == key) return e;
        if (e->key == 0) { e->key = key; gCacheUsed++; return e; }
        slot = (slot + 1) % SMC_CACHE_SLOTS;
    }
    return NULL;
}

int csmc_open(void)
{
    if (gOpenCount > 0) {   /* already open: just take another reference */
        gOpenCount++;
        return 0;
    }

    io_service_t svc = find_smc_service();
    if (svc == IO_OBJECT_NULL) return -1;

    kern_return_t kr = IOServiceOpen(svc, mach_task_self(), 0, &gConn);
    IOObjectRelease(svc);
    if (kr != KERN_SUCCESS) return -1;
    gOpenCount = 1;
    return 0;
}

void csmc_close(void)
{
    if (gOpenCount == 0) return;
    gOpenCount--;
    if (gOpenCount == 0) {
        IOServiceClose(gConn);
        gConn = 0;
        cache_clear();
    }
}

int csmc_read(const char *key, CSMCValue *out)
{
    if (!key || strlen(key) != 4 || !out) return -1;
    uint32_t k = fourcc(key);

    /* Key info (size + type): cached after the first read. */
    uint32_t dataSize, dataType;
    SMCCachedKey *cached = cache_find(k);
    if (cached) {
        dataSize = cached->dataSize;
        dataType = cached->dataType;
    } else {
        SMCParam in, info;
        memset(&in, 0, sizeof(in));
        in.key = k;
        in.data8 = kSMCReadKeyInfo;
        if (smc_command(&in, &info) != 0) return -3;
        dataSize = info.keyInfo.dataSize;
        dataType = info.keyInfo.dataType;
        SMCCachedKey *slot = cache_insert(k);
        if (slot) { slot->dataSize = dataSize; slot->dataType = dataType; }
    }

    /* Read the value; keyInfo.dataSize must be set before this call. */
    SMCParam in, reply;
    memset(&in, 0, sizeof(in));
    in.key = k;
    in.keyInfo.dataSize = dataSize;
    in.data8 = kSMCReadBytes;
    if (smc_command(&in, &reply) != 0) return -3;

    memset(out, 0, sizeof(*out));
    memcpy(out->key, key, 4);
    fourcc_to_str(dataType, out->type);
    uint32_t n = dataSize;
    if (n > 32) n = 32;
    out->size = n;
    memcpy(out->bytes, reply.bytes, n);
    return 0;
}

int csmc_key_count(uint32_t *out)
{
    CSMCValue v;
    if (csmc_read("#KEY", &v) != 0) return -3;
    if (v.size < 4) return -4;
    /* ui32, big endian */
    *out = ((uint32_t)v.bytes[0] << 24) | ((uint32_t)v.bytes[1] << 16) |
           ((uint32_t)v.bytes[2] << 8) | (uint32_t)v.bytes[3];
    return 0;
}

int csmc_key_at_index(uint32_t index, char out[5])
{
    SMCParam in, reply;
    memset(&in, 0, sizeof(in));
    in.data32 = index;
    in.data8 = kSMCGetKeyFromIndex;
    if (smc_command(&in, &reply) != 0) return -3;
    fourcc_to_str(reply.key, out);
    return 0;
}
