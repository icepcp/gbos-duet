#!/bin/bash
# duet-logs.sh: runs ON THE DUET, in ChromeOS, after a failed Googlebook USB boot (see docs/duet-usb.md).
#
# Collects what the failed boot left behind into Downloads/gbos-logs-<time>/, plus a .tar.gz of it:
#   - pstore (console-, dmesg-, pmsg-ramoops): the failed boot's kernel console, its full kernel log (written on a
#     panic or reboot) and Android's log. The firmware keeps them in RAM across a warm reboot.
#   - kernel crash reports that ChromeOS's crash reporter moved out of pstore (/var/spool/crash/kernel.*).
#   - the firmware event log (reset reasons: software reboot, watchdog, crash), the firmware log of this boot,
#     vboot state (crossystem), board/SKU, ChromeOS version, and the partition table of any USB disk.
#   - the newest two boot folders from the stick's GBOS-LOGS partition (kernel log and logcat of each Googlebook
#     boot, kept by the image itself; needs the stick plugged in).
#   - summary.txt: the parts that matter, short enough to open in the Files app and paste into a chat.
#
# Needs root. Recent ChromeOS blocks sudo in the crosh shell tab ("no new privileges"), so run it on the
# developer console: Ctrl+Alt+Forward (top-row key 2), log in as chronos, then
#   sudo bash ~chronos/user/Downloads/duet-logs.sh
# Run it in the FIRST ChromeOS boot after the failure, signed in on the desktop: the next boot replaces pstore.
# For testing elsewhere: OUT_BASE=<dir> (where the folder goes), PSTORE=<dir>, CRASH=<dir>, STICKLOGS=<dir>.
set -u
PSTORE=${PSTORE:-/sys/fs/pstore}; CRASH=${CRASH:-/var/spool/crash}

if [ "$(id -u)" != 0 ]; then
  if [ ! -f "$0" ]; then echo "duet-logs: needs root: pipe it to 'sudo bash', not 'bash'" >&2; exit 1; fi
  sudo bash "$0" "$@" && exit 0
  echo "duet-logs: couldn't get root. ChromeOS blocks sudo in the crosh shell tab: use the developer console" >&2
  echo "(Ctrl+Alt+Forward, log in as chronos) and run: sudo bash ~chronos/user/Downloads/duet-logs.sh" >&2
  exit 1
fi

ts=$(date +%Y%m%d-%H%M%S)
if [ -n "${OUT_BASE:-}" ]; then base=$OUT_BASE
elif [ -d /home/chronos/user/MyFiles/Downloads ]; then base=/home/chronos/user/MyFiles/Downloads
elif [ -d /home/chronos/user/Downloads ]; then base=/home/chronos/user/Downloads
else base=/usr/local; echo "duet-logs: nobody is signed in, so no Downloads folder; using /usr/local" >&2; fi
d=$base/gbos-logs-$ts
mkdir -p "$d/pstore" && cd "$d" || exit 1
S=summary.txt
sec() { printf '\n===== %s =====\n' "$1" >> $S; }
run() { "$@" 2>&1 || true; } # run, keep output and errors, never stop

# --- collect
cp "$PSTORE"/* pstore/ 2>/dev/null
run ls -la "$PSTORE" > pstore-ls.txt
cp "$CRASH"/kernel.* . 2>/dev/null
run ls -la "$CRASH" > crash-ls.txt
: > eventlog.txt; command -v elogtool >/dev/null && run elogtool list > eventlog.txt
grep -q '|' eventlog.txt || run mosys eventlog list >> eventlog.txt   # older ChromeOS: mosys
run cat /sys/firmware/log > fwlog-this-boot.txt
{ for k in dev_boot_usb dev_boot_signed_only dev_boot_altfw devsw_cur mainfw_type mainfw_act fwid ro_fwid fw_tried fw_result; do
    echo "$k=$(crossystem $k 2>/dev/null)"; done; } > crossystem.txt
tr '\0' ' ' < /proc/device-tree/compatible > board.txt 2>/dev/null; echo >> board.txt
grep -E 'CHROMEOS_RELEASE_(VERSION|BOARD|CHROME_MILESTONE)' /etc/lsb-release >> board.txt 2>/dev/null
# ramoops as set up by the firmware: if a record is missing (e.g. no dmesg-ramoops), these say whether it could
# have been there. crash_reporter's own log says whether it took a record out of pstore at boot.
{ for f in /sys/module/ramoops/parameters/*; do [ -e "$f" ] && echo "${f##*/}=$(cat "$f" 2>/dev/null)"; done
  for n in /proc/device-tree/reserved-memory/ramoops*; do [ -d "$n" ] || continue; echo "--- $n"
    for p in "$n"/*; do echo "${p##*/}=$(od -An -tx1 "$p" 2>/dev/null | tr -s ' \n' ' ')"; done; done
} > ramoops.txt
grep -a -h -i -E 'crash_reporter|crash-reporter|pstore|ramoops' /var/log/messages* 2>/dev/null | tail -n 60 > crash-reporter.txt
{ run lsblk -o NAME,SIZE,TYPE,RM,PARTLABEL,LABEL,FSTYPE,MOUNTPOINT
  for b in /sys/block/sd*; do [ -e "$b" ] || continue; echo; echo "--- /dev/${b##*/}"; run cgpt show "/dev/${b##*/}"; done
} > disks.txt
# The stick's GBOS-LOGS partition (ext4 since boot 7, FAT32 before): Googlebook keeps every boot's kernel log and
# logcat there. The Files app usually has it mounted already; otherwise mount it read-only here (noload: no journal
# replay, nothing written). If it has no boot folder, keep a raw copy of it for forensics (boots 5 and 6 lost theirs).
rmount() { # device, mount point: read-only, whatever the filesystem
  case "$(blkid -o value -s TYPE "$1" 2>/dev/null)" in
    ext4) mount -t ext4 -o ro,noload "$1" "$2" ;; vfat) mount -t vfat -o ro "$1" "$2" ;; *) return 1 ;; esac 2>/dev/null; }
L=${STICKLOGS:-}; lmnt=; dev=
if [ -z "$L" ]; then
  dev=$(blkid -L GBOS-LOGS 2>/dev/null || true)
  if [ -n "$dev" ]; then
    L=$(awk -v d="$dev" '$1 == d {print $2; exit}' /proc/mounts)
    if [ -z "$L" ]; then lmnt=/tmp/gbos-logs-ro; mkdir -p $lmnt
      rmount "$dev" $lmnt && L=$lmnt || lmnt=; fi
  fi
fi
if [ -n "$L" ] && [ -d "$L" ]; then
  mkdir -p stick-logs; run ls -la "$L" > stick-logs/ls.txt
  for b in $(ls -d "$L"/boot-* 2>/dev/null | sort | tail -n 2); do cp -r "$b" stick-logs/; done
  [ -n "$lmnt" ] && umount $lmnt
fi
if [ -n "$dev" ] && ! ls -d stick-logs/boot-* >/dev/null 2>&1 && command -v zstd >/dev/null; then
  dd if="$dev" bs=4M status=none | zstd -q -T0 -3 > gbos-logs-partition.img.zst
fi
# The small copy on the stick's metadata partition (Android's /metadata, ext4): the newest boot's steps, probes,
# kernel log and logcat warnings, kept there as a control while GBOS-LOGS is under suspicion.
mdev=$(blkid -L metadata 2>/dev/null || true); mmnt=
if [ -n "$mdev" ]; then
  Mt=$(awk -v d="$mdev" '$1 == d {print $2; exit}' /proc/mounts)
  if [ -z "$Mt" ]; then mmnt=/tmp/gbos-meta-ro; mkdir -p $mmnt; rmount "$mdev" $mmnt && Mt=$mmnt || mmnt=; fi
  if [ -n "$Mt" ]; then
    mkdir -p metadata-copy; run ls -laR "$Mt" > metadata-copy/ls.txt
    for md in gbos-logs gbos-logs.prev; do [ -d "$Mt/$md" ] && cp -r "$Mt/$md" metadata-copy/; done
  fi
  [ -n "$mmnt" ] && umount $mmnt
fi

# --- summary
: > $S
echo "gbos duet-logs $ts" >> $S
sec "board, ChromeOS"; cat board.txt >> $S
sec "vboot (crossystem)"; cat crossystem.txt >> $S
sec "pstore"; cat pstore-ls.txt >> $S
if ! ls pstore/* >/dev/null 2>&1; then
  echo "(empty: the USB boot's kernel didn't get to set up pstore, the Duet was powered off since, or this" >> $S
  echo " isn't the first ChromeOS boot after the failure)" >> $S
fi
sec "kernel crash reports (/var/spool/crash)"; ls kernel.* >> $S 2>/dev/null || echo "(none)" >> $S
sec "firmware event log, last 25"; tail -n 25 eventlog.txt >> $S
for f in pstore/console-ramoops*; do [ -e "$f" ] || continue
  sec "$f, last 80 lines"; tail -n 80 "$f" >> $S; done
for f in pstore/dmesg-ramoops* kernel.*kcrash; do [ -e "$f" ] || continue
  sec "$f: errors and milestones"
  grep -a -i -E 'panic|oops|BUG|Unable to|Internal error|watchdog|reboot|first.stage|init: |Kernel command line|Linux version|fail|error|timed out|not found' "$f" | tail -n 80 >> $S
  sec "$f, last 40 lines"; tail -n 40 "$f" >> $S; done
for f in pstore/pmsg-ramoops*; do [ -e "$f" ] || continue
  sec "$f (Android log, text only), last 60 lines"
  tr -c '[:print:]\n' '\n' < "$f" | grep -a -E '.{12,}' | tail -n 60 >> $S; done
sec "ramoops settings"; cat ramoops.txt >> $S
sec "crash_reporter about pstore, last 15"; grep -a -i -E 'kernel|pstore|ramoops' crash-reporter.txt | tail -n 15 >> $S
sec "USB disks"; grep -E 'KERN-A|Label|sd[a-z] ' disks.txt | head -n 20 >> $S
for f in metadata-copy/gbos-logs/steps.txt metadata-copy/gbos-logs/probes.txt metadata-copy/gbos-logs.prev/steps.txt \
  metadata-copy/gbos-logs.prev/probes.txt; do [ -e "$f" ] && { sec "$f"; cat "$f" >> $S; }; done
sec "stick logs (GBOS-LOGS)"
[ -e gbos-logs-partition.img.zst ] && echo "(no boot folder: raw copy of the partition in gbos-logs-partition.img.zst)" >> $S
if [ ! -d stick-logs ]; then echo "(not found: is the stick plugged in? Images before Dec 6 don't have the partition)" >> $S
else
  ls stick-logs >> $S
  b=$(ls -d stick-logs/boot-* 2>/dev/null | sort | tail -n 1)
  if [ -n "$b" ]; then
    sec "$b: info"; cat "$b/info.txt" >> $S 2>/dev/null
    if [ -e "$b/props-boot-completed.txt" ]; then echo "Android reported boot completed." >> $S
    else echo "Android never reported boot completed." >> $S; fi
    ls "$b" >> $S
    [ -e "$b/probes.txt" ] && { sec "$b/probes.txt"; cat "$b/probes.txt" >> $S; }
    if [ -e "$b/kernel.txt" ]; then
      sec "$b/kernel.txt: errors and milestones, last 60"
      grep -a -i -E 'panic|oops|BUG|Unable to|Internal error|watchdog|reboot|Linux version|fail|error|timed out|not found|init: ' \
        "$b/kernel.txt" | tail -n 60 >> $S
      sec "$b/kernel.txt, last 30 lines"; tail -n 30 "$b/kernel.txt" >> $S
    fi
    lc=$(ls -r "$b"/logcat.txt.[0-9]* 2>/dev/null; [ -e "$b/logcat.txt" ] && echo "$b/logcat.txt")
    if [ -n "$lc" ]; then
      sec "$b logcat: crashes and fatal errors, last 60"
      cat $lc | grep -a -E ' F |FATAL EXCEPTION|AndroidRuntime|DEBUG   :|beginning of crash|ANR in|Fatal signal' | tail -n 60 >> $S
      sec "$b logcat, last 40 lines"; cat $lc | tail -n 40 >> $S
    fi
  fi
fi

# --- hand over to the signed-in user
cd "$base" && tar czf "gbos-logs-$ts.tar.gz" "gbos-logs-$ts"
chown -R chronos:chronos "$d" "$base/gbos-logs-$ts.tar.gz" 2>/dev/null; chmod -R a+rX "$d" 2>/dev/null
echo
echo "Saved to $d (and gbos-logs-$ts.tar.gz next to it)."
echo "pstore files: $(ls "$d/pstore" 2>/dev/null | tr '\n' ' ')"
echo "stick logs: $(ls "$d/stick-logs" 2>/dev/null | grep '^boot-' | tr '\n' ' ')"
echo "To share: open Files > Downloads > gbos-logs-$ts > summary.txt, select all, copy, and paste it into the chat;"
echo "or send the .tar.gz (scp works from here or from crosh)."
exit 0
