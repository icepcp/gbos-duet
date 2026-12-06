#!/usr/bin/env python3
# dexnat.py <apk> <class-prefix>: list methods (native flag, class, name, proto) of classes under a prefix, from every classes*.dex
import sys, zipfile, struct

def uleb(b, o):
    r = s = 0
    while True:
        x = b[o]; o += 1; r |= (x & 0x7f) << s; s += 7
        if x < 0x80: return r, o

def mutf8(b, o):
    n, o = uleb(b, o); e = b.index(0, o); return b[o:e].decode('utf-8', 'replace')

def parse(d, pfx):
    hdr = struct.unpack_from('<8I', d, 0x38)
    sid_n, sid_o, tid_n, tid_o, pid_n, pid_o, fid_n, fid_o = hdr
    mid_n, mid_o, cd_n, cd_o = struct.unpack_from('<4I', d, 0x58)
    S = lambda i: mutf8(d, struct.unpack_from('<I', d, sid_o + 4 * i)[0])
    T = lambda i: S(struct.unpack_from('<I', d, tid_o + 4 * i)[0])
    def P(i):
        shorty, ret, par = struct.unpack_from('<3I', d, pid_o + 12 * i)
        args = []
        if par:
            n = struct.unpack_from('<I', d, par)[0]
            args = [T(struct.unpack_from('<H', d, par + 4 + 2 * k)[0]) for k in range(n)]
        return '(' + ''.join(args) + ')' + T(ret)
    def M(i):
        c, p, nm = struct.unpack_from('<HHI', d, mid_o + 8 * i)
        return T(c), S(nm), P(p)
    out = []
    for k in range(cd_n):
        ci, af, sup, ifs, src, ann, cdat, sv = struct.unpack_from('<8I', d, cd_o + 32 * k)
        cname = T(ci)
        if not cname.startswith(pfx) or not cdat: continue
        o = cdat
        sf, o = uleb(d, o); inf, o = uleb(d, o); dm, o = uleb(d, o); vm, o = uleb(d, o)
        for _ in range(sf + inf):
            _, o = uleb(d, o); _, o = uleb(d, o)
        for cnt in (dm, vm):
            idx = 0
            for _ in range(cnt):
                diff, o = uleb(d, o); acc, o = uleb(d, o); _, o = uleb(d, o)
                idx += diff
                c, n, p = M(idx)
                out.append(('native' if acc & 0x100 else 'java', c, n, p))
    return out

z = zipfile.ZipFile(sys.argv[1]); pfx = sys.argv[2]
rows = set()
for n in z.namelist():
    if n.startswith('classes') and n.endswith('.dex'):
        rows.update(parse(z.read(n), pfx))
for r in sorted(rows): print('\t'.join(r))
