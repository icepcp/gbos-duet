# Booting the live USB on the Duet

The live-USB image runs Googlebook OS entirely from a USB stick. ChromeOS stays on the Duet's internal eMMC,
untouched, and you can boot back into it at any time. That is also how you read the logs if a USB boot fails.

**Status: boots to the setup wizard on a real Duet (Dec 6).** The display, touchscreen, Wi-Fi, volume rocker and
power button work. Not tried yet: the keyboard cover, sound, Bluetooth, the external display. Graphics are
software-rendered for now, so expect it to be slow.

## What you need

- A USB stick of **16 GB or more** (the image is 14 GiB), USB 3 if possible.
  - The Duet's only port is USB-C, so use a USB-C stick or a USB-C adapter.
  - Better, use a **USB-C hub with Ethernet and power pass-through**. The stick, a charger and a network
    cable can then share the port. (Network adb is off on the Duet from boot 10: see "adb" below.)
- The keyboard cover: Ctrl+U at the boot screen needs it, and it makes setup easier.
- The image: `build/out/gbos-duet-usb.img.zst`, about 2.2 GB, built by `scripts/build_usb.sh`. Copy it off the
  build machine, e.g. `scp <build-host>:gbos-duet/build/out/gbos-duet-usb.img.zst .`

## Root shell on ChromeOS (VT2)

Several steps below need `sudo` in ChromeOS. Recent ChromeOS blocks it in the crosh `shell` tab ("The 'no new
privileges' flag is set"), so use the developer-mode text console instead:

1. Press **Ctrl+Alt+→**. That's the *Forward* key, second on the keyboard's top row (F2), not an arrow key.
2. Log in as `chronos`. There's no password unless you set one with `chromeos-setdevpasswd`. `sudo` works here.
3. **Ctrl+Alt+←** (the *Back* key, first on the top row) returns to the desktop. The console stays logged in.

In the console, your Downloads folder is `/home/chronos/user/Downloads`. That's where `~/Downloads` points in the
crosh shell. It's there while you're signed in on the desktop.

## 1. Put the Duet in developer mode (once)

**This wipes all local ChromeOS data on the Duet** (a powerwash). ChromeOS itself stays.

1. Enter recovery: with the tablet on, hold **Volume Up + Volume Down + Power** for about 10 seconds, then
   release.
2. On the recovery screen, depending on the firmware version, either:
   - choose **Advanced options → Enable developer mode**, or
   - press **Volume Up + Volume Down** together.

   Then confirm. The volume keys move the selection and Power selects.
3. The Duet reboots to "OS verification is OFF" and spends a few minutes on the transition.
4. Sign in (not as guest, so Downloads exists for the log steps later). In the root shell (VT2, see above), run:

   ```
   sudo crossystem dev_boot_usb=1
   crossystem dev_boot_usb dev_boot_signed_only   # expect: 1 0
   ```

**Warning:** from now on, every boot shows the "OS verification is OFF" screen. Don't choose to turn OS
verification back on: that wipes the Duet back to stock ChromeOS.

## 2. Write the stick

**Don't `dd` the `.zst` file itself.** It's compressed, and `dd` copies bytes as they are. The stick then has no
partition table, and the Duet says it found no bootable system. Decompress while writing, to the whole stick
(`/dev/sdX`, not a partition like `/dev/sdX1`). **Double-check the device name.**

From the Duet itself, in ChromeOS's console (VT2, see above; this is how the user writes it, and ChromeOS has
`zstd`), with the stick and a USB keyboard on a USB-C hub:

```
cd ~/Downloads
scp <you>@<build-host>:gbos-duet/build/out/gbos-duet-usb.img.zst .
sha256sum gbos-duet-usb.img.zst          # compare with the sha256 given with the build
lsblk -d -o NAME,SIZE,TRAN,MODEL         # the stick is the "usb" one, e.g. sda. mmcblk0 is ChromeOS itself: never write there
sudo umount /dev/sda?* 2>/dev/null       # ChromeOS mounts the stick's GBOS-LOGS partition by itself
zstd -dc gbos-duet-usb.img.zst | sudo dd of=/dev/sda bs=4M conv=fsync status=progress
lsblk /dev/sda                           # six partitions, sda1 to sda6
```

Linux:

```
lsblk                                   # find the stick, e.g. /dev/sdb
sudo umount /dev/sdX?* 2>/dev/null
zstd -dc gbos-duet-usb.img.zst | sudo dd of=/dev/sdX bs=4M conv=fsync status=progress
```

macOS:

```
diskutil list                           # find the stick, e.g. /dev/disk4
diskutil unmountDisk /dev/diskN
zstd -dc gbos-duet-usb.img.zst | sudo dd of=/dev/rdiskN bs=4m
```

Check the stick before trying it on the Duet. On Linux, `sudo sgdisk -p /dev/sdX` (or `sudo fdisk -l /dev/sdX`) must
list six partitions, the first named `KERN-A` and the last `gbos_logs` (images before Dec 6 have five, without
`gbos_logs`). On macOS, `diskutil list` shows them. If there's no partition table, the write went wrong.

On Windows, decompress the `.zst` (7-Zip with the zstd plugin, or PeaZip), then write the `.img` with balenaEtcher
or Rufus (DD mode).

### Updating a stick and keeping your data (from boot 10's image)

A full write wipes Googlebook's data: setup, accounts, Wi-Fi, apps. A newer image can instead go onto a stick that
already has one, and keep all of that. `scripts/duet-update.sh` takes the same `.img.zst` file and writes only the
partitions a new build changes: KERN-A (the kernel), vbmeta and super (system, vendor, product). metadata (the
encryption key), userdata and GBOS-LOGS stay as they are. From ChromeOS's VT2, after downloading and checking the
image as above:

```
lsblk -d -o NAME,SIZE,TRAN,MODEL         # the stick is the "usb" one, e.g. sda
curl -fsSL https://raw.githubusercontent.com/icepcp/gbos-duet/master/scripts/duet-update.sh | sudo bash -s -- ~/Downloads/gbos-duet-usb.img.zst /dev/sda
```

- It refuses an internal disk (`mmcblk*`, `nvme*`) and anything not on USB, and asks before writing (type `yes`).
- It compares the stick's partition table with the image's and refuses on any difference: such an image needs a
  full write. Every build since boot 7 has the same table (`build_usb.sh` fixes the sizes and GUIDs).
- It writes about 7.1 GiB, then reads it back and checks it against the image.
- Android's first boot afterwards is a post-update boot: it rescans and recompiles apps once, so it takes a few
  minutes longer. (`rebuild.sh` tags the vendor fingerprint with a hash of the system partitions, so Android sees
  the change. It leaves `ro.build.fingerprint`, which Google's services see, alone.)
- Only forward: an older image over newer data isn't supported. If Googlebook doesn't come up after an update,
  a full write starts over (and wipes the data).

**Back to permissive SELinux, without a new image.** When a build's kernel command line asks for enforcing SELinux,
`build_usb.sh` also writes `build/out/kern-a-permissive.bin` (and its `.sha256`): the same signed kernel partition with
`androidboot.selinux=permissive`, about 20 MB. If an enforcing build misbehaves, this boots the same build with
SELinux only logging, and keeps the data. From VT2, with the file in Downloads and checked:

```
lsblk -o NAME,SIZE,TRAN,PARTLABEL /dev/sda      # sda1 must be the stick's KERN-A
sudo dd if=$HOME/Downloads/kern-a-permissive.bin of=/dev/sda1 bs=1M conv=fsync
```

- It only replaces KERN-A's contents. depthcharge's boot priority lives in the partition table, which this doesn't
  touch.
- `duet-update.sh` with that build's image puts the enforcing kernel back.

## 3. Boot it

1. Plug in the stick (and the hub), then power on.
2. At the "OS verification is OFF" screen, press **Ctrl+U**, or choose **Boot from external disk** in the menu.
   Ctrl+D, or waiting 30 seconds, boots ChromeOS instead.
3. What to expect:
   - **Kernel messages:** once the display driver is up (a second or two in), the panel shows the kernel's boot
     log, often in tiny text. When Android's main startup begins it goes quiet, showing warnings only, and stays
     mostly black until the Googlebook screen appears. If the screen stays black from the start, the display
     never came up. The logs still say why.
   - **First boot:** Android encrypts and formats the data partition and compiles the apps. That takes several
     minutes, which is normal.
   - **Googlebook setup:** it then appears, with the touchscreen following the landscape display.
   - **Keyboard cover:** the top row acts as its keycaps show (back, forward, refresh, fullscreen, overview,
     brightness, volume), not as F1–F10.

   Later boots are faster.

The image never suspends while it runs from USB, because suspend/resume can drop the USB stick. The screen still
turns off. Shut down from the power menu before unplugging the stick.

## Logs on the stick

Every boot keeps its logs on the stick itself, in its last partition: ext4, named **GBOS-LOGS**. (FAT32 until
boot 6, whose logs never reached the stick; images before Dec 6 don't have it.) Anything Android saves to its data partition is encrypted, and the kernel log and
Android's log only live in memory, so this is the copy you can read afterwards.

- **From ChromeOS:** leave the stick in and boot ChromeOS (Ctrl+D). **GBOS-LOGS** shows up as a drive in the Files
  app. On another computer, Linux opens it; Windows and macOS need an ext4 driver.
- **Layout:** one folder per boot, `boot-00007_20261206-051859` (boot number, then the start time in UTC). The
  newest 8 boots are kept. In each:
  - `kernel.txt`: the kernel log from power-on, including what scrolls past on the screen.
  - `logcat.txt`: Android's log. Older parts are in `logcat.txt.1` to `.8`.
  - `info.txt`: kernel version, command line and board; once Android has booted, the GPU it draws with (the
    Mali through Mesa on the Duet, ANGLE on SwiftShader under QEMU).
  - `props-boot-completed.txt`: Android's settings once it finished booting. If it's missing, Android never
    finished booting.
  - `thermal.txt` (from boot 12's image): once a minute, each thermal zone's temperature, each CPU cluster's
    speed, the cooling devices' states and the battery's temperature, for the whole session. From boot 13's image,
    also the Bluetooth UART's error counters (`oe`: FIFO overruns, `fe`: framing errors).
  - `pstore-previous-boot/`: what the boot before this one left in memory, if it ended in a reboot.
- `next-boot.txt` next to the folders holds the next boot's number.
- **If the logger fails:** it reports each step in the kernel log, at a level that also shows on the screen
  (`gbos-logsave: mounted ...`, `boot N ...`, `logging to ...`). If it dies, init starts it again later in the
  boot, in a new folder whose `info.txt` says so. (Boots 5 and 6 lost their logs on the partition's old FAT32;
  since ext4, boot 7, they survive. Boot 7 also kept a backup copy on `/metadata` and checked the stick's writes;
  both went once ext4 had proved itself.)
- **What can be missing:** the logs are written to the stick every 15 seconds, so after a hang or a power-off the
  last few seconds may be missing. A boot that dies before Android starts (a kernel panic) leaves no folder:
  the log script below reads that from memory instead.
- **To share:** run the log script (below): it collects the newest two boot folders. Or
  zip the boot's folder in the Files app, or paste the relevant part of `kernel.txt` or `logcat.txt`.

## If it doesn't come up

**Black or frozen screen** (the GPU, since boot 6 the only renderer on the Duet): if the console stays up or the
screen stays black for more than about 10 minutes, restart from ChromeOS's console as below ("Android doesn't
start"), run the log script, and send its archive along with the stick's newest boot folder. To get back to a
working system, write the previous image again (boot 5's, archived as
`build/out/archive/gbos-duet-usb-20261206-boot5.img.zst`).

**"No bootable system found" (or similar) right after Ctrl+U:** the firmware didn't accept anything on the stick.
1. Check the stick as in step 2: five partitions, starting with `KERN-A`. No partition table usually means the
   `.zst` was written without decompressing.
2. In ChromeOS, `crossystem dev_boot_usb` must print `1`.
3. If both are right, get the firmware's reason. Don't power off after the failed attempt: press **Ctrl+D** to boot
   ChromeOS in the same session, sign in, and run the log script (see "Android doesn't start" below). Its
   `fwlog-this-boot.txt` covers this boot, including the failed USB attempt.

**Android doesn't start (black screen, reboots, hangs):**

The firmware reserves a piece of RAM (pstore, "ramoops") and hands it to every kernel it boots. Our kernel keeps
its log there, and Android's once it gets that far. It survives a warm reboot, so ChromeOS can read what the USB
boot left behind, as long as the Duet isn't powered off in between:

1. Boot the stick (Ctrl+U). Let it fail and reboot on its own back to the "OS verification is OFF" screen.
   **Don't power it off in between:** that clears the RAM. A hang is different: holding Power cuts power and the
   logs with it. Give a hang at least 5 minutes in case it reboots by itself, then note what's on screen.
2. Press **Ctrl+D** to boot ChromeOS. Collect the logs in this first ChromeOS boot: the next boot replaces them.
3. Sign in on the desktop, then in the root shell (VT2, see above) run the log script (`scripts/duet-logs.sh`):

   ```
   curl -fsSL https://raw.githubusercontent.com/icepcp/gbos-duet/master/scripts/duet-logs.sh | sudo bash
   ```

   It saves everything to **Downloads › gbos-logs-*time*** (plus a `.tar.gz` of it) and prints where:
   - `summary.txt`: the parts that matter, short enough to paste into a chat.
   - `pstore/`:
     - `console-ramoops-0`: the USB boot's kernel console: everything up to Android's early-init, then warnings;
     - `dmesg-ramoops-0`: its full kernel log, written on a panic or a reboot;
     - `pmsg-ramoops-0`: Android's log, if Android got that far.
   - `kernel.*.kcrash`: ChromeOS's crash reporter sometimes moves a kernel crash out of pstore.
   - `eventlog.txt`: the firmware's event log, which tells a software reboot from a watchdog reset or a crash.
   - `fwlog-this-boot.txt`: the firmware log of this boot. It includes a USB kernel the firmware rejected earlier
     in the same session.
   - `stick-logs/`: the newest two boot folders from the stick's GBOS-LOGS partition (see "Logs on the stick"),
     if the stick is plugged in. Their errors and crashes are in `summary.txt` too.
   - The rest: vboot state, board and SKU, ChromeOS version, and the USB stick's partition table.

   An empty `pstore/` is a result too: the summary says what it means.
4. Send it. Open `summary.txt` from the Files app, select all, copy, and paste it into the chat. For the full set, send
   the `.tar.gz`, e.g. `scp ~/Downloads/gbos-logs-*.tar.gz <you>@<build-host>:gbos-duet/build/duet-logs/`. Also note
   how long the screen stayed black before the reboot, and whether any text appeared.

Also useful: a photo of the screen if the kernel log stops, and which panel the Duet has. `cat /proc/device-tree/compatible`
in ChromeOS shows `google,krane-sku176` or `-sku0` (each has its own panel driver setting).

External display: plug a monitor in through a USB-C to HDMI adapter, or a hub that has HDMI (it must support
DisplayPort alt mode, as most do). The Duet's display output tops out at 1080p at 30 Hz, so most monitors run at
720p. It's built in but untested; a photo of what the monitor and the Duet show helps.

**adb.** From boot 10 on, adb is off on the Duet: nothing listens on the network, and switching on USB debugging
opens only a local (vsock) socket. The logs come from the stick instead (`duet-logs.sh`, "Logs on the stick" above).
adb had no authorization (`ro.adb.secure=0`, root with `adb root`), and on boots 6–9 it listened on port 5555 over
Wi-Fi and advertised itself there, whether you used it or not: on those images, take Googlebook online on your own
network only, never on public Wi-Fi. QEMU keeps adb on the build host's loopback (`androidboot.gbos.adbtcp=1`, which
only `run_qemu.sh` passes).

## What was tested

`scripts/run_qemu.sh` with `GUEST=usb` boots this exact image file under QEMU:
- **Same pieces as on the Duet:** our kernel, the same ramdisk, the same command line
  (`kernel/cmdline-duet.txt`) with only the console moved, and `%U` filled in as depthcharge does.
- **Disk:** attached as SCSI, like a USB stick.
- **Init:** finds it through `androidboot.boot_part_uuid`.

What QEMU can't test:
- **Depthcharge:** loading and verifying the FIT, and the DTB choice. The kpart is checked with
  `futility vbutil_kernel --verify` and was built the way depthcharge's kukui branch reads it: lz4 kernel,
  uncompressed ramdisk, DTB matched by `google,krane-skuN`.
- **The MT8183 drivers.** At build time, `scripts/dtcheck.py` checks that every enabled device in the krane DTBs
  has a driver in the kernel (or a known reason not to), which QEMU can't.
- **Display handover on mediatek-drm.** Under QEMU, minigbm uses virtio-gpu's render node. On the Duet, minigbm
  and drm\_hwcomposer share `card0`, and kernel patch 0002 lets drm\_hwcomposer take DRM master. That clash and
  its fix both come from the kukui LineageOS port's notes; they're untested on this image.
