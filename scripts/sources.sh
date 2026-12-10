#!/bin/bash
# sources.sh [deps|fetch|tools|unpack|mount|all]: get the three source images and mount them read-only where the
# build scripts expect them. Idempotent: every step skips work whose output already exists, so after a host
# reboot `scripts/sources.sh mount` (or `all`) just re-creates the loop mounts.
#   deps    apt packages for the whole pipeline incl. kernel build + ChromeOS signing (Ubuntu 22.04, arm64 host)
#   fetch   download into dl/ and verify the pinned checksums (~10.7 GB of zips, plus the Duet Wi-Fi firmware)
#   tools   build secilc 3.10 into build/host/selinux (sepolicy.sh compiles the SELinux policy with it), and a static
#           cgpt into build/host/vboot (the eMMC installer's initramfs; docs/emmc-install.md), and a static Dropbear
#           client into build/host/dropbear (remote access's SSH tunnel; docs/remote-access.md)
#   unpack  mica.raw, super partitions, emulator ramdisk.cpio, Cuttlefish vendor + Vulkan/runtime APEX payloads
#   mount   /mnt/gb/*, /mnt/emu/*, /mnt/emu/rt, /mnt/cf/{vendor,vk}
set -euo pipefail
ROOT=$HOME/gbos-duet; D=$ROOT/dl; E=$D/emu/arm64-v8a; L=$ROOT/scripts/lpunpack.py
CF_BUILD=16373615; CF_TARGET=aosp_cf_arm64_only_phone-userdebug; CF_ZIP=aosp_cf_arm64_only_phone-img-$CF_BUILD.zip

deps() {
  sudo apt-get update -qq
  sudo DEBIAN_FRONTEND=noninteractive apt-get install -y -qq qemu-system-arm zipalign qemu-utils android-sdk-libsparse-utils \
    adb apksigner openjdk-17-jre-headless socat gdisk cpio attr xxd erofs-utils lz4 python3-pil binutils unzip zip e2fsprogs \
    build-essential clang lld llvm bc flex bison libssl-dev libelf-dev u-boot-tools device-tree-compiler \
    vboot-kernel-utils cgpt zstd dosfstools libclang-14-dev selinux-utils python3-setools \
    busybox-static uuid-dev git exfatprogs exfat-fuse   # + rustc/bindgen: scripts/kernel.sh toolchain. busybox-static, uuid-dev, exfat*: the eMMC installer (the host kernel has no exfat)
  [ -s ~/.android/adbkey.pub ] || { mkdir -p ~/.android; adb start-server; adb pubkey ~/.android/adbkey > ~/.android/adbkey.pub; }
}

get() { # get <url> <out> <sha-tool> <sum>
  if [ -s "$2" ] && echo "$4  $2" | $3 -c --quiet; then echo "ok $2"; return; fi
  curl -fL --retry 3 -o "$2" "$1"; echo "$4  $2" | $3 -c
}
fetch() {
  mkdir -p $D/emu $D/cf
  get https://dl.google.com/device/recovery/mica-user/16471258/recovery.zip $D/recovery.zip sha256sum \
      cb68dd6dbd73e568cfeecca0cbd4ceb23338640814dc3ee52aba5507e5a645d7
  get https://dl.google.com/android/repository/sys-img/android-desktop/arm64-v8a-37.1_r01.zip $D/emu/emu.zip sha1sum \
      146d3b4bc576d87316f83c4cfc1bd1a402610b89
  # ci.android.com's artifact page embeds a short-lived signed storage.googleapis.com link (its /raw/ path 404s)
  local u=; [ -s $D/cf/$CF_ZIP ] || u=$(curl -fsSL "https://ci.android.com/builds/submitted/$CF_BUILD/$CF_TARGET/latest/$CF_ZIP" |
      grep -oE "https://storage.googleapis.com/[^\"]+$CF_ZIP[^\"]*" | head -1 | sed 's/\\u0026/\&/g; s/&amp;/\&/g')
  get "${u:-unused}" $D/cf/$CF_ZIP sha256sum 051caf8072ba9fb417e05999de2984752e44e13ce70b6c49c669f0a73db85c18
  # Duet Wi-Fi (QCA6174 SDIO) firmware + board data (has the Duet's "variant=LE_Krane"), from linux-firmware
  local LF=https://git.kernel.org/pub/scm/linux/kernel/git/firmware/linux-firmware.git/plain/ath10k/QCA6174/hw3.0
  local LFC=f567178d07c4873df35be4c7ae6bf2f3d289e860 W=$D/fw/ath10k/QCA6174/hw3.0; mkdir -p $W
  get "$LF/firmware-sdio-6.bin?id=$LFC" $W/firmware-sdio-6.bin sha256sum b5fc019e98de2035ae00feb7c7db332c6c417cb763a8007c774cedb2e515eb06
  get "$LF/board-2.bin?id=$LFC" $W/board-2.bin sha256sum 66e83dde1c9af535df1fcd17c72971a96a263357300e921b358d35a353227d60
  # Duet Bluetooth (QCA6174 on UART): rampatch + NVM. The krane DTS asks btqca for "nvm_00440302_i2s_eu.bin"
  # (mt8183-kukui-krane.dtsi overrides the base kukui name), which is this file. The kukui LineageOS port ships the
  # same file (same sha256).
  local Q=$D/fw/qca; mkdir -p $Q
  get "${LF%/ath10k/*}/qca/rampatch_00440302.bin?id=$LFC" $Q/rampatch_00440302.bin sha256sum \
      7ac5eabe5775b8e031c2fd8c74476c8fd56a87d974d4d038aa32b58f542030b1
  get "${LF%/ath10k/*}/qca/nvm_00440302_i2s_eu.bin?id=$LFC" $Q/nvm_00440302_i2s_eu.bin sha256sum \
      5f2e8de99f74029834440d8a481c0806bb845e2eadbd5cec04433bf4ee29b1ec
  # The kukui LineageOS port's v7 release (Apache-2.0; Mesa is MIT): its vendor has Mesa 25.3 Panfrost for the
  # Duet's Mali-G72, built armv8-a generic for API 36. vendor.sh takes the GLES driver from it. 1.1 GB.
  mkdir -p $D/kukui
  [ -s $D/kukui/vendor.img ] || get https://github.com/alpha-liu-01/android_device_google_kukui/releases/download/lineage23-v7/lineage-23.2-kukui-20261113o.zip \
      $D/kukui/lineage-23.2-kukui-20261113o.zip sha256sum 09422400a1a37a6baf6598fe985ca3b55e1a42e8b7a0b06e616b5c8dbba92d26
  # TensorFlow Lite 2.11.0 from Maven Central (Apache-2.0), built for plain armv8-a. Mica's SystemUI bundles the same
  # version built for ARMv8.2 (164 LSE/LDAPR instructions): graft.sh swaps in this build's arm64 library.
  mkdir -p $D/tflite
  get https://repo1.maven.org/maven2/org/tensorflow/tensorflow-lite/2.11.0/tensorflow-lite-2.11.0.aar \
      $D/tflite/tensorflow-lite-2.11.0.aar sha256sum 8602e9f3d16d633f27e7f4873c1f236489c923e347a22ab5fa4194b35852d9ca
  # SELinux userspace 3.10 (libsepol LGPL-2.1, secilc BSD-2): the policy compiler. Ubuntu's secilc (3.3) can't
  # read this policy's netlink extended permissions.
  mkdir -p $D/selinux
  for c in libsepol:d555586797fa9f38344496d2a7ec1147b6caaf3fcc44c42d8d5173edd7a79a71 \
           secilc:6658071d6f1044184d3973062a798187537ae1c3ddb4c31afd417df333316c10; do
    get https://github.com/SELinuxProject/selinux/releases/download/3.10/${c%%:*}-3.10.tar.gz $D/selinux/${c%%:*}-3.10.tar.gz \
        sha256sum ${c#*:}
  done
}

tools() { # secilc 3.10, linked statically against libsepol 3.10 (its own Makefile wants installed headers)
  local T=$ROOT/build/host/selinux
  if [ -x $T/secilc ]; then echo "ok $T/secilc"; return; fi
  rm -rf $T; mkdir -p $T
  tar -xzf $D/selinux/libsepol-3.10.tar.gz -C $T; tar -xzf $D/selinux/secilc-3.10.tar.gz -C $T
  make -s -C $T/libsepol-3.10/src libsepol.a -j"$(nproc)" >/dev/null
  mkdir -p $T/inc; cp -r $T/libsepol-3.10/include/sepol $T/inc/; cp -r $T/libsepol-3.10/cil/include/cil $T/inc/sepol/
  gcc -O2 -I$T/inc -o $T/secilc $T/secilc-3.10/secilc.c $T/libsepol-3.10/src/libsepol.a   # <sepol/cil/cil.h>
  echo "built $T/secilc"
  cgpt_static
  dropbear_static
}

# cgpt for the eMMC installer's initramfs (docs/emmc-install.md): static, from vboot_reference's R99 branch (the
# version of Ubuntu's cgpt package), pinned by commit (googlesource's tarballs aren't byte-stable). Only cgpt is built;
# -Werror is off for OpenSSL 3's deprecation warnings in the host library it compiles along. ARMv8.0-clean
# (isa_realhits.sh: 0), as is Ubuntu's static busybox.
VBOOT_COMMIT=283db281e27e89adabf40fbd8dabd4f489f083f4
cgpt_static() {
  local T=$ROOT/build/host/vboot
  if [ -x $T/build/cgpt/cgpt ]; then echo "ok $T/build/cgpt/cgpt"; return; fi
  rm -rf $T; git clone -q --branch release-R99-14469.B https://chromium.googlesource.com/chromiumos/platform/vboot_reference $T
  [ "$(git -C $T rev-parse HEAD)" = $VBOOT_COMMIT ] || { echo "vboot_reference: not commit $VBOOT_COMMIT" >&2; exit 1; }
  make -s -C $T -j"$(nproc)" STATIC=1 USE_FLASHROM=0 WERROR= cgpt >/dev/null
  file $T/build/cgpt/cgpt | grep -q 'statically linked' || { echo "cgpt: not static" >&2; exit 1; }
  echo "built $T/build/cgpt/cgpt"
}

# Dropbear's SSH client (dbclient) and key tool, static, for the Duet's remote-access tunnel (docs/remote-access.md):
# the Duet runs dbclient as a vendor service and holds one reverse forward to this host. Static glibc: Android has no
# glibc, and none of glibc's NSS is needed (no user lookup: "Trying anyway"; the host is an IP address; HOME is set).
# Pinned by tag and commit. Client only, with only what the tunnel uses: no local forwards, agent, password or
# keyboard-interactive auth, netcat, proxy command or X11. dropbearkey runs on this (arm64) host too.
DROPBEAR_TAG=DROPBEAR_2026.95; DROPBEAR_COMMIT=c83774d6d8271172def0d430af521b4605133e0d
dropbear_static() {
  local T=$ROOT/build/host/dropbear
  if [ -x $T/dbclient ] && [ -x $T/dropbearkey ]; then echo "ok $T/dbclient"; return; fi
  rm -rf $T; git clone -q --depth 1 --branch $DROPBEAR_TAG https://github.com/mkj/dropbear.git $T
  [ "$(git -C $T rev-parse HEAD)" = $DROPBEAR_COMMIT ] || { echo "dropbear: not commit $DROPBEAR_COMMIT" >&2; exit 1; }
  cat > $T/localoptions.h <<'H'
#define DROPBEAR_CLI_LOCALTCPFWD 0
#define DROPBEAR_CLI_AGENTFWD 0
#define DROPBEAR_CLI_PASSWORD_AUTH 0
#define DROPBEAR_CLI_INTERACT_AUTH 0
#define DROPBEAR_CLI_NETCAT 0
#define DROPBEAR_CLI_PROXYCMD 0
#define DROPBEAR_X11FWD 0
H
  ( cd $T && ./configure -q --enable-static --disable-zlib --disable-syslog --disable-lastlog --disable-utmp \
      --disable-utmpx --disable-wtmp --disable-wtmpx --disable-pututline --disable-pututxline CFLAGS="-O2 -march=armv8-a" \
      >/dev/null && make -s -j"$(nproc)" PROGRAMS="dbclient dropbearkey" STATIC=1 >/dev/null )
  file $T/dbclient | grep -q 'statically linked' || { echo "dbclient: not static" >&2; exit 1; }
  echo "built $T/dbclient"
}

unpack() {
  cd $D
  [ -s mica.raw ] || unzip -p recovery.zip android-desktop_signed_recovery_image.bin > mica.raw
  # mica super = GPT partition 3 (sector 344064 in this build); only the four partitions the build reads
  local s; s=$(sgdisk -i 3 mica.raw | awk '/First sector/{print $3}')
  [ -s super/vendor_a.img ] || python3 -I $L mica.raw $((s*512)) super system_a system_ext_a product_a vendor_a
  [ -s $E/system.img ] || unzip -q -o emu/emu.zip -d emu
  # emulator: system.img is a GPT disk whose partition 2 is super; vendor.img is a separate GPT disk (partition 1)
  s=$(sgdisk -i 2 $E/system.img | awk '/First sector/{print $3}')
  [ -s $E/super/system.img ] || python3 -I $L $E/system.img $((s*512)) $E/super
  if [ ! -s $E/super/vendor.img ]; then
    local a b; a=$(sgdisk -i 1 $E/vendor.img | awk '/First sector/{print $3}'); b=$(sgdisk -i 1 $E/vendor.img | awk '/Last sector/{print $3}')
    dd if=$E/vendor.img of=$E/super/vendor.img bs=512 skip=$a count=$((b-a+1)) status=none
  fi
  [ -s $E/ramdisk.cpio ] || lz4 -dc $E/ramdisk.img > $E/ramdisk.cpio
  # kukui: a whole-disk image (11 GB unzipped) whose GPT partition "super" (3) holds an EROFS vendor; keep only that
  if [ ! -s kukui/vendor.img ]; then
    (cd kukui && unzip -q -o lineage-23.2-kukui-20261113o.zip)
    s=$(sgdisk -i 3 kukui/lineage-23.2-kukui-20261113o.img | awk '/First sector/{print $3}')
    python3 -I $L kukui/lineage-23.2-kukui-20261113o.img $((s*512)) kukui vendor >/dev/null
    rm -f kukui/lineage-23.2-kukui-20261113o.img
  fi
  echo "0af521ee063cd9490ebd8e6b93b697ac31b8192215898236c1ed5c8a07b34bce  kukui/vendor.img" | sha256sum -c --quiet
  if [ ! -s cf/vendor_a.img ]; then
    (cd cf && unzip -q -o $CF_ZIP super.img && simg2img super.img super.raw && rm super.img)
    python3 -I $L cf/super.raw 0 cf vendor_a >/dev/null && rm cf/super.raw
  fi
}

mnt() { # mnt <image> <dir> [extra opts]: read-only loop mount unless already mounted
  sudo mkdir -p "$2"; mountpoint -q "$2" || sudo mount -o loop,ro${3:+,$3} "$1" "$2"
}
apex_payload() { # apex_payload <apex file> <outdir>: unzip an APEX's apex_payload.img (needs a mounted source)
  [ -s "$2/apex_payload.img" ] || { mkdir -p "$2"; unzip -o -q "$1" apex_payload.img -d "$2"; }
}
mounts() {
  sudo modprobe erofs || true
  for p in system_a system_ext_a product_a vendor_a; do mnt $D/super/$p.img /mnt/gb/$p; done        # EROFS
  for p in system system_ext product vendor; do mnt $E/super/$p.img /mnt/emu/$p noload; done     # ext4
  mnt $D/cf/vendor_a.img /mnt/cf/vendor                                                            # EROFS
  mnt $D/kukui/vendor.img /mnt/kukui/vendor                                                        # EROFS
  apex_payload /mnt/cf/vendor/apex/com.google.cf.vulkan.apex $D/cf/vk_apex
  mnt $D/cf/vk_apex/apex_payload.img /mnt/cf/vk noload
  apex_payload /mnt/emu/system/system/apex/com.android.runtime.apex $D/emu/rt_apex
  mnt $D/emu/rt_apex/apex_payload.img /mnt/emu/rt noload
  mount | awk '$3 ~ /^\/mnt\/(gb|emu|cf)\//{print $3, $5}'
}

case "${1:-all}" in
  deps) deps;; fetch) fetch;; tools) tools;; unpack) unpack;; mount) mounts;;
  all) deps; fetch; tools; unpack; mounts;;
  *) sed -n '2,9p' "$0"; exit 1;;
esac
