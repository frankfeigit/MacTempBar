/* CSensors.h — the only public header of the CSensors target.
 *
 * All CoreFoundation objects are created and released inside the .c files;
 * nothing here returns a CF object to Swift. Only plain C structs and
 * fixed-size arrays cross the boundary.
 *
 * The C layer keeps global state (SMC connection, IOReport subscription).
 * It is only allowed to be called from Sampler's single serial context.
 *
 * The remaining API (chid_*, cior_*, cbat_*) is added in tasks T0.5-T0.7.
 */
#ifndef CSENSORS_H
#define CSENSORS_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/* ---------- SMC (smc.c) ---------- */

/* One SMC key value. `key` and `type` are NUL-terminated; `type` keeps the
 * trailing spaces of the 4-char type FourCC (e.g. "flt "). */
typedef struct {
    char     key[5];
    char     type[5];
    uint32_t size;
    uint8_t  bytes[32];
} CSMCValue;

/* Reference-counted: safe for several SMCClient instances to share the one
 * connection; it is really closed only by the last csmc_close(). */
int  csmc_open(void);                              /* 0 = ok, negative = failure */
void csmc_close(void);
int  csmc_read(const char *key, CSMCValue *out);   /* key: exactly 4 chars */
int  csmc_key_count(uint32_t *out);
int  csmc_key_at_index(uint32_t index, char out[5]);

/* ---------- HID thermal sensors (hid.c), Apple Silicon only ---------- */

typedef struct {
    char   name[64];
    double value;
} CHIDTemp;

/* Returns the number of sensors read, or -1 on failure.
 * 0 sensors on Intel machines is normal, not a failure. */
int chid_read_temps(CHIDTemp *out, int max);

/* ---------- IOReport energy model (ioreport.c), Apple Silicon only ---------- */

typedef struct {
    char   group[32];
    char   channel[64];
    char   unit[16];   /* raw unit label, e.g. "mJ" */
    double joules;     /* energy delta since the previous cior_sample call */
} CIOREnergy;

int  cior_open(void);   /* 0 = ok; -1 = library or symbols unavailable */
/* Returns the number of channels with a delta since the previous call.
 * The first call only establishes the baseline and returns 0. */
int  cior_sample(CIOREnergy *out, int max, double *elapsedSeconds);
void cior_close(void);

/* ---------- Battery telemetry (battery.c), laptops only ---------- */

typedef struct {
    int    hasTelemetry;        /* 1 = PowerTelemetryData present */
    double systemLoadW;         /* total system load (W) */
    double systemPowerInW;      /* adapter input (W) */
    double voltageV;
    double amperageA;           /* signed; negative = discharging */
    int    externalConnected;
    int    batteryInstalled;    /* 0 = service exists but no physical battery (Mac mini) */
} CBattery;

/* -1 = no AppleSmartBattery service (e.g. Mac mini). */
int cbat_read(CBattery *out);

#ifdef __cplusplus
}
#endif

#endif /* CSENSORS_H */
