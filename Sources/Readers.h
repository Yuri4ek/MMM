#include <stdint.h>
// Temperature keys are enumerated once. All controller operations are
// read-only.
int mmm_sensor_count(void);
uint32_t mmm_sensor_key(int index);
double mmm_smc(uint32_t key);
double mmm_cpu(void);
double mmm_memory(void);
#include <CoreFoundation/CoreFoundation.h>
CFDictionaryRef mmm_hid_temperatures(void) CF_RETURNS_RETAINED;
double mmm_swap_used(void);
double mmm_memory_cached(void);
CFArrayRef mmm_processes(void) CF_RETURNS_RETAINED;
