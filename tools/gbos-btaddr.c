// gbos-btaddr: give the Duet's Bluetooth controller its public address from the VPD, if (and only if) the kernel
// left it unconfigured for want of one. Built static for the vendor partition by scripts/vendor.sh (step 7).
//
// Why: btqca compares the QCA6174's address with its NVM file's default. When they match it sets
// HCI_QUIRK_USE_BDADDR_PROPERTY, and with no local-bd-address in the device tree (upstream krane has none) the
// controller stays "unconfigured": Android's Bluetooth HAL (net_bluetooth_mgmt) only sees configured controllers,
// so Bluetooth would switch itself off. ChromeOS keeps the address in the RO VPD (bluetooth_mac0), which the kernel
// exposes under /sys/firmware/vpd/ro (CONFIG_GOOGLE_VPD). This does what BlueZ's `btmgmt public-addr` does: mgmt
// SET_PUBLIC_ADDRESS on the unconfigured index; the kernel then re-registers it as configured (net/bluetooth/mgmt.c).
//
// It prints one line about what it found and did, never the address itself (it identifies the device).
// Exit 0 in every case that needs no attention (configured, no controller), 1 if it tried and failed.
#include <errno.h>
#include <poll.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <time.h>
#include <unistd.h>

#define AF_BT 31
#define BTPROTO_HCI 1
#define HCI_DEV_NONE 0xffff
#define HCI_CHANNEL_CONTROL 3
#define MGMT_INDEX_NONE 0xffff
#define OP_READ_INDEX_LIST 0x0003
#define OP_READ_UNCONF_INDEX_LIST 0x0036
#define OP_READ_CONFIG_INFO 0x0037
#define OP_SET_PUBLIC_ADDRESS 0x0039
#define EV_CMD_COMPLETE 0x0001
#define EV_CMD_STATUS 0x0002
#define OPTION_PUBLIC_ADDRESS 0x00000002

struct sockaddr_hci { unsigned short family, dev, channel; };

static int sk = -1;

static unsigned le16(const uint8_t *p) { return p[0] | p[1] << 8; }
static unsigned long le32(const uint8_t *p) { return le16(p) | (unsigned long)le16(p + 2) << 16; }

// Send a mgmt command and wait for its Command Complete / Command Status. Returns the status (0 = success) and
// copies the return parameters into rp (up to *rplen bytes; *rplen becomes the number copied), or -1 on error.
static int mgmt(unsigned op, unsigned index, const void *param, unsigned plen, uint8_t *rp, unsigned *rplen) {
  uint8_t buf[512];
  buf[0] = op; buf[1] = op >> 8; buf[2] = index; buf[3] = index >> 8; buf[4] = plen; buf[5] = plen >> 8;
  if (plen) memcpy(buf + 6, param, plen);
  if (write(sk, buf, 6 + plen) != (ssize_t)(6 + plen)) return -1;
  for (int tries = 0; tries < 50; tries++) {           // other events (index added/removed) can come first
    struct pollfd p = { .fd = sk, .events = POLLIN };
    if (poll(&p, 1, 2000) <= 0) return -1;
    ssize_t n = read(sk, buf, sizeof buf);
    if (n < 6) return -1;
    unsigned ev = le16(buf), len = le16(buf + 4);
    if ((ev != EV_CMD_COMPLETE && ev != EV_CMD_STATUS) || len < 3 || n < 6 + 3 || le16(buf + 6) != op) continue;
    unsigned have = (unsigned)n - 9, want = rplen ? *rplen : 0;
    if (rp && rplen) { *rplen = have < want ? have : want; memcpy(rp, buf + 9, *rplen); }
    return buf[8];
  }
  return -1;
}

// The lowest controller index in the given list (READ_INDEX_LIST or READ_UNCONF_INDEX_LIST), or -1 if it's empty.
// Normally hci0; a controller re-probed while something still held the old one would come back as hci1 (gbos-bt).
static int listed(unsigned op) {
  uint8_t rp[2 + 2 * 16]; unsigned n = sizeof rp; int lowest = -1;
  if (mgmt(op, MGMT_INDEX_NONE, NULL, 0, rp, &n) != 0 || n < 2) return -1;
  for (unsigned i = 0, c = le16(rp); i < c && 2 + 2 * i + 1 < n; i++) {
    int idx = le16(rp + 2 + 2 * i);
    if (lowest < 0 || idx < lowest) lowest = idx;
  }
  return lowest;
}

static int hexval(int c) {
  if (c >= '0' && c <= '9') return c - '0';
  if (c >= 'a' && c <= 'f') return c - 'a' + 10;
  if (c >= 'A' && c <= 'F') return c - 'A' + 10;
  return -1;
}

// Read a VPD MAC ("aa:bb:cc:dd:ee:ff", "aabbccddeeff" or with '-') into bdaddr order (least significant byte first).
static int vpd_addr(const char *key, uint8_t out[6]) {
  char path[96], s[64] = { 0 }, hex[13]; int k = 0;
  snprintf(path, sizeof path, "/sys/firmware/vpd/ro/%s", key);
  FILE *f = fopen(path, "r");
  if (!f) return -1;
  size_t n = fread(s, 1, sizeof s - 1, f); fclose(f); s[n] = 0;
  for (char *c = s; *c && k < 13; c++) {
    if (*c == ':' || *c == '-' || *c == '\n' || *c == ' ') continue;
    if (hexval(*c) < 0) return -1;
    hex[k++] = *c;
  }
  if (k != 12) return -1;
  int zero = 1, ones = 1;
  for (int i = 0; i < 6; i++) {
    int b = hexval(hex[2 * i]) << 4 | hexval(hex[2 * i + 1]);
    out[5 - i] = b; zero &= b == 0; ones &= b == 0xff;
  }
  return zero || ones ? -1 : 0;
}

int main(int argc, char **argv) {
  int wait_s = argc > 1 ? atoi(argv[1]) : 40;
  sk = socket(AF_BT, SOCK_RAW | SOCK_CLOEXEC, BTPROTO_HCI);
  if (sk < 0) { printf("no Bluetooth in the kernel (socket: %s)\n", strerror(errno)); return 0; }
  struct sockaddr_hci a = { AF_BT, HCI_DEV_NONE, HCI_CHANNEL_CONTROL };
  if (bind(sk, (struct sockaddr *)&a, sizeof a) < 0) { printf("mgmt socket: %s\n", strerror(errno)); return 1; }

  // A controller is listed once its first power-on (hci_uart's QCA setup: rampatch and NVM download, then the
  // core's init) has succeeded: wait for one to show up in one of the two lists. (Until then it is in neither.)
  int conf = -1, unconf = -1, t;
  for (t = 0; t <= wait_s; t++) {
    if ((conf = listed(OP_READ_INDEX_LIST)) >= 0 || (unconf = listed(OP_READ_UNCONF_INDEX_LIST)) >= 0) break;
    sleep(1);
  }
  // Android's Bluetooth HAL asks for hci0 and takes the lowest higher index when hci0 isn't listed (AOSP
  // net_bluetooth_mgmt.cpp; boot 12: "hci interface 1 found"). Note another index: it means the old hci0 was still
  // there when the re-probe registered the new one.
  const char *note = (conf > 0 || unconf > 0) ? " (not hci0: the HAL takes it if hci0 is gone)" : "";
  if (conf >= 0) { printf("hci%d configured after %d s: nothing to do%s\n", conf, t, note); return 0; }
  if (unconf < 0) { printf("no controller after %d s\n", wait_s); return 0; }

  uint8_t ci[10]; unsigned n = sizeof ci;
  int st = mgmt(OP_READ_CONFIG_INFO, unconf, NULL, 0, ci, &n);
  if (st != 0 || n < 10) { printf("hci%d unconfigured; read config info failed (%d)%s\n", unconf, st, note); return 1; }
  unsigned long supported = le32(ci + 2), missing = le32(ci + 6);
  if (!(missing & OPTION_PUBLIC_ADDRESS)) {
    printf("hci%d unconfigured, missing options 0x%lx (not the address): left alone%s\n", unconf, missing, note); return 1;
  }
  if (!(supported & OPTION_PUBLIC_ADDRESS)) { printf("hci%d needs an address but can't take one%s\n", unconf, note); return 1; }
  uint8_t bd[6]; const char *key = "bluetooth_mac0";
  if (vpd_addr(key, bd) < 0) { key = "bluetooth_mac"; if (vpd_addr(key, bd) < 0) {
    printf("hci%d needs an address; no usable bluetooth_mac0 in /sys/firmware/vpd/ro%s\n", unconf, note); return 1; } }
  uint8_t rp[4]; n = sizeof rp;
  st = mgmt(OP_SET_PUBLIC_ADDRESS, unconf, bd, 6, rp, &n);
  if (st != 0) { printf("hci%d needed an address; setting it from the VPD (%s) failed, status %d%s\n", unconf, key, st, note); return 1; }
  printf("hci%d needed an address: set from the VPD (%s), missing options now 0x%lx%s\n", unconf, key, n >= 4 ? le32(rp) : 0xffUL, note);
  return 0;
}
