#!/usr/bin/env python3
# jarnat.py <jar> <class-prefix>: native methods (class, name, descriptor) of classes under a prefix, dex-style class names
import sys, zipfile, struct

def natives(b):
    o = 10; cp = [None]; n = struct.unpack_from('>H', b, 8)[0]; i = 1
    while i < n:
        t = b[o]
        if t == 1:
            ln = struct.unpack_from('>H', b, o + 1)[0]; cp.append(b[o + 3:o + 3 + ln].decode('utf-8', 'replace')); o += 3 + ln
        elif t in (3, 4): cp.append(None); o += 5
        elif t in (5, 6): cp += [None, None]; o += 9; i += 1
        elif t in (7, 8, 16, 19, 20): cp.append(struct.unpack_from('>H', b, o + 1)[0]); o += 3
        elif t in (9, 10, 11, 12, 17, 18): cp.append(None); o += 5
        elif t == 15: cp.append(None); o += 4
        else: raise ValueError(t)
        i += 1
    this = cp[cp[struct.unpack_from('>H', b, o + 2)[0]]]
    o += 6; ni = struct.unpack_from('>H', b, o)[0]; o += 2 + 2 * ni
    def skip_members(o, keep):
        cnt = struct.unpack_from('>H', b, o)[0]; o += 2; out = []
        for _ in range(cnt):
            acc, nm, ds, ac = struct.unpack_from('>4H', b, o); o += 8
            for _ in range(ac):
                ln = struct.unpack_from('>I', b, o + 2)[0]; o += 6 + ln
            if keep and acc & 0x100: out.append((cp[nm], cp[ds]))
        return o, out
    o, _ = skip_members(o, False)
    o, ms = skip_members(o, True)
    return this, ms

z = zipfile.ZipFile(sys.argv[1]); pfx = sys.argv[2]
for n in sorted(z.namelist()):
    if n.startswith(pfx) and n.endswith('.class'):
        c, ms = natives(z.read(n))
        for nm, ds in ms: print('native\tL%s;\t%s\t%s' % (c, nm, ds))
