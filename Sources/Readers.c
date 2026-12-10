#include "Readers.h"
#include <IOKit/IOKitLib.h>
#include <mach/mach.h>
#include <math.h>
#include <stdlib.h>
#include <string.h>
typedef struct {
  uint32_t key;
  struct {
    uint8_t major, minor, build, reserved;
    uint16_t release;
  } version;
  struct {
    uint16_t version, length;
    uint32_t cpu, gpu, mem;
  } limits;
  struct {
    uint32_t size, type;
    uint8_t attr;
  } info;
  uint8_t result, status, operation;
  uint32_t index;
  uint8_t bytes[32];
} Packet;
_Static_assert(sizeof(Packet) == 80, "SMC packet ABI");
static io_connect_t connection;
static uint32_t keys[2048];
static int count;
static int call(Packet *in, Packet *out) {
  size_t n = sizeof(*out);
  return connection &&
         IOConnectCallStructMethod(connection, 2, in, sizeof(*in), out, &n) ==
             KERN_SUCCESS &&
         n == sizeof(*out) && !out->result;
}
static void connect_smc(void) {
  if (connection)
    return;
  io_service_t service = IOServiceGetMatchingService(
      kIOMainPortDefault, IOServiceMatching("AppleSMC"));
  if (service) {
    IOServiceOpen(service, mach_task_self(), 0, &connection);
    IOObjectRelease(service);
  }
}
double mmm_smc(uint32_t key) {
  connect_smc();
  Packet in = {.key = key, .operation = 9}, out = {0};
  if (!call(&in, &out) || !out.info.size || out.info.size > 32)
    return NAN;
  uint32_t type = out.info.type;
  in.info.size = out.info.size;
  in.operation = 5;
  if (!call(&in, &out))
    return NAN;
  uint8_t *b = out.bytes;
  if (type == 'flt ' && in.info.size == 4) {
    float f;
    memcpy(&f, b, 4);
    return f;
  }
  if (type == 'sp78')
    return (int16_t)((b[0] << 8) | b[1]) / 256.0;
  if (type == 'fpe2')
    return ((b[0] << 8) | b[1]) / 4.0;
  if (type == 'ui8 ')
    return b[0];
  if (type == 'ui32')
    return ((uint32_t)b[0] << 24) | ((uint32_t)b[1] << 16) | (b[2] << 8) | b[3];
  return NAN;
}
int mmm_sensor_count(void) {
  static int initialized;
  if (initialized)
    return count;
  double total = mmm_smc('#KEY');
  if (!isfinite(total) || total < 1 || total > 65536)
    return 0;
  initialized = 1;
  for (uint32_t i = 0; i < (uint32_t)total && count < 2048; i++) {
    Packet in = {.index = i, .operation = 8}, out = {0};
    if (call(&in, &out) && (out.key >> 24) == 'T') {
      Packet meta = {.key = out.key, .operation = 9}, info = {0};
      if (call(&meta, &info) &&
          (info.info.type == 'flt ' || info.info.type == 'sp78'))
        keys[count++] = out.key;
    }
  }
  return count;
}
uint32_t mmm_sensor_key(int i) { return i >= 0 && i < count ? keys[i] : 0; }
double mmm_cpu(void) {
  static host_cpu_load_info_data_t prev;
  static int ready;
  host_cpu_load_info_data_t now;
  mach_msg_type_number_t n = HOST_CPU_LOAD_INFO_COUNT;
  mach_port_t host = mach_host_self();
  kern_return_t result =
      host_statistics(host, HOST_CPU_LOAD_INFO, (host_info_t)&now, &n);
  mach_port_deallocate(mach_task_self(), host);
  if (result != KERN_SUCCESS)
    return NAN;
  uint64_t total = 0;
  uint32_t idle =
      now.cpu_ticks[CPU_STATE_IDLE] - prev.cpu_ticks[CPU_STATE_IDLE];
  for (int i = 0; i < CPU_STATE_MAX; i++)
    total += (uint32_t)(now.cpu_ticks[i] - prev.cpu_ticks[i]);
  prev = now;
  if (!ready) {
    ready = 1;
    return NAN;
  }
  return total ? 100.0 * (total - idle) / total : NAN;
}
double mmm_memory(void) {
  vm_statistics64_data_t vm;
  mach_msg_type_number_t n = HOST_VM_INFO64_COUNT;
  mach_port_t host = mach_host_self();
  vm_size_t page = 0;
  int ok = host_page_size(host, &page) == KERN_SUCCESS &&
           host_statistics64(host, HOST_VM_INFO64, (host_info64_t)&vm, &n) ==
               KERN_SUCCESS;
  mach_port_deallocate(mach_task_self(), host);
  return ok ? ((double)vm.internal_page_count - vm.purgeable_count +
               vm.wire_count + vm.compressor_page_count) *
                  page
            : NAN;
}

#include <dlfcn.h>
// Runtime lookup keeps unsupported HID implementations optional on older
// releases.
CFDictionaryRef mmm_hid_temperatures(void) {
  typedef CFTypeRef (*Create)(CFAllocatorRef);
  typedef CFArrayRef (*Services)(CFTypeRef);
  typedef CFTypeRef (*Property)(CFTypeRef, CFStringRef);
  typedef CFTypeRef (*Event)(CFTypeRef, int64_t, int32_t, int64_t);
  typedef double (*Value)(CFTypeRef, uint32_t);
  static CFTypeRef client;
  static Services services;
  static Property property;
  static Event event;
  static Value value;
  static int attempted;
  CFMutableDictionaryRef readings =
      CFDictionaryCreateMutable(NULL, 0, &kCFTypeDictionaryKeyCallBacks,
                                &kCFTypeDictionaryValueCallBacks);
  if (!attempted) {
    attempted = 1;
    Create create =
        (Create)dlsym(RTLD_DEFAULT, "IOHIDEventSystemClientCreateSimpleClient");
    services =
        (Services)dlsym(RTLD_DEFAULT, "IOHIDEventSystemClientCopyServices");
    property = (Property)dlsym(RTLD_DEFAULT, "IOHIDServiceClientCopyProperty");
    event = (Event)dlsym(RTLD_DEFAULT, "IOHIDServiceClientCopyEvent");
    value = (Value)dlsym(RTLD_DEFAULT, "IOHIDEventGetFloatValue");
    if (create && services && property && event && value)
      client = create(kCFAllocatorDefault);
    typedef void (*Match)(CFTypeRef, CFDictionaryRef);
    Match match =
        (Match)dlsym(RTLD_DEFAULT, "IOHIDEventSystemClientSetMatching");
    if (client && match) {
      int page = 0xff00, usage = 5;
      CFNumberRef a = CFNumberCreate(NULL, kCFNumberIntType, &page),
                  b = CFNumberCreate(NULL, kCFNumberIntType, &usage);
      const void *keys[] = {CFSTR("PrimaryUsagePage"), CFSTR("PrimaryUsage")},
                 *values[] = {a, b};
      CFDictionaryRef filter = CFDictionaryCreate(
          NULL, keys, values, 2, &kCFTypeDictionaryKeyCallBacks,
          &kCFTypeDictionaryValueCallBacks);
      match(client, filter);
      CFRelease(filter);
      CFRelease(a);
      CFRelease(b);
    }
  }
  if (!client)
    return readings;
  CFArrayRef all = services(client);
  if (!all)
    return readings;
  for (CFIndex i = 0; i < CFArrayGetCount(all); i++) {
    CFTypeRef service = CFArrayGetValueAtIndex(all, i);
    CFTypeRef page = property(service, CFSTR("PrimaryUsagePage")),
              usage = property(service, CFSTR("PrimaryUsage"));
    int p = 0, u = 0;
    if (page && CFGetTypeID(page) == CFNumberGetTypeID())
      CFNumberGetValue(page, kCFNumberIntType, &p);
    if (usage && CFGetTypeID(usage) == CFNumberGetTypeID())
      CFNumberGetValue(usage, kCFNumberIntType, &u);
    if (page)
      CFRelease(page);
    if (usage)
      CFRelease(usage);
    if (p != 0xff00 || u != 5)
      continue;
    CFTypeRef e = event(service, 15, 0, 0);
    if (!e)
      continue;
    double temp = value(e, 15 << 16);
    CFRelease(e);
    CFTypeRef name = property(service, CFSTR("Product"));
    if (name && CFGetTypeID(name) == CFStringGetTypeID() && isfinite(temp) &&
        temp > 0 && temp < 150) {
      CFNumberRef n = CFNumberCreate(NULL, kCFNumberDoubleType, &temp);
      CFDictionarySetValue(readings, name, n);
      CFRelease(n);
    }
    if (name)
      CFRelease(name);
  }
  CFRelease(all);
  return readings;
}

#include <libproc.h>
#include <sys/proc_info.h>
#include <sys/sysctl.h>

double mmm_swap_used(void) {
  struct xsw_usage usage = {0};
  size_t size = sizeof(usage);
  return sysctlbyname("vm.swapusage", &usage, &size, NULL, 0) == 0
             ? (double)usage.xsu_used
             : NAN;
}

double mmm_memory_cached(void) {
  vm_statistics64_data_t vm;
  mach_msg_type_number_t count = HOST_VM_INFO64_COUNT;
  mach_port_t host = mach_host_self();
  vm_size_t page = 0;
  int ok = host_page_size(host, &page) == KERN_SUCCESS &&
           host_statistics64(host, HOST_VM_INFO64, (host_info_t)&vm, &count) ==
               KERN_SUCCESS;
  mach_port_deallocate(mach_task_self(), host);
  return ok ? ((double)vm.external_page_count + vm.purgeable_count) * page
            : NAN;
}

CFArrayRef mmm_processes(void) {
  CFMutableArrayRef rows =
      CFArrayCreateMutable(NULL, 0, &kCFTypeArrayCallBacks);
  int size = proc_listpids(PROC_ALL_PIDS, 0, NULL, 0);
  if (size <= 0 || size > 1024 * 1024)
    return rows;
  size += 256 * sizeof(pid_t);
  pid_t *pids = calloc(1, size);
  if (!pids)
    return rows;
  int bytes = proc_listpids(PROC_ALL_PIDS, 0, pids, size);
  int count = bytes > 0 && bytes <= size ? bytes / (int)sizeof(pid_t) : 0;
  for (int i = 0; i < count; i++) {
    pid_t pid = pids[i];
    struct proc_taskallinfo info = {0};
    if (pid <= 0 || proc_pidinfo(pid, PROC_PIDTASKALLINFO, 0, &info,
                                 sizeof(info)) != sizeof(info))
      continue;
    char name[PROC_PIDPATHINFO_MAXSIZE] = {0};
    if (proc_pidpath(pid, name, sizeof(name)) <= 0)
      proc_name(pid, name, sizeof(name));
    CFStringRef label =
        CFStringCreateWithCString(NULL, name, kCFStringEncodingUTF8);
    if (!label)
      continue;
    int64_t values[] = {
        pid, info.ptinfo.pti_resident_size,
        info.ptinfo.pti_total_user + info.ptinfo.pti_total_system,
        info.pbsd.pbi_start_tvsec * 1000000 + info.pbsd.pbi_start_tvusec};
    CFTypeRef fields[5] = {label};
    for (int j = 0; j < 4; j++)
      fields[j + 1] = CFNumberCreate(NULL, kCFNumberSInt64Type, &values[j]);
    CFArrayRef row = CFArrayCreate(NULL, fields, 5, &kCFTypeArrayCallBacks);
    CFArrayAppendValue(rows, row);
    CFRelease(row);
    for (int j = 0; j < 5; j++)
      CFRelease(fields[j]);
  }
  free(pids);
  return rows;
}
