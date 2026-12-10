// gbos-charge: the Duet's charge limit. Googlebook's "Charge limit" setting (Settings › Battery, "charging
// optimization") reaches the hardware through com.android.desktop.power.IDesktopPowerChargeControl/default; this
// is that service for the Duet, plus a command-line tool to drive and test the same EC commands by hand.
//
// Why: the framework (desktop-services.jar, DesktopChargingOptimizationController) looks the service up with
// ServiceManager.getService on every change, and logs "IDesktopPowerChargeControl HAL not available" when there's
// none (the Duet, boot 17: the limit was switched on and the battery went on charging past 80%). mica's own
// service (charge-control-hal.qcom, Rust) can't be reused: it writes Qualcomm-only sysfs files
// (/sys/class/qcom-battery/charge_control_en, a power supply named "battery") and converts levels through
// another mica service (IDesktopHealth). The Duet's charger is run by its ChromeOS EC, which has a "battery
// sustainer": EC_CMD_CHARGE_CONTROL version 2 holds the battery between a lower and an upper level (the EC
// reports versions 1 and 2). The kernel's cros_charge-control driver uses the same command but needs ACPI.
//
// What the framework sends (AIDL, version 1, one method):
//   setChargingStrategy(ChargingStrategy)   ChargingStrategy is a union:
//     tag 0 sustainParams: SustainParams { int lowerPercent; int upperPercent; }  -> EC sustainer lower/upper
//     tag 1 reducedRateMilliamps: int                                              -> logged; the Duet's EC has
//                                                                                     no charge-current command
//   It logs "Enabling charge limit with lower bound 80 and upper bound 80" (a fixed string) and "Disabling charge
//   limit". A level outside 1-99 is taken as "off": the EC's sustainer is turned off (lower = upper = -1).
//
// The EC's thresholds are its "display" charge level (cros_ec_commands.h), which newer ChromeOS ECs scale from the
// battery's own reading. Android on the Duet shows the battery's own reading (sbs-battery's capacity). On the Duet
// (EC RW krane_v2.0.2771, boot 17) the two match: with the battery at 89%, a limit of 89 kept it charging and 88
// made the EC idle within 25 s. So the levels go to the EC unchanged. When the battery is above the upper level the
// EC idles and the Duet runs from its battery until the level drops below the lower one, then charges again: it
// reads "Discharging" while plugged in, as on ChromeOS.
//
// Built like tools/gbos-thermal.c, without the NDK (see that file): bionic, liblog and libbinder_ndk entry points
// declared here and linked against the image's own copies. scripts/vendor.sh installs it.
//
// Command line (root; /dev/cros_ec): gbos-charge get | set LOWER UPPER | off | test-service
//   get    the EC's charge-control mode and sustainer levels
//   set    turn the sustainer on at these levels, as the service would (levels as Android shows them)
//   off    turn the sustainer off
//   test-service  run the service without VINTF stability, for a test from /data/local/tmp (the system's
//          libbinder then gives the binder system stability, which servicemanager accepts with no manifest)
// With no argument it's the service, as init starts it.
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

// ---- bionic and liblog
typedef long ssize_t;
int open(const char *path, int flags, ...);
int ioctl(int fd, int request, ...);
int close(int fd);
int pause(void);
int dprintf(int fd, const char *fmt, ...);
long strtol(const char *s, char **end, int base);
int strcmp(const char *a, const char *b);
size_t strlen(const char *s);
void *memset(void *s, int c, size_t n);
void *memcpy(void *d, const void *s, size_t n);
int *__errno(void);
int __android_log_print(int prio, const char *tag, const char *fmt, ...);
#define O_RDWR 2
#define O_CLOEXEC 02000000
#define LOG_INFO 4
#define LOG_WARN 5
#define LOG_ERROR 6
#define TAG "gbos-charge"

// ---- libbinder_ndk
typedef struct AIBinder AIBinder;
typedef struct AIBinder_Class AIBinder_Class;
typedef struct AParcel AParcel;
typedef struct AStatus AStatus;
typedef int32_t binder_status_t;
typedef int32_t binder_exception_t;
typedef uint32_t transaction_code_t;
AIBinder_Class *AIBinder_Class_define(const char *descriptor, void *(*on_create)(void *args),
                                      void (*on_destroy)(void *user),
                                      binder_status_t (*on_transact)(AIBinder *b, transaction_code_t code,
                                                                     const AParcel *in, AParcel *out));
AIBinder *AIBinder_new(const AIBinder_Class *cls, void *args);
void AIBinder_markVintfStability(AIBinder *b);
binder_exception_t AServiceManager_addService(AIBinder *b, const char *instance);
bool ABinderProcess_setThreadPoolMaxThreadCount(uint32_t n);
void ABinderProcess_joinThreadPool(void);
AStatus *AStatus_newOk(void);
void AStatus_delete(AStatus *s);
binder_status_t AParcel_writeStatusHeader(AParcel *p, const AStatus *s);
binder_status_t AParcel_writeInt32(AParcel *p, int32_t v);
binder_status_t AParcel_writeString(AParcel *p, const char *s, int32_t len);
binder_status_t AParcel_readInt32(const AParcel *p, int32_t *v);
int32_t AParcel_getDataPosition(const AParcel *p);
binder_status_t AParcel_setDataPosition(const AParcel *p, int32_t pos);
#define STATUS_OK 0
#define STATUS_BAD_VALUE (-22)
#define STATUS_UNEXPECTED_NULL (-2147483640)  // INT32_MIN + 8
#define STATUS_UNKNOWN_TRANSACTION (-74)

#define DESCRIPTOR "com.android.desktop.power.IDesktopPowerChargeControl"
#define INSTANCE DESCRIPTOR "/default"
#define VERSION 1
#define HASH "aba939fd9c5f7bbfe96770e7ff3bc7c9859a5725"  // the framework's IDesktopPowerChargeControl.HASH
enum { SET_CHARGING_STRATEGY = 1, GET_INTERFACE_HASH = 0xfffffd, GET_INTERFACE_VERSION = 0xfffffe };
enum { TAG_SUSTAIN_PARAMS = 0, TAG_REDUCED_RATE_MILLIAMPS = 1 };

// ---- ChromeOS EC (include/linux/platform_data/cros_ec_commands.h, include/uapi/linux/cros_ec_dev.h)
struct cros_ec_command { uint32_t version, command, outsize, insize, result; uint8_t data[]; };
#define CROS_EC_DEV_IOCXCMD ((int)(0xc0000000u | (sizeof(struct cros_ec_command) << 16) | (0xec << 8) | 0))
#define EC_CMD_CHARGE_CONTROL 0x0096
enum { CHARGE_CONTROL_NORMAL = 0, CHARGE_CONTROL_IDLE, CHARGE_CONTROL_DISCHARGE };
enum { EC_CHARGE_CONTROL_CMD_SET = 0, EC_CHARGE_CONTROL_CMD_GET };
struct ec_params_charge_control { uint32_t mode; uint8_t cmd, flags; int8_t lower, upper; };
struct ec_response_charge_control { uint32_t mode; int8_t lower, upper; uint8_t flags, reserved; };

static int ec_cmd(uint32_t command, uint32_t version, const void *out, uint32_t outsize, void *in,
                  uint32_t insize) {
  union { struct cros_ec_command c; uint8_t raw[sizeof(struct cros_ec_command) + 64]; } m;
  if (outsize > 64 || insize > 64) return -1000;
  memset(&m, 0, sizeof m);
  m.c.version = version; m.c.command = command; m.c.outsize = outsize; m.c.insize = insize;
  if (outsize) memcpy(m.c.data, out, outsize);
  int fd = open("/dev/cros_ec", O_RDWR | O_CLOEXEC);
  if (fd < 0) return -2000 - *__errno();
  int r = ioctl(fd, CROS_EC_DEV_IOCXCMD, &m);
  int e = *__errno();
  close(fd);
  if (r < 0) return -3000 - e;
  if (m.c.result) return (int)m.c.result;  // EC_RES_*: 1 invalid command, 3 invalid param, ...
  if (in && insize) memcpy(in, m.c.data, insize);
  return 0;
}

static int sustain(int lower, int upper) {
  struct ec_params_charge_control p = { CHARGE_CONTROL_NORMAL, EC_CHARGE_CONTROL_CMD_SET, 0, -1, -1 };
  if (lower >= 1 && upper <= 99 && lower <= upper) {
    p.lower = (int8_t)lower;
    p.upper = (int8_t)upper;
  }
  int r = ec_cmd(EC_CMD_CHARGE_CONTROL, 2, &p, sizeof p, NULL, 0);
  if (p.lower < 0)
    __android_log_print(r ? LOG_ERROR : LOG_INFO, TAG, "charge limit off: EC result %d", r);
  else
    __android_log_print(r ? LOG_ERROR : LOG_INFO, TAG, "charge limit %d-%d%%: EC result %d", p.lower, p.upper, r);
  return r;
}

// ---- the service
static binder_status_t ok(AParcel *out) {
  AStatus *st = AStatus_newOk();
  binder_status_t s = AParcel_writeStatusHeader(out, st);
  AStatus_delete(st);
  return s;
}

// libbinder_ndk has already checked the interface token. The union arrives as Java's writeTypedObject writes it:
// 1 (not null), the tag, then the member; SustainParams is a structured parcelable: 1 (not null), its size in
// bytes (this int included), lowerPercent, upperPercent, then anything a later version adds.
static binder_status_t on_transact(AIBinder *self, transaction_code_t code, const AParcel *in, AParcel *out) {
  binder_status_t s;
  int32_t present = 0, tag = -1, v = 0;
  (void)self;
  switch (code) {
    case SET_CHARGING_STRATEGY:
      if ((s = AParcel_readInt32(in, &present))) return s;
      if (!present) return STATUS_UNEXPECTED_NULL;
      if ((s = AParcel_readInt32(in, &tag))) return s;
      if (tag == TAG_SUSTAIN_PARAMS) {
        int32_t start, size = 0, lower = -1, upper = -1;
        if ((s = AParcel_readInt32(in, &present))) return s;
        if (!present) return STATUS_UNEXPECTED_NULL;
        start = AParcel_getDataPosition(in);
        if ((s = AParcel_readInt32(in, &size))) return s;
        if (size < 4) return STATUS_BAD_VALUE;
        if (size >= 8 && (s = AParcel_readInt32(in, &lower))) return s;
        if (size >= 12 && (s = AParcel_readInt32(in, &upper))) return s;
        if ((s = AParcel_setDataPosition(in, start + size))) return s;
        sustain(lower, upper);
      } else if (tag == TAG_REDUCED_RATE_MILLIAMPS) {
        if ((s = AParcel_readInt32(in, &v))) return s;
        __android_log_print(LOG_WARN, TAG, "reduced charging rate %d mA asked: the Duet's EC can't, ignored", v);
      } else {
        __android_log_print(LOG_WARN, TAG, "unknown charging strategy %d, ignored", tag);
      }
      return ok(out);  // the framework only logs a failure; the EC's result is in the log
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

// A failure is logged once and then waited out, not returned: init would restart the service, and five quick exits
// make init report a crashing process, which apexd answers by trying to revert updated APEXes (boot 17's tunnel).
static int stay(void) {
  for (;;) pause();
}

static int serve(bool vintf) {
  AIBinder_Class *cls = AIBinder_Class_define(DESCRIPTOR, on_create, on_destroy, on_transact);
  AIBinder *b = cls ? AIBinder_new(cls, NULL) : NULL;
  if (!b) {
    __android_log_print(LOG_ERROR, TAG, "can't create the binder");
    return stay();
  }
  if (vintf) AIBinder_markVintfStability(b);  // the framework (system partition) calls it from /vendor
  ABinderProcess_setThreadPoolMaxThreadCount(0);
  binder_exception_t e = AServiceManager_addService(b, INSTANCE);
  if (e) {
    __android_log_print(LOG_ERROR, TAG, "addService(%s) failed: exception %d", INSTANCE, e);
    return stay();
  }
  __android_log_print(LOG_INFO, TAG, "%s registered", INSTANCE);
  ABinderProcess_joinThreadPool();
  __android_log_print(LOG_ERROR, TAG, "binder thread pool ended");
  return stay();
}

static int gbos_main(int argc, char **argv, char **envp) {
  (void)envp;
  if (argc < 2) return serve(true);
  const char *c = argv[1];
  if (!strcmp(c, "test-service")) return serve(false);
  if (!strcmp(c, "get")) {
    struct ec_params_charge_control p = { 0, EC_CHARGE_CONTROL_CMD_GET, 0, 0, 0 };
    struct ec_response_charge_control r;
    memset(&r, 0, sizeof r);
    int e = ec_cmd(EC_CMD_CHARGE_CONTROL, 2, &p, sizeof p, &r, sizeof r);
    if (e) { dprintf(2, "EC_CMD_CHARGE_CONTROL get: result %d\n", e); return 1; }
    dprintf(1, "mode %u (0 normal, 1 idle, 2 discharge), sustainer %d-%d\n", r.mode, r.lower, r.upper);
    return 0;
  }
  if (!strcmp(c, "set") && argc == 4)
    return sustain((int)strtol(argv[2], NULL, 10), (int)strtol(argv[3], NULL, 10)) ? 1 : 0;
  if (!strcmp(c, "off")) return sustain(-1, -1) ? 1 : 0;
  dprintf(2, "usage: gbos-charge [get | set LOWER UPPER | off | test-service]\n");
  return 2;
}

// ---- entry point: as tools/gbos-thermal.c (bionic's __libc_init runs gbos_main; no structors).
struct structors { void (**preinit_array)(void); void (**init_array)(void); void (**fini_array)(void); void *spare[5]; };
__attribute__((noreturn)) void __libc_init(void *raw_args, void (*onexit)(void), int (*slingshot)(int, char **, char **),
                                           const struct structors *s);
__attribute__((used, visibility("hidden"))) void gbos_start_main(void *raw_args) {
  static const struct structors none;
  __libc_init(raw_args, NULL, gbos_main, &none);
}
__asm__(".text\n.global _start\n.type _start, %function\n_start:\n"
        "  mov x29, #0\n  mov x30, #0\n  mov x0, sp\n  b gbos_start_main\n.size _start, .-_start\n");
