# Remote access: adb over an SSH tunnel to the build host

From boot 17 on, the Duet keeps one SSH connection open to the build host. Through it, the build host can use `adb`
(Android's debugging tool: shell, logs, file copies, installs, restarts) on the Duet wherever the Duet is, with no
port opened on the Duet or on the user's router. It's for testing and updating without the user doing each step by
hand. The user can turn it off on the Duet at any time.

```
build host                                             Duet
adb connect 127.0.0.1:15555                            adbd on 127.0.0.1:5555 (loopback only, keys checked)
        │                                                        ▲
127.0.0.1:15555 ◄── sshd ◄═══ SSH, opened by the Duet ═══ gbos-tunnel (Dropbear's dbclient)
        (account gbos-tunnel: this one reverse forward, nothing else)
```

## The parts

| Where | What | Made by |
| --- | --- | --- |
| Duet, kernel command line | `androidboot.gbos.remote=1` switches the whole thing on | `kernel/cmdline-duet.txt` |
| Duet, `/vendor/bin/gbos-dbclient` | Dropbear 2026.95's SSH client, static, ARMv8.0-clean; client-only build without local forwards, agent, password or keyboard-interactive auth, netcat, proxy command or X11 | `sources.sh tools` (`dropbear_static`), installed by `vendor.sh` step 9d |
| Duet, `/vendor/etc/gbos/tunnel/duet_key` | The Duet's private key (ed25519), mode 0400, owned by `nobody` | copied from `~/.config/gbos-duet/tunnel/` at build time |
| Duet, `/vendor/etc/gbos/tunnel/.ssh/known_hosts` | The build host's ed25519 host key, pinned for its public address | `vendor.sh` step 9d, from `/etc/ssh/ssh_host_ed25519_key.pub` |
| Duet, `gbos-tunnel` service | `/vendor/bin/gbos-tunnel.sh`, as `nobody` (group `inet`), messages to the kernel log: a loop around `dbclient -N -T -K 30 -o BatchMode=yes -o ExitOnForwardFailure=yes -R 127.0.0.1:15555:127.0.0.1:5555 gbos-tunnel@<host>` that tries again 30 s after a drop, backing off to 2 minutes while tries fail, and never exits itself (below) | `vendor.sh` step 9d (`gbos-tunnel.rc`) |
| Duet, adbd | Listens on `tcp:localhost:5555` only; `ro.adb.secure=1`; the build host's adb public key in `/product/etc/security/adb_keys` (what `/adb_keys` links to) | `graft.sh` (`gbos-system.rc`, build.prop edits) |
| Build host, account `gbos-tunnel` | No password, no shell; its only key is the Duet's, restricted to the reverse forwards `127.0.0.1:15555` (Duet) and `127.0.0.1:15556` (QEMU test guests) | `scripts/remote-host.sh` |
| Build host, sshd | `Match User gbos-tunnel`: `AllowTcpForwarding remote`, `PermitListen` those two ports, `PermitOpen none`, `PermitTTY no`, `ForceCommand /bin/false`, no passwords, `ClientAliveInterval 15` × 3 | `scripts/remote-host.sh` |
| Build host, `~/.config/gbos-duet/tunnel/` | `duet_key` (+ `.pub`) and `host.conf` (`GBOS_TUNNEL_HOST=<public IP>`), mode 600. Not in the repo | `scripts/remote-host.sh` |

The host's public address is a plain IP: a static binary can't use Android's DNS resolver (glibc's NSS doesn't
exist on Android, and there's no `/etc/resolv.conf`). On Azure a Standard-SKU public address, the kind the
instance metadata lists under the load balancer, is static. If the host's address or host key ever changes, the
Duet can't connect until it gets a new image (`known_hosts` and the address are in the vendor image).

## When it runs

`gbos-system.rc` (in `graft.sh`) ties the tunnel to adbd:

- `on property:init.svc.adbd=running && property:sys.boot_completed=1` starts `gbos-tunnel`; `init.svc.adbd=stopped`
  stops it. Before boot completes the network usually isn't up.
- The retry loop is a shell script, not init's restarts, on purpose. init counts every exit of a service as a crash,
  and five before boot completes (or within 4 minutes) set `sys.init.updatable_crashing`. apexd then reverts a
  just-installed Play system update and restarts the device. Boot 17's first QEMU test, offline at boot, logged
  "Native process 'gbos-tunnel' is crashing. Attempting a revert" (there was nothing to revert).
- adbd runs when USB debugging is on, and Settings' switch (below) decides that. The switch's own record of its
  state, `persist.sys.usb.config` (`adb` on, empty off), isn't one to rely on: on a debuggable build like ours
  AOSP's init turns an empty or `none` value into `adb` when it loads the defaults (`update_sys_usb_config`), and
  our own `zygote-start` rules rewrite it. So `gbos-system.rc` keeps the choice in `persist.gbos.remote.adb`
  (`on`/`off`): recorded whenever the switch changes after boot has completed, and applied at `zygote-start` of the
  next start, before AdbService reads it. Unset, at the first start of a build with remote access, means on (an
  earlier build had stored `none`). Tested in QEMU with the data kept: off stayed off across a restart, and on
  again brought adbd and the tunnel back in 10 s.

**The off switch:** Settings › System › Developer options › **USB debugging**. Off stops adbd, so the tunnel stops,
and it stays off after restarts. (If Developer options is hidden: the About page at the bottom of Settings, tap Build
number seven times.) Untested: whether Android shows its "USB debugging connected" notification for a TCP session
with no USB connection (UsbDeviceManager posts it; the Duet has no USB gadget). Check with
`dumpsys notification --noredact | grep -iE "adb|debugg"`.

Without `androidboot.gbos.remote=1` (any QEMU guest of the default disk unless `REMOTE=1`), adb behaves as before
boot 17: off unless `androidboot.gbos.adbtcp=1`, and on vsock only if someone switches it on.

## What a stolen key could do

- **The Duet's tunnel key** (in the vendor image, so on the eMMC and in the installer image): it logs in only as
  `gbos-tunnel`, which can't run anything and can only listen on the build host's `127.0.0.1:15555`/`15556`. Someone
  holding it could take that port first (the Duet's tunnel would then fail until the build host's sshd drops them),
  or pose as the Duet to the build host's adb client. It gives no way into the Duet or onto the host.
- **The build host's adb key** (`~/.android/adbkey`, mode 600): it is a root shell on the Duet, for anyone who can
  also reach the Duet's adbd, which is only through the tunnel, so only from the build host. The build host's own
  login security is what protects the Duet.
- **Apps on the Duet** can reach `127.0.0.1:5555`, but adbd asks for a key it knows. An unknown one gets an "Allow
  USB debugging?" dialog on screen: **always deny it** unless you started it.

## Using it (build host)

```sh
adb connect 127.0.0.1:15555          # the Duet; "connected" once its tunnel is up
adb -s 127.0.0.1:15555 shell getprop ro.boot.gbos.remote
ss -ltn | grep 127.0.0.1:15555       # is the Duet's tunnel up?
```

`adb root` works (`ro.debuggable=1`).

## Testing it in QEMU

`run_qemu.sh` gives every guest's tunnel port 15556, so a test guest never takes the Duet's port. The guest takes the
Duet's own path otherwise: the host's public address, which the host can reach itself at. Not QEMU's `10.0.2.2`:
Android 17 lets only holders of `ACCESS_LOCAL_NETWORK` reach private addresses (10/8, 172.16/12, 192.168/16), and
`nobody` isn't one. Root, system and shell are, which is why a root `nc` to `10.0.2.2` works where the tunnel timed
out (boot 17's first test). On the Duet the host's address is public, so this doesn't apply there. The Duet's image (`GUEST=usb`/`emmc`) has `remote=1` from its command
line; the default disk needs `REMOTE=1`. With `ADBTCP=0` the guest is set up exactly as the Duet is, and adb reaches
it only through the tunnel:

```sh
REMOTE=1 ADBTCP=0 SELINUX=enforcing MEM=4096 setsid scripts/run_qemu.sh &
adb connect 127.0.0.1:15556
```

## Logs

- `info.txt` (`gbos-logsave`): a `Remote access:` line with the switch, adbd's and the tunnel's states, adbd's listen
  address, the USB configuration, `ro.adb.secure` and the marker.
- `kernel.txt`: `gbos-dbclient` messages (connection lost, host key refused, forward refused). They name the host's
  address: quote the cause, never the address, in COMPAT.md, notes and commits.

## Later

- System updates over the tunnel (phase 2): block deltas of `super` staged on `gbos_logs`, applied by an updater on
  KERN-B with automatic rollback. `/data` is metadata-encrypted, so a Linux-side updater can't use it.
- Its own SELinux domain instead of `su` (like the other `gbos-*` services), with the enforcing work (COMPAT #12).
