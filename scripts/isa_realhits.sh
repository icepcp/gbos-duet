#!/bin/bash
# isa_realhits.sh <elf>: like unguarded.sh (LSE/LDAPR without the outline-atomics "cbz w16" guard just before), but
# counts only hits whose 3 neighbours on each side all decode: the rest are data embedded in .text (Chrome, cronet,
# libjxl: dozens of "hits" that are bytes, not code). Prints "<count> <kind:count ...>".
aarch64-linux-gnu-objdump -d --no-show-raw-insn "$1" 2>/dev/null | awk -F'\t' 'NF>=2{ n++; m[n]=$2" "$3 }
END{ for(i=4;i<=n-3;i++){ split(m[i],a," "); x=a[1];
  if (x ~ /^(cas[al]*[bh]?|ld(add|clr|eor|set|smax|smin|umax|umin)[al]*[bh]?|st(add|clr|eor|set|smax|smin|umax|umin)l?[bh]?|swp[al]*[bh]?|ldapr[bh]?|ldapur[a-z]*)$/) {
    if (m[i-1] ~ /^cbz w16/ || m[i-2] ~ /^cbz w16/) continue; bad=0
    for(j=i-3;j<=i+3;j++) if (m[j] ~ /^\.inst|^udf/) bad=1
    if(!bad){c++; k[x]++} } }
  s=""; for(x in k) s=s x":"k[x]" "; print c+0, s }'
