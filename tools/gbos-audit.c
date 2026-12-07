// gbos-audit: let the kernel pass every SELinux denial on to logd, for permissive boots on the Duet.
//
// logd registers as the audit daemon and sets the kernel's audit rate limit to 5 messages a second, with a
// backlog of 64. A permissive boot reports each distinct denial once, in bursts: Duet boot 10 lost 814 of them
// (the kernel's audit_lost counter), so its list of what SELinux would block was incomplete. This sets the rate
// limit to none and the backlog to 8192. It waits up to 30 s for logd to register first, because logd's own
// setting would replace ours. Results go to the kernel log (tag gbos-audit). gbos.rc runs it only when
// androidboot.selinux=permissive. Enforcing, a domain that keeps hitting the same denial could flood logd,
// and the limit is worth having.
//
// Usage: gbos-audit [rate limit, default 0 = none] [backlog limit, default 8192]
#include <errno.h>
#include <linux/audit.h>
#include <linux/netlink.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <unistd.h>

__attribute__((format(printf, 1, 2))) static void klog(const char *fmt, ...) {
  char m[200];
  va_list ap;
  va_start(ap, fmt);
  vsnprintf(m, sizeof m, fmt, ap);
  va_end(ap);
  FILE *k = fopen("/dev/kmsg", "w");
  if (k) { fprintf(k, "gbos-audit: %s\n", m); fclose(k); }
  printf("%s\n", m);
}

// Send one audit request and wait for its reply; for AUDIT_GET, *st gets the status.
static int request(int fd, int type, const struct audit_status *set, struct audit_status *st) {
  struct { struct nlmsghdr h; struct audit_status s; } req;
  memset(&req, 0, sizeof req);
  req.h.nlmsg_len = NLMSG_LENGTH(set ? sizeof req.s : 0);
  req.h.nlmsg_type = type;
  req.h.nlmsg_flags = NLM_F_REQUEST | NLM_F_ACK;
  req.h.nlmsg_seq = (unsigned)type;
  if (set) req.s = *set;
  struct sockaddr_nl kernel = {.nl_family = AF_NETLINK};
  if (sendto(fd, &req, req.h.nlmsg_len, 0, (struct sockaddr *)&kernel, sizeof kernel) < 0) return -errno;
  for (;;) {  // AUDIT_GET: the status, then the ack; AUDIT_SET: the ack
    union { struct nlmsghdr h; char b[1024]; } buf;
    ssize_t n = recv(fd, &buf, sizeof buf, 0);
    if (n < 0) return -errno;
    for (struct nlmsghdr *h = &buf.h; NLMSG_OK(h, (unsigned)n); h = NLMSG_NEXT(h, n)) {
      if (h->nlmsg_type == NLMSG_ERROR) {
        int e = ((struct nlmsgerr *)NLMSG_DATA(h))->error;
        if (e || type != AUDIT_GET) return e;
      } else if (h->nlmsg_type == AUDIT_GET && st) {
        memcpy(st, NLMSG_DATA(h), sizeof *st);
        return 0;
      }
    }
  }
}

int main(int argc, char **argv) {
  unsigned rate = argc > 1 ? strtoul(argv[1], NULL, 0) : 0, backlog = argc > 2 ? strtoul(argv[2], NULL, 0) : 8192;
  int fd = socket(AF_NETLINK, SOCK_RAW | SOCK_CLOEXEC, NETLINK_AUDIT);
  if (fd < 0) { klog("netlink socket failed (errno %d)", errno); return 1; }
  struct audit_status st;
  int i, e = 0;
  for (i = 0; i < 30; i++) {  // logd registers itself (pid) and sets its limits when it starts
    memset(&st, 0, sizeof st);
    if ((e = request(fd, AUDIT_GET, NULL, &st)) == 0 && st.pid) break;
    sleep(1);
  }
  if (e) { klog("AUDIT_GET failed (errno %d)", -e); return 1; }
  if (!st.pid) klog("no audit daemon after %d s; setting the limits anyway", i);
  klog("before: rate limit %u/s, backlog limit %u, lost %u", st.rate_limit, st.backlog_limit, st.lost);
  struct audit_status set = {.mask = AUDIT_STATUS_RATE_LIMIT | AUDIT_STATUS_BACKLOG_LIMIT,
                             .rate_limit = rate, .backlog_limit = backlog};
  if ((e = request(fd, AUDIT_SET, &set, NULL))) { klog("AUDIT_SET failed (errno %d)", -e); return 1; }
  memset(&st, 0, sizeof st);
  request(fd, AUDIT_GET, NULL, &st);
  klog("now: rate limit %u/s (0: none), backlog limit %u, lost %u", st.rate_limit, st.backlog_limit, st.lost);
  return 0;
}
