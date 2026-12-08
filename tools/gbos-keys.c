// gbos-keys [timeout_s]: the eMMC installer's input (docs/emmc-install.md). Waits for one key press on any
// /dev/input/event* and prints one word: "up", "down", "power" (a short press), "power-long" (held 2 s), or
// "timeout". The Duet has only its volume keys and power button outside ChromeOS (no Bluetooth keyboard there); a USB
// keyboard's arrows and Enter do the same, which also drives it under QEMU. Static, ARMv8.0-clean like gbos-btaddr.
#include <errno.h>
#include <fcntl.h>
#include <linux/input.h>
#include <poll.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>

#define MAXDEV 32
#define LONG_MS 2000

static long now_ms(void) {
  struct timespec ts; clock_gettime(CLOCK_MONOTONIC, &ts);
  return ts.tv_sec * 1000L + ts.tv_nsec / 1000000L;
}

int main(int argc, char **argv) {
  long timeout_ms = argc > 1 ? atol(argv[1]) * 1000L : -1;
  struct pollfd p[MAXDEV]; int n = 0;
  // /dev/input/eventN, or /dev/eventN if busybox's mdev made the node without the subdirectory
  for (int i = 0; i < MAXDEV && n < MAXDEV; i++) {
    char path[32]; snprintf(path, sizeof path, "/dev/input/event%d", i);
    int fd = open(path, O_RDONLY | O_NONBLOCK | O_CLOEXEC);
    if (fd < 0) { snprintf(path, sizeof path, "/dev/event%d", i); fd = open(path, O_RDONLY | O_NONBLOCK | O_CLOEXEC); }
    if (fd >= 0) { p[n].fd = fd; p[n].events = POLLIN; n++; }
  }
  if (n == 0) { puts("no-input"); return 1; }
  long start = now_ms(), pressed_at = -1; int held = -1;   // the power/Enter key being held, if any
  for (;;) {
    long wait = -1;
    if (held >= 0) wait = LONG_MS - (now_ms() - pressed_at);
    else if (timeout_ms >= 0) wait = timeout_ms - (now_ms() - start);
    if (wait != -1 && wait <= 0) { puts(held >= 0 ? "power-long" : "timeout"); return 0; }
    int r = poll(p, n, (int)wait);
    if (r < 0) { if (errno == EINTR) continue; perror("poll"); return 1; }
    for (int i = 0; i < n; i++) {
      if (!(p[i].revents & POLLIN)) continue;
      struct input_event ev;
      while (read(p[i].fd, &ev, sizeof ev) == (ssize_t)sizeof ev) {
        if (ev.type != EV_KEY) continue;
        int power = ev.code == KEY_POWER || ev.code == KEY_ENTER || ev.code == KEY_KPENTER;
        if (ev.value == 1 && held < 0) {
          if (ev.code == KEY_VOLUMEUP || ev.code == KEY_UP) { puts("up"); return 0; }
          if (ev.code == KEY_VOLUMEDOWN || ev.code == KEY_DOWN) { puts("down"); return 0; }
          if (power) { held = ev.code; pressed_at = now_ms(); }
        } else if (ev.value == 0 && ev.code == held) {
          puts(now_ms() - pressed_at >= LONG_MS ? "power-long" : "power"); return 0;
        }
      }
    }
  }
}
