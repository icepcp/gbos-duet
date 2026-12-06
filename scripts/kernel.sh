#!/bin/bash
# kernel.sh [fetch|config|build|all]: the Duet kernel. ACK android16-6.12 (the emulator kernel's branch, so the
# Android 17 userspace sees the same kernel ABI, dm-default-key for metadata encryption, etc.) with
# gki_defconfig + kernel/duet.config, built with the host's clang (arm64 host, so no cross toolchain).
# Out: kernel/out/arch/arm64/boot/Image, the krane DTBs, and the ath10k modules (kernel/out/modules/...).
# kernel/patches/*.patch are applied to the ACK tree first (config step).
# Needs Rust: ACK's ashmem (and WrapFD) are Rust drivers, and without /dev/ashmem Android apps crash
# ("Failed to create shared Bitmap!"). `toolchain` installs the rustc ACK pins (build.config.constants) + bindgen.
set -euo pipefail
export PATH=$HOME/.cargo/bin:$PATH
K=~/gbos-duet/kernel; S=$K/ack; O=$K/out
M="make -C $S O=$O ARCH=arm64 LLVM=1 KBUILD_BUILD_USER=gbos KBUILD_BUILD_HOST=gbos-duet -j$(nproc)"
fetch() { [ -d $S/.git ] || git clone --depth 1 -b android16-6.12 https://android.googlesource.com/kernel/common $S; }
toolchain() { # rustc as pinned by ACK (RUSTC_VERSION=1.82.0.p2 -> 1.82.0) + rust-src, bindgen-cli; via official rustup-init
  local v; v=$(sed -n 's/^RUSTC_VERSION=\([0-9.]*[0-9]\)\(\.p[0-9]*\)\{0,1\}$/\1/p' $S/build.config.constants)
  if ! rustc --version 2>/dev/null | grep -q " $v "; then
    local t; t=$(mktemp -d); curl -fsSL -o $t/rustup-init https://static.rust-lang.org/rustup/dist/aarch64-unknown-linux-gnu/rustup-init
    (cd $t && curl -fsSL https://static.rust-lang.org/rustup/dist/aarch64-unknown-linux-gnu/rustup-init.sha256 |
      awk '{print $1"  rustup-init"}' | sha256sum -c --quiet) && chmod +x $t/rustup-init
    $t/rustup-init -y --no-modify-path --profile minimal --default-toolchain $v -c rust-src >/dev/null; rm -rf $t
  fi
  command -v bindgen >/dev/null || cargo install --locked bindgen-cli --version 0.69.5
  $M rustavailable >/dev/null
}
patches() { # kernel/patches/*.patch, each applied once
  local p; for p in $(ls $K/patches/*.patch 2>/dev/null); do
    git -C $S apply --reverse --check $p 2>/dev/null && continue
    git -C $S apply $p && echo "applied $(basename $p)"
  done
}
config() {
  patches
  # Merge the two fragments (gki_defconfig is a savedefconfig-style minimal file), then let olddefconfig work out
  # every default with ARCH_MEDIATEK already on. Not "make gki_defconfig, then merge into that .config": that .config
  # already records "# CONFIG_X is not set" for everything that defaults off without MediaTek (MTK_IRQ, the SoC's
  # interrupt-polarity controller, "default ARCH_MEDIATEK"), and a merge keeps those. The first Duet boot died
  # with no interrupts at all.
  mkdir -p $O
  $S/scripts/kconfig/merge_config.sh -m -O $O $S/arch/arm64/configs/gki_defconfig $K/duet.config >/dev/null
  $M olddefconfig >/dev/null
  # Every option asked for must survive olddefconfig: a missing dependency (or toolchain feature) drops it silently.
  # That's how ashmem went missing: it needs RUST. Checked: everything in duet.config, and everything in gki_defconfig
  # unless duet.config sets the symbol itself, an m became y, or it's on this list of toolchain/debug-only extras
  # (no kCFI/AutoFDO/PAC-in-SCS in clang 14, and no Rust helper inlining across its LLVM and rustc's; no BTF, hence no
  # sched_ext; no KVM; our own CMDLINE and LOCALVERSION).
  local ok_drop="CFI_CLANG AUTOFDO_CLANG UNWIND_PATCH_PAC_INTO_SCS GENDWARFKSYMS MODULE_SCMVERSION DEBUG_INFO_DWARF5
    DEBUG_INFO_COMPRESSED_ZSTD DEBUG_INFO_BTF MODULE_ALLOW_BTF_MISMATCH SCHED_CLASS_EXT PTDUMP_STAGE2_DEBUGFS
    CMDLINE_EXTEND ANDROID_WRAPFD_KUNIT_TEST RUST_INLINE_HELPERS"
  local bad=0 l k; while IFS= read -r l; do
    case "$l" in CONFIG_*=*) grep -qx "$l" $O/.config || { echo "dropped: $l (now: $(grep -E "^(# )?${l%%=*}[= ]" $O/.config || echo unset))"; bad=1; };; esac
  done < $K/duet.config
  while IFS= read -r l; do k=${l%%=*}; k=${k#CONFIG_}
    grep -qx "$l" $O/.config && continue
    grep -qE "^(# )?CONFIG_$k[= ]" $K/duet.config && continue
    [ "${l#*=}" = m ] && grep -qx "CONFIG_$k=y" $O/.config && continue
    case " $(echo $ok_drop) " in *" $k "*) continue;; esac
    echo "gki_defconfig option dropped: $l (now: $(grep -E "^(# )?CONFIG_$k[= ]" $O/.config || echo unset))"; bad=1
  done < <(grep -E '^CONFIG_[A-Z0-9_]+=' $S/arch/arm64/configs/gki_defconfig)
  [ $bad = 0 ] && echo "config ok"
}
build() {
  $M Image dtbs modules 2>&1 | grep -E 'error|warning: .*(undefined|implicit)' | head -20 || true
  [ -s $O/arch/arm64/boot/Image ] || { echo "no Image" >&2; exit 1; }
  rm -rf $O/modules; $M INSTALL_MOD_PATH=$O/modules INSTALL_MOD_STRIP=1 modules_install >/dev/null
  ls -l $O/arch/arm64/boot/Image $O/arch/arm64/boot/dts/mediatek/mt8183-kukui-krane-sku*.dtb
  find $O/modules -name 'ath*.ko'
}
case "${1:-all}" in fetch) fetch; toolchain;; toolchain) toolchain;; config) config;; build) build;; all) fetch; toolchain; config; build;; *) exit 1;; esac
