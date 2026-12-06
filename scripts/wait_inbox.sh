#!/bin/bash
# wait_inbox.sh [timeout s, default 7 days]: wait until the user copies something new into build/duet-logs/ (boot
# folders from GBOS-LOGS, answers.txt, ...), then list what's new and exit 0. Run in the background after a request
# went out with notify.py, so a reply wakes the session. Waits until the copy has been quiet for 60 s (scp of a
# folder takes a while). Exit 1 on timeout.
I=~/gbos-duet/build/duet-logs; mkdir -p $I; t=${1:-604800}; s=$(date +%s)
snap() { (cd $I && find . -type f -printf '%P %s %T@\n' | sort); }
base=$(snap)
while [ $(( $(date +%s) - s )) -lt $t ]; do
  sleep 30
  now=$(snap)
  if [ "$now" != "$base" ]; then
    last=$now; sleep 60; now=$(snap)
    [ "$now" = "$last" ] || continue          # still copying
    echo "new in build/duet-logs:"; comm -13 <(echo "$base") <(echo "$now") | awk '{print "  " $1}' | sed 's#/[^/]*$#/#' | sort -u | head -40
    exit 0
  fi
done
echo "nothing new after $t s" >&2; exit 1
