#!/bin/bash
# sepolicy.sh compile|check: our SELinux policy, compiled on the build host (COMPAT #12).
#   compile  vendor.sh's last step. Appends sepolicy/* to the staged vendor policy and its contexts. Writes
#            vendor/etc/selinux/precompiled_sepolicy, then relabels the vendor tree from the file_contexts.
#   check    rebuild.sh's first step. The shipped precompiled_sepolicy must be exactly what the staged CILs
#            compile to, and every staged file in system, system_ext, product and vendor must carry the label the
#            file_contexts give it (scripts/selabel.py).
# Why compile here: init loads vendor's precompiled_sepolicy, never the CILs, as long as its sha256 companions
# match the system side's (they do: we change no platform policy). A CIL edit alone would be ignored.
# The compile is the one init would run, with neverallow checks on. Upstream secilc 3.10 (sources.sh tools)
# reproduces the emulator's own precompiled_sepolicy byte for byte, except two header bits:
# POLICYDB_CONFIG_ANDROID_NETLINK_ROUTE and _GETNEIGH. AOSP's libsepol sets them and upstream's doesn't, so we
# set them after compiling (notes/FINDINGS.md, "SELinux").
set -euo pipefail
ROOT=$HOME/gbos-duet; S=$ROOT/build/stage; SV=$S/vendor; E=$SV/etc/selinux; SECILC=$ROOT/build/host/selinux/secilc
[ -x $SECILC ] || { echo "no $SECILC: run scripts/sources.sh tools" >&2; exit 1; }

# The platform side's policy (system, system_ext, product) is the emulator's, unchanged: graft.sh copies it. compile
# reads it from the mounted emulator image (/mnt/emu), so vendor.sh can run before graft.sh; check reads the staged copy.
compile() { # compile <platform root> <out>: the CILs, in init's order, into a binary policy with Android's header bits
  local v g P=$1/system/system/etc/selinux X=$1/system_ext/etc/selinux R=$1/product/etc/selinux; shift
  v=$(sudo cat $E/plat_sepolicy_vers.txt); g=$(sudo cat $E/genfs_labels_version.txt)
  sudo $SECILC -m -M true -G -O -c 30 $P/plat_sepolicy.cil $P/mapping/$v.cil $P/plat_sepolicy_genfs_$g.cil \
    $X/system_ext_sepolicy.cil $X/mapping/$v.cil $R/product_sepolicy.cil $R/mapping/$v.cil \
    $E/plat_pub_versioned.cil $E/vendor_sepolicy.cil -o "$1" -f /dev/null
  sudo python3 -I - "$1" <<'EOF'
import sys
p = sys.argv[1]; d = bytearray(open(p, 'rb').read())
assert d[:4] == b'\x8c\xff\x7c\xf9' and d[8:16] == b'SE Linux', 'not a kernel policy'
d[23] |= 0xC0   # config (le32 at 20): POLICYDB_CONFIG_ANDROID_NETLINK_ROUTE (1<<31) | _GETNEIGH (1<<30)
open(p, 'wb').write(d)
EOF
}

companions() { # companions <platform root>: the sha256 companions must match the system side's, or init ignores
  local p d     # precompiled_sepolicy
  for p in plat:system/system system_ext:system_ext product:product; do d=${p#*:}; p=${p%%:*}
    sudo cmp -s $E/precompiled_sepolicy.${p}_sepolicy_and_mapping.sha256 $1/$d/etc/selinux/${p}_sepolicy_and_mapping.sha256 \
      || { echo "precompiled_sepolicy.${p}_sepolicy_and_mapping.sha256 differs from $d's: init would not use it" >&2; exit 1; }
  done
}

case "${1:-}" in
compile)
  for f in vendor_file_contexts vendor_service_contexts vendor_property_contexts; do
    sudo tee -a $E/$f < $ROOT/sepolicy/$f >/dev/null; done   # appended in place: the files keep their labels
  sudo tee -a $E/vendor_sepolicy.cil < $ROOT/sepolicy/gbos.cil >/dev/null
  t=$ROOT/build/sepolicy.tmp; sudo rm -f $t; compile /mnt/emu $t
  sudo sh -c "cat $t > $E/precompiled_sepolicy"; sudo rm -f $t
  companions /mnt/emu
  echo "precompiled_sepolicy: $(sudo sha256sum < $E/precompiled_sepolicy | cut -c1-16) (with sepolicy/gbos.cil)"
  echo "relabeling vendor from the file_contexts:"; sudo python3 -I $ROOT/scripts/selabel.py fix $S /mnt/emu ;;
check)
  t=$ROOT/build/sepolicy.tmp; sudo rm -f $t; compile $S $t
  sudo cmp -s $t $E/precompiled_sepolicy || { echo "vendor's precompiled_sepolicy is not what the staged CILs compile to" >&2; exit 1; }
  sudo rm -f $t; companions $S
  sudo grep -q '^(type gbos_exec)$' $E/vendor_sepolicy.cil || { echo "staged vendor policy lacks sepolicy/gbos.cil: run vendor.sh" >&2; exit 1; }
  sudo python3 -I $ROOT/scripts/selabel.py check $S
  echo "SELinux: policy and labels check out" ;;
*) sed -n '2,7p' "$0"; exit 1 ;;
esac
