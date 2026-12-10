# Installing Googlebook on the Duet's eMMC (design, Dec 7; COMPAT #9)

Status: **design approved by the user (Dec 7); prototype under way (Dec 8)**: the installer's initramfs and stick
image builder exist (`scripts/build_installer.sh`, `installer/init`, `tools/gbos-keys.c`), untested. Next: the QEMU
test below. This replaces ChromeOS on the
Duet's built-in storage (eMMC: 116 GiB, `mmcblk0`, "DV6DAB" on the user's krane sku176). The firmware is never
touched, so a ChromeOS recovery stick always brings ChromeOS back.

## What ChromeOS does for us today, and what replaces it

Everything below runs in ChromeOS's console (VT2) now. Each needs a replacement before the eMMC is wiped.

| Today (ChromeOS VT2) | After the install |
| --- | --- |
| Writing sticks with `dd` (unmount first: see "Writing the installer stick from ChromeOS") | The user's Windows PC, with Rufus 4.7+ (it takes `.img.zst`) |
| Getting images onto the Duet (`scp` into ChromeOS) | Downloaded on Windows, written to a stick there |
| `duet-update.sh` (update, keep data) | The installer stick's **Update** mode |
| Reading GBOS-LOGS (ext4) and uploading the logs | The installer stick's **Copy logs** mode, onto a partition Windows reads |
| `dd` of `kern-a-permissive.bin` (back to permissive) | The installer stick's **Permissive** mode, or KERN-B on the eMMC |
| `crossystem` (`dev_boot_usb=1`, set once) | Nothing: the setting lives in the firmware's storage and persists while developer mode stays on. Verified Dec 10 from the Duet's own firmware log (boot 16's `fwlog-this-boot.txt`): depthcharge keeps vboot's nvdata in the SPI flash's `RW_NVRAM` area ("FMAP: area RW_NVRAM found @ 554000", "Saving nvdata"), not on the eMMC, so the wipe can't reset it |
| A ChromeOS recovery stick if all else fails | Same: Chromebook Recovery Utility on Windows |

## Writing the installer stick from ChromeOS

Used while ChromeOS is still on the eMMC (VT2, as `chronos`, only the stick plugged in). **Unmount first, and check.**
ChromeOS's cros-disks mounts ext2/3/4 on removable drives read-write. A stick that held the live Googlebook image has
`metadata` and `userdata` as ext4 at 7234 and 7250 MiB. If they're still mounted when `dd` runs, their unmount (at the
latest at the restart into the installer) writes ext4 bookkeeping into the new PAYLOAD-SUPER. That is what failed the
first install twice (notes/FINDINGS.md, "The PAYLOAD-SUPER mismatch").

```
sudo umount /dev/sda?* /media/removable/* 2>/dev/null
grep -E 'sda|removable' /proc/mounts            # must print nothing; otherwise eject the stick in Files and re-check
lsblk -d -o NAME,SIZE,TRAN,MODEL                # sda must be the "usb" disk; never mmcblk0
zstd -dc gbos-duet-installer-<date>-<boot>.img.zst | sudo dd of=/dev/sda bs=4M conv=fsync status=progress
sleep 10; lsblk -o NAME,PARTLABEL,MOUNTPOINT /dev/sda    # only sda9 (GBOS-INSTALL) may have a mount point
for i in 2 3 4 5 6 7 8; do echo "$i $(sudo sha256sum /dev/sda$i | cut -c1-12)"; done
```

- **The last line checks the payloads before the restart.** Each payload fills its partition exactly, so each line
  must equal the first 12 characters of that payload's sum in `payload.txt`.
- **Why the stick's own ext4 payloads stay untouched:** PAYLOAD-META and PAYLOAD-LOGS are ext4 too, but every payload
  partition has the ChromeOS reserved type, which cros-disks hides (`kPartitionTypesToHide`). The `lsblk` line confirms
  that nothing mounted them.
- **From Linux:** the same steps. **From Rufus:** Windows doesn't mount ext4, and Rufus locks and dismounts the drive's volumes before it writes.

## The installer stick

A separate, small stick image, written from Windows. depthcharge boots its kernel ("Boot from external disk"):
our kernel with a tiny initramfs (static busybox, a static `cgpt`, and a small input reader). It shows a text menu
on the screen, driven by the **volume keys and the power button** (no keyboard works outside ChromeOS until
Bluetooth does).

**Modes:**
- **Install** (wipes the eMMC): writes the eMMC's partition table and Googlebook. Needs a deliberate long press.
- **Update** (keeps data): writes KERN-A, vbmeta and super, and checks the eMMC's table first, as
  `duet-update.sh` does.
- **Copy logs:** the newest boots from the eMMC's GBOS-LOGS onto the stick's Windows-readable partition.
- **Permissive:** boots the eMMC's next start with SELinux only logging (KERN-B, or a permissive KERN-A).
- **Reboot / power off.**

**Safety:**
- It writes only to the non-removable eMMC: `mmcblk0`, type MMC, about 116 GiB. Never to anything on USB, never
  to `mmcblk0boot*`.
- It reads back what it wrote and compares it against the payload.

**Its layout:**
- KERN-A: the installer's kernel, the only bootable kernel partition.
- The payload as raw partitions: Googlebook's KERN-A, vbmeta and super.
  - super is about 5.7 GB, more than FAT32 allows in one file, and raw partitions let the installer read back
    exactly what it wrote.
  - The payload's kernel partition gets a non-kernel type (or priority 0), so depthcharge can never pick it.
- **GBOS-INSTALL:** exFAT, Microsoft basic-data type, so Windows opens it. It holds a README and copied logs.

## What's built (Dec 8)

- **Tools, all static and ARMv8.0-clean** (`isa_realhits.sh`: 0; the builder refuses otherwise): Ubuntu's
  `busybox-static` 1.30.1; `cgpt` from vboot_reference's R99 branch, the version of Ubuntu's package, pinned by commit
  (`sources.sh tools`); `gbos-keys` (`tools/gbos-keys.c`), which waits for one key and prints `up`, `down`, `power`
  or `power-long` (held 2 s): volume keys and power, or a USB keyboard's arrows and Enter.
- **`installer/init`**, PID 1:
  - finds its own partitions by label (`cgpt find -l`), waiting up to 60 s for USB;
  - accepts as target only `mmcblk0`, non-removable, type MMC, at least 32 GiB;
  - checks the payload against `payload.txt` before writing, and reads every partition back from the eMMC and
    compares;
  - logs to `install-log.txt` on GBOS-INSTALL.
  No devtmpfs in GKI: `/dev/console` and `/dev/null` are in the cpio, and `mdev -s` adds the rest.
- **`scripts/build_installer.sh`** makes `build/out/gbos-duet-installer.img[.zst]` from the live image. Layout:
  1 KERN-A (the installer, 32 MiB), 2 PAYLOAD-KERN, 3 PAYLOAD-PERM, 4 PAYLOAD-VBMETA, 5 PAYLOAD-SUPER, 6 PAYLOAD-META,
  7 PAYLOAD-DATA, 8 PAYLOAD-LOGS, 9 GBOS-INSTALL (exFAT, 256 MiB; volume label "GBOS-DUET", since exFAT labels
  hold 11 characters). About 9.7 GiB, so a 16 GB stick; 2.2 GB as `.img.zst`. The build host's Azure kernel has no
  exFAT, so the builder writes the files through exfat-fuse on a loop device.
  - Payload partitions have the ChromeOS "reserved" type: depthcharge never boots them, and Windows leaves them
    alone.
  - Each payload is a whole number of MiB (the installer copies MiB blocks).
  - metadata and gbos_logs are made fresh with the eMMC's own filesystem UUIDs.
  - userdata's first 8 MiB are zeros. The vendor fstab marks `/data` `formattable`, so Android formats it at its
    full size on first boot (checked under QEMU: 17 GiB on the 32 GiB test disk). A small ext4 there doesn't work:
    fs_mgr encrypts a mountable filesystem in place at its own size (the first test got an 8 MiB `/data`), and
    without `formattable` an all-zero userdata reboots forever (`build_usb.sh`). The builder refuses a live image
    built without the formattable `/data`. Formatting adds to the first boot's time.
  - The installer's command line: `console=tty0 loglevel=4 gbos.installer=1`.
  - The console font: Terminus 16×32, which fbcon picks by itself on this panel once the kernel has it
    (`kernel/duet.config`). Android's command line pins 8×16 (`fbcon=font:VGA8x16`, `kernel/cmdline-duet.txt`).
- **The eMMC table** (`layout()` in `installer/init`, checked on a 40 GiB file with `sgdisk -v`): as below, plus
  a protective MBR (`cgpt boot -p`), without which Linux ignores a GPT. super's metadata says 7 GiB (the live
  image's); the partition is 12. liblp accepts that (QEMU: every logical partition mapped).
- **Permissive mode** gives KERN-B (the permissive kernel) one try at priority 15, with KERN-A lowered to 10. After
  that one boot, depthcharge falls back to KERN-A. Install and Update put the priorities back.

**The QEMU test** (`scripts/test_installer.sh <action>`): our kernel with the installer's initramfs (direct boot,
not through depthcharge), the installer image as a SCSI disk through a qcow2 overlay, and a 32 GiB `sd-card` on
`sdhci-pci` as the eMMC. Test mode accepts an SD card, which says it's removable. Found on the first run: this
busybox has no `mountpoint` applet (now a `/proc/mounts` check).

**Results (Dec 8; notes/FINDINGS.md, "The eMMC installer under QEMU"):**
- **Install:** works (55 minutes under emulation: QEMU's SD card moves ~5 MB/s). Table valid, written partitions
  match the payload.
- **Booting the eMMC:** from the SD card (`GUEST=emmc scripts/run_qemu.sh`), first-stage init found `mmcblk0` by
  KERN-A's GUID, mounted metadata, mapped super, and formatted `/data` at 17 GiB; the rest of the first boot is too
  slow on QEMU's SD card to finish (system_server not up after 58 minutes). The same disk on virtio-scsi
  (`EMMC_BUS=scsi`) boots to the desktop: user 10, no crashes.
- **Copy logs:** works (the eMMC's boot folder arrives on the stick's exFAT).
- **Update** (46 minutes under emulation), over the installed and booted disk: userdata's start and the whole
  metadata partition hash the same before and after (the encryption key stays, so the data does); KERN-A back at
  priority 15, KERN-B at 0. Booted afterwards: a file written to `/data` after the install was still there.
- **Permissive:** KERN-A priority 10; KERN-B priority 15, one try, not successful: depthcharge boots it once, then
  goes back to KERN-A. While the live image is itself permissive (so far), KERN-B is a copy of KERN-A.
- **What QEMU can't show:** the installer's initramfs carries no kernel modules, so everything it touches must be
  built in. Checked in `kernel/out/.config` (Dec 8): the MediaTek eMMC host, xHCI and its PHYs, USB storage and
  UAS, the volume keys (gpio-keys) and power button (cros-ec keyboard), evdev, the display path (mediatek-drm, the
  BOE panel driver, DSI PHY, PWM backlight, IOMMU, SMI, MMSYS, power domains, PMIC), fbcon, exFAT and ext4: all `=y`.
  Still for the Duet itself: depthcharge booting the installer's KERN-A, and its real keys.
- **The menu and keys** (`scripts/test_installer.sh menu`; test mode skips them): QEMU's virtio keyboard (built in)
  through the monitor, arrows for the volume keys and Enter for power, against a blank scratch disk. The arrows move
  the selection; a short press on Install cancels and writes nothing; only a 2.5 s press starts it (stopped while
  it checks the payload: the disk stayed blank). All pass (Dec 8).

## The eMMC layout

Chosen once: changing it later would cost the user's data.

| # | Name | Size | Notes |
| --- | --- | --- | --- |
| 1 | KERN-A | 64 MiB | Googlebook's kernel |
| 2 | KERN-B | 64 MiB | permissive fallback now; later depthcharge's try/success fallback for updates |
| 3 | vbmeta | 1 MiB | |
| 4 | super | 12 GiB | room to grow (the stick's is 7 GiB) |
| 5 | metadata | 16 MiB | |
| 6 | userdata | the rest (~100 GiB) | sized at install time |
| 7 | gbos_logs | 2 GiB | ext4, as on the stick |

**Its own IDs:** a second fixed set of disk and partition GUIDs, never the stick's. depthcharge puts the booted
KERN-A's GUID into `androidboot.boot_part_uuid`, and init builds `/dev/block/by-name` from the disk that holds it.
With both disks attached, the same GUIDs on both would let init pick the wrong one. Init already handles MMC disks
(AOSP's `boot_part_uuid` support); partition names come from the kernel, so `mmcblk0pN` needs nothing.

## Booting after the install

**The first boot takes longer, with no boot animation (it's off):** Android formats `/data` inside metadata
encryption, then compiles the boot image and verifies every app. Under QEMU the format was quick (mke2fs 10 s for
17.9 GiB with lazy inode tables; the whole encrypt-and-format step 13.6 s, on virtio-scsi); the Duet's ~100 GiB is
more metadata, and mke2fs may also discard the whole partition first, so allow minutes, not seconds. The rest is the
usual first boot (about 3 minutes on the stick). The briefing should say: a black screen for up to 15 minutes on the
first start after an install is expected; don't power off.


At the developer screen, choose "Boot from internal disk" (or wait: internal is developer mode's default).
**Never choose "Enable OS verification":** that leaves developer mode, and then only a ChromeOS recovery stick boots.
Test images still go on a stick ("Boot from external disk"). The separate IDs keep the two installs apart.

Suspend (COMPAT #7) stays off on the first eMMC boots (the wake lock). Making it depend on the boot disk is a
separate step, with the kukui port's suspend fixes.

## Testing before the user wipes anything (QEMU)

1. Enable `MMC_SDHCI_PCI` in our kernel (QEMU's `sdhci-pci`; the Duet has no PCI, so nothing binds there). A
   blank QEMU `sd-card` then appears as `mmcblk0`. Done in `kernel/duet.config` (Dec 8; the config step keeps it),
   not yet built. QEMU wants SD card sizes that are a power of 2: a 32 GiB card, with `gbos.install.test=1`
   (accepts an SD card, 16 GiB minimum).
2. Boot the installer stick's image under QEMU, with our kernel and the blank target. A test mode on the kernel
   command line picks the menu actions without emulating keys. Install.
3. Boot Android from the target with **both** disks attached and the target's KERN-A GUID. Check that
   `/dev/block/by-name` points at `mmcblk0`.
   **Done Dec 10, both ways** (`run_qemu.sh` `DISK2=`; notes/FINDINGS.md, "Two disks"): the installed eMMC booted
   with the boot 16 stick attached took every partition from `mmcblk0` (system's dm on 179:4, userdata's on 179:6,
   `/metadata` on p5, the logs on p7; nothing from `sda` mounted), and the boot 16 stick booted with the installed
   eMMC inside took every partition from `sda`, mounting nothing from `mmcblk0`. Android's vold has no USB entry in
   our fstab, so it ignores the other disk too.
4. Update mode over that install: the data stays.
5. Copy logs: read the exFAT image on the host. (Android's FAT writes were lost in boots 5 and 6. This writer is
   different, but prove it.)

## Order

The install gets a boot of its own: not the first enforcing boot, not SVS. The user has nothing in ChromeOS to back up
and has two sticks (Dec 7).

## Settled with the user (Dec 7)

- **Windows tool: Rufus, 4.7 or newer** (the user had no preference). Rufus writes raw disk images and, since 4.7,
  unpacks `.zst` on the fly, so the same `.img.zst` files work from Windows: no second format. Rufus doesn't read
  back what it wrote, so the installer checks its payload's sha256 before it writes the eMMC.
  balenaEtcher would verify, but isn't documented to take `.zst`.
- **Two sticks:** one for the installer, one for test images. A ChromeOS recovery stick is made only if needed,
  over either one (Chromebook Recovery Utility).
- **Nothing in ChromeOS to back up.**

## Open

- Optional, later: GBB flags to skip the developer screen's 30 s wait. That needs write protection off (battery
  disconnect on krane), so it's their call.
- Windows offers to format the ext4 partitions on any of these sticks: always Cancel.
