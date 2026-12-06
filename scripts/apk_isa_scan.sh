#!/bin/bash
# apk_isa_scan.sh [root...]: unguarded ARMv8.1+ instructions (LSE atomics, LDAPR) in the arm64 native
# libraries packed inside APKs, and in standalone .so files, under the given roots (default: the staged
# system, system_ext and product). One line per library with hits: <apk or file> <lib> <count> <kinds> <real>, where
# <real> is isa_realhits.sh's count of those that sit in code rather than data. Real > 0 means it can SIGILL.
# Background: the Duet's Cortex-A73/A53 are ARMv8.0; mica's apps were built for ARMv8.2 (cortex-a55). An app's
# library is only loaded when the app takes that code path, which can depend on server-side flags: SystemUI's
# TFLite (164 hits) ran only after Wi-Fi brought Google's flags (boot 7). QEMU's TCG cortex-a72 can't be
# relied on to reach those paths, so scan statically.
set -u
ROOT=$(cd "$(dirname "$0")/.." && pwd); UG=$ROOT/scripts/unguarded.sh; RH=$ROOT/scripts/isa_realhits.sh
[ $# -gt 0 ] || set -- $ROOT/build/stage/system $ROOT/build/stage/system_ext $ROOT/build/stage/product
T=$(mktemp -d); trap 'rm -rf $T' EXIT
for r in "$@"; do sudo find "$r" -name '*.apk' 2>/dev/null; done | sort > $T/apks
for r in "$@"; do sudo find "$r" -name '*.so' -path '*64*' 2>/dev/null; done | sort > $T/sos
n=0
while read -r a; do
  libs=$(sudo unzip -Z1 "$a" 2>/dev/null | grep -E '^lib/arm64-v8a/.*\.so$') || continue
  for l in $libs; do
    sudo unzip -p "$a" "$l" > $T/l.so 2>/dev/null; n=$((n+1))   # streamed as root into our own file
    o=$($UG $T/l.so); [ -n "$o" ] && printf '%s\t%s\t%s\t%s\n' "${a#$ROOT/}" "$(basename $l)" "$(echo "$o" | cut -f2-)" "$($RH $T/l.so | cut -d' ' -f1)"
  done
done < $T/apks
while read -r f; do
  sudo cat "$f" > $T/f.so 2>/dev/null || continue; n=$((n+1))
  o=$($UG $T/f.so); [ -n "$o" ] && printf '%s\t-\t%s\t%s\n' "${f#$ROOT/}" "$(echo "$o" | cut -f2-)" "$($RH $T/f.so | cut -d' ' -f1)"
done < $T/sos
echo "scanned $n libraries in $(wc -l < $T/apks) APKs and $(wc -l < $T/sos) files" >&2
