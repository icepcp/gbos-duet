// gbos-thermal: the Duet's thermal HAL, android.hardware.thermal.IThermal/default (AIDL, version 3).
// Installed by scripts/vendor.sh (step 9c) as /vendor/bin/hw/android.hardware.thermal-service.example, the name
// the vendor's file_contexts already labels hal_thermal_default_exec, in place of the emulator's thermal APEX.
//
// Why: the emulator's example HAL reports no sensors at all, so Android has no temperatures. Diagnostics' CPU
// temperature (HardwarePropertiesManager.getDeviceTemperatures(CPU, CURRENT), which system_server answers with
// IThermal.getTemperaturesWithType(CPU)) stays empty. mica's own HAL (thermal-service.pixel) uses ARMv8.1
// atomics the Duet's Cortex-A53/A73 don't have, and the kukui vendor ships no thermal service.
//
// What: every /sys/class/thermal/thermal_zone*, as a Temperature named after the zone's type, read when asked.
//   type contains "cpu" -> CPU; "gpu" -> GPU; it names a power supply of type Battery (or contains "battery")
//   -> BATTERY; contains "skin" -> SKIN; anything else -> UNKNOWN (the Duet's tboard1/tboard2 board sensors).
// Every throttling status is NONE, and there are no thresholds and no cooling devices. Android only reads a
// thermal HAL, but a status above NONE makes it ask apps to slow down, and SHUTDOWN powers the device off. The
// kernel's own thermal governor (cpu-thermal's trip points) throttles and shuts down when it has to. Callbacks
// are accepted and never called: no status ever changes.
//
// Built without the NDK: this host can't download it. Nothing comes from a header; every function below is a
// stable C entry point of bionic, liblog or libbinder_ndk (an LLNDK library), declared here, and linked against
// the image's own copies (scripts/vendor.sh). The wire format is what AOSP's generated NDK code writes; it was
// checked against mica's android.hardware.thermal-V3-ndk.so (transaction codes 1-12, the Temperature field order,
// and the "1" written before each element of an array).
//
// Test: `android.hardware.thermal-service.example --list [root]` prints what it would report and exits; root
// (default /sys/class) holds thermal/thermal_zoneN/{type,temp} and power_supply/NAME/type.
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

// ---- bionic and liblog
typedef long ssize_t;
int open(const char *path, int flags, ...);
ssize_t read(int fd, void *buf, size_t n);
ssize_t write(int fd, const void *buf, size_t n);
int close(int fd);
int snprintf(char *buf, size_t n, const char *fmt, ...);
long strtol(const char *s, char **end, int base);
int strcmp(const char *a, const char *b);
char *strstr(const char *haystack, const char *needle);
size_t strlen(const char *s);
int __android_log_print(int prio, const char *tag, const char *fmt, ...);
#define O_RDONLY 0
#define O_CLOEXEC 02000000
#define LOG_INFO 4
#define LOG_ERROR 6
#define TAG "gbos-thermal"

// ---- libbinder_ndk
typedef struct AIBinder AIBinder;
typedef struct AIBinder_Class AIBinder_Class;
typedef struct AParcel AParcel;
typedef struct AStatus AStatus;
typedef int32_t binder_status_t;
typedef int32_t binder_exception_t;
typedef uint32_t transaction_code_t;
typedef binder_status_t (*AParcel_writeParcelableElement)(AParcel *p, const void *data, size_t index);
AIBinder_Class *AIBinder_Class_define(const char *descriptor, void *(*on_create)(void *args),
                                      void (*on_destroy)(void *user),
                                      binder_status_t (*on_transact)(AIBinder *b, transaction_code_t code,
                                                                     const AParcel *in, AParcel *out));
AIBinder *AIBinder_new(const AIBinder_Class *cls, void *args);
void AIBinder_markVintfStability(AIBinder *b);
void AIBinder_decStrong(AIBinder *b);
binder_exception_t AServiceManager_addService(AIBinder *b, const char *instance);
bool ABinderProcess_setThreadPoolMaxThreadCount(uint32_t n);
void ABinderProcess_joinThreadPool(void);
AStatus *AStatus_newOk(void);
void AStatus_delete(AStatus *s);
binder_status_t AParcel_writeStatusHeader(AParcel *p, const AStatus *s);
binder_status_t AParcel_writeInt32(AParcel *p, int32_t v);
binder_status_t AParcel_writeFloat(AParcel *p, float v);
binder_status_t AParcel_writeString(AParcel *p, const char *s, int32_t len);
binder_status_t AParcel_writeParcelableArray(AParcel *p, const void *data, int32_t len, AParcel_writeParcelableElement w);
binder_status_t AParcel_readInt32(const AParcel *p, int32_t *v);
binder_status_t AParcel_readStrongBinder(const AParcel *p, AIBinder **b);
int32_t AParcel_getDataPosition(const AParcel *p);
binder_status_t AParcel_setDataPosition(const AParcel *p, int32_t pos);
#define STATUS_UNKNOWN_TRANSACTION (-74)  // -EBADMSG

// ---- android.hardware.thermal, version 3 (hardware/interfaces/thermal/aidl, frozen)
#define DESCRIPTOR "android.hardware.thermal.IThermal"
#define INSTANCE DESCRIPTOR "/default"
#define VERSION 3
#define HASH "4c4fc474c40b64963eb8d78b713b1095fecd72f0"  // aidl_api/.../3/.hash
enum { T_UNKNOWN = -1, T_CPU = 0, T_GPU = 1, T_BATTERY = 2, T_SKIN = 3 };
enum {  // IBinder.FIRST_CALL_TRANSACTION (1) + declaration order
  GET_COOLING_DEVICES = 1, GET_COOLING_DEVICES_WITH_TYPE, GET_TEMPERATURES, GET_TEMPERATURES_WITH_TYPE,
  GET_THRESHOLDS, GET_THRESHOLDS_WITH_TYPE, REGISTER_CB, REGISTER_CB_WITH_TYPE, UNREGISTER_CB,
  REGISTER_COOLING_CB_WITH_TYPE, UNREGISTER_COOLING_CB, FORECAST_SKIN_TEMPERATURE,
  GET_INTERFACE_HASH = 16777214, GET_INTERFACE_VERSION = 16777215,
};

#define MAX_ZONES 64
struct temp { int32_t type; char name[64]; float value; };
static const char *g_root = "/sys/class";

// One line of a sysfs file, trailing whitespace dropped. Length, or -1.
static int read_line(const char *path, char *buf, size_t n) {
  int fd = open(path, O_RDONLY | O_CLOEXEC);
  if (fd < 0) return -1;
  ssize_t r = read(fd, buf, n - 1);
  close(fd);
  if (r <= 0) return -1;
  buf[r] = 0;
  while (r > 0 && (buf[r - 1] == '\n' || buf[r - 1] == ' ')) buf[--r] = 0;
  return (int)r;
}

static int classify(const char *zone) {
  char path[256], type[32];
  if (strstr(zone, "cpu")) return T_CPU;
  if (strstr(zone, "gpu")) return T_GPU;
  // A power supply registers a thermal zone under its own name (sbs-12-000b on the Duet).
  snprintf(path, sizeof path, "%s/power_supply/%s/type", g_root, zone);
  if ((read_line(path, type, sizeof type) > 0 && !strcmp(type, "Battery")) || strstr(zone, "battery")) return T_BATTERY;
  if (strstr(zone, "skin")) return T_SKIN;
  return T_UNKNOWN;
}

// Every readable zone, now. Names are unique (Android keys temperatures by name).
static int collect(struct temp *out) {
  int n = 0;
  for (int i = 0; i < MAX_ZONES; i++) {
    char path[128], type[48], val[24], *end;
    snprintf(path, sizeof path, "%s/thermal/thermal_zone%d/type", g_root, i);
    if (read_line(path, type, sizeof type) <= 0) continue;
    snprintf(path, sizeof path, "%s/thermal/thermal_zone%d/temp", g_root, i);
    if (read_line(path, val, sizeof val) <= 0) continue;
    long mdeg = strtol(val, &end, 10);
    if (end == val) continue;
    struct temp *t = &out[n];
    t->type = classify(type);
    t->value = (float)mdeg / 1000.0f;
    snprintf(t->name, sizeof t->name, "%s", type);
    for (int j = 0; j < n; j++)
      if (!strcmp(out[j].name, t->name)) { snprintf(t->name, sizeof t->name, "%s-%d", type, i); break; }
    n++;
  }
  return n;
}

static const char *type_name(int32_t t) {
  switch (t) {
    case T_CPU: return "CPU";
    case T_GPU: return "GPU";
    case T_BATTERY: return "BATTERY";
    case T_SKIN: return "SKIN";
    default: return "UNKNOWN";
  }
}

// One element of a Temperature[]: 1 (not null), then the parcelable: its size (patched in at the end), type,
// name, value, throttlingStatus.
static binder_status_t write_temp(AParcel *p, const void *data, size_t i) {
  const struct temp *t = (const struct temp *)data + i;
  binder_status_t s;
  if ((s = AParcel_writeInt32(p, 1))) return s;
  int32_t start = AParcel_getDataPosition(p);
  if ((s = AParcel_writeInt32(p, 0)) || (s = AParcel_writeInt32(p, t->type)) ||
      (s = AParcel_writeString(p, t->name, (int32_t)strlen(t->name))) || (s = AParcel_writeFloat(p, t->value)) ||
      (s = AParcel_writeInt32(p, 0)))  // ThrottlingSeverity::NONE
    return s;
  int32_t end = AParcel_getDataPosition(p);
  if ((s = AParcel_setDataPosition(p, start)) || (s = AParcel_writeInt32(p, end - start))) return s;
  return AParcel_setDataPosition(p, end);
}

static binder_status_t ok(AParcel *out) {
  AStatus *st = AStatus_newOk();
  binder_status_t s = AParcel_writeStatusHeader(out, st);
  AStatus_delete(st);
  return s;
}

// libbinder_ndk has already checked the interface token.
static binder_status_t on_transact(AIBinder *self, transaction_code_t code, const AParcel *in, AParcel *out) {
  static struct temp all[MAX_ZONES], sel[MAX_ZONES];  // one binder thread: no locking
  binder_status_t s;
  int32_t arg = 0;
  AIBinder *cb = NULL;
  (void)self;
  switch (code) {
    case GET_COOLING_DEVICES: case GET_COOLING_DEVICES_WITH_TYPE:
    case GET_THRESHOLDS: case GET_THRESHOLDS_WITH_TYPE:  // none: empty arrays
      if ((code == GET_COOLING_DEVICES_WITH_TYPE || code == GET_THRESHOLDS_WITH_TYPE) && (s = AParcel_readInt32(in, &arg)))
        return s;
      if ((s = ok(out))) return s;
      return AParcel_writeInt32(out, 0);
    case GET_TEMPERATURES: case GET_TEMPERATURES_WITH_TYPE: {
      if (code == GET_TEMPERATURES_WITH_TYPE && (s = AParcel_readInt32(in, &arg))) return s;
      int n = collect(all), m = 0;
      for (int i = 0; i < n; i++)
        if (code == GET_TEMPERATURES || all[i].type == arg) sel[m++] = all[i];
      if ((s = ok(out))) return s;
      return AParcel_writeParcelableArray(out, sel, m, write_temp);
    }
    case REGISTER_CB: case REGISTER_CB_WITH_TYPE: case UNREGISTER_CB:
    case REGISTER_COOLING_CB_WITH_TYPE: case UNREGISTER_COOLING_CB:  // accepted; nothing ever changes
      if ((s = AParcel_readStrongBinder(in, &cb))) return s;
      if (cb) AIBinder_decStrong(cb);
      return ok(out);
    case FORECAST_SKIN_TEMPERATURE:
      // NaN, not EX_UNSUPPORTED_OPERATION: ThermalManagerService catches only RemoteException around this call,
      // so an error would reach the app asking for its thermal headroom. NaN is what it returns with no HAL.
      if ((s = AParcel_readInt32(in, &arg)) || (s = ok(out))) return s;
      return AParcel_writeFloat(out, __builtin_nanf(""));
    case GET_INTERFACE_VERSION:
      if ((s = ok(out))) return s;
      return AParcel_writeInt32(out, VERSION);
    case GET_INTERFACE_HASH:
      if ((s = ok(out))) return s;
      return AParcel_writeString(out, HASH, (int32_t)strlen(HASH));
  }
  return STATUS_UNKNOWN_TRANSACTION;
}

static void *on_create(void *args) { return args; }
static void on_destroy(void *user) { (void)user; }

static int gbos_main(int argc, char **argv, char **envp) {
  static struct temp t[MAX_ZONES];
  char buf[1024];
  int len = 0;
  (void)envp;
  bool list = argc > 1 && !strcmp(argv[1], "--list");
  if (argc > 1 + list) g_root = argv[1 + list];
  int n = collect(t);
  for (int i = 0; i < n && len < (int)sizeof buf - 1; i++) {
    int w = snprintf(buf + len, sizeof buf - len, list ? "%s %s %.1f\n" : " %s=%s(%.1f)", t[i].name,
                     type_name(t[i].type), (double)t[i].value);
    if (w < 0) break;
    len += w;
  }
  if (len > (int)sizeof buf - 1) len = sizeof buf - 1;
  buf[len] = 0;
  if (list) {
    if (len > 0 && write(1, buf, len) != len) return 1;
    return 0;
  }
  __android_log_print(LOG_INFO, TAG, "%d thermal zone(s)%s", n, n ? buf : " (none readable)");

  AIBinder_Class *cls = AIBinder_Class_define(DESCRIPTOR, on_create, on_destroy, on_transact);
  AIBinder *b = cls ? AIBinder_new(cls, NULL) : NULL;
  if (!b) {
    __android_log_print(LOG_ERROR, TAG, "can't create the binder");
    return 1;
  }
  AIBinder_markVintfStability(b);  // the framework (system partition) calls it: VINTF stability, not vendor
  ABinderProcess_setThreadPoolMaxThreadCount(0);
  binder_exception_t e = AServiceManager_addService(b, INSTANCE);
  if (e) {
    __android_log_print(LOG_ERROR, TAG, "addService(%s) failed: exception %d", INSTANCE, e);
    return 1;
  }
  ABinderProcess_joinThreadPool();
  return 1;
}

// ---- entry point (what the NDK's crtbegin_dynamic.o does): bionic's __libc_init runs main and exits with its
// result. The structors are empty: this file has no constructors or destructors.
struct structors { void (**preinit_array)(void); void (**init_array)(void); void (**fini_array)(void); void *spare[5]; };
__attribute__((noreturn)) void __libc_init(void *raw_args, void (*onexit)(void), int (*slingshot)(int, char **, char **),
                                           const struct structors *s);
__attribute__((used, visibility("hidden"))) void gbos_start_main(void *raw_args) {
  static const struct structors none;
  __libc_init(raw_args, NULL, gbos_main, &none);
}
__asm__(".text\n.global _start\n.type _start, %function\n_start:\n"
        "  mov x29, #0\n  mov x30, #0\n  mov x0, sp\n  b gbos_start_main\n.size _start, .-_start\n");
