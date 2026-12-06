#!/usr/bin/env python3
"""symcheck.py <elf> <libdir>... : static dynamic-link check for an Android ELF on the host.

Resolves DT_NEEDED breadth-first the way bionic's linker does (first hit in the given search
dirs, in order, wins; each soname loads once), then checks that every undefined, non-weak
dynamic symbol of every loaded object is defined by some loaded object. Prints the load list
(which file each soname came from) and the unresolved symbols per object.

Use it before a boot cycle to catch Rust dylib toolchain-hash mismatches (mica vs emulator
libstd) and missing libraries. Needs readelf (binutils); run with sudo if the mounts need it.
Exit code 1 if anything is missing or unresolved.
"""
import os, subprocess, sys
from collections import deque


def readelf(args, path):
    return subprocess.run(['readelf', '-W'] + args + [path], capture_output=True, text=True).stdout


def needed(path):
    out = []
    for line in readelf(['-d'], path).splitlines():
        if '(NEEDED)' in line:
            out.append(line.split('[', 1)[1].split(']', 1)[0])
    return out


def dynsyms(path):
    """-> (defined set, undefined-strong set). Versions (@LIBC etc.) are stripped."""
    d, u = set(), set()
    for line in readelf(['--dyn-syms'], path).splitlines():
        # bionic's IFUNCs (memcpy, strlen...) print as "<OS specific>: 10" (two fields) in binutils 2.38
        f = line.replace('<OS specific>: 10', 'IFUNC').split()
        if len(f) < 8 or not f[0].rstrip(':').isdigit():
            continue
        bind, ndx, name = f[4], f[6], f[7].split('@')[0]
        if not name or f[3] in ('SECTION', 'FILE'):
            continue
        if ndx == 'UND':
            if bind != 'WEAK':
                u.add(name)
        elif bind in ('GLOBAL', 'WEAK', 'GNU_UNIQUE'):
            d.add(name)
    return d, u


def main():
    if len(sys.argv) < 3:
        sys.exit(__doc__)
    root, dirs = sys.argv[1], sys.argv[2:]
    loaded, order, missing = {}, [], []
    q = deque([(os.path.basename(root), root, None)])
    while q:
        so, path, parent = q.popleft()
        if so in loaded:
            continue
        if path is None:
            path = next((os.path.join(d, so) for d in dirs if os.path.exists(os.path.join(d, so))), None)
            if path is None:
                missing.append((so, parent)); loaded[so] = None; continue
        loaded[so] = path; order.append(so)
        for n in needed(path):
            q.append((n, None, so))
    defs, undefs = {}, {}
    for so in order:
        defs[so], undefs[so] = dynsyms(loaded[so])
    alldefs = set().union(*defs.values())
    bad = 0
    print('== load order')
    for so in order:
        print(f'  {so:40} {loaded[so]}')
    for so, parent in missing:
        print(f'MISSING {so} (needed by {parent})'); bad += 1
    print('== unresolved symbols')
    for so in order:
        miss = sorted(undefs[so] - alldefs)
        if miss:
            bad += 1
            print(f'  {so}: {len(miss)} unresolved, e.g.')
            for s in miss[:5]:
                print(f'      {s}')
    print('OK' if not bad else f'{bad} problem(s)')
    sys.exit(1 if bad else 0)


if __name__ == '__main__':
    main()
