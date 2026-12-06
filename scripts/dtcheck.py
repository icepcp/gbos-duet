#!/usr/bin/env python3
"""dtcheck.py <dtb> <Image> [<modules dir>]: list the DTB's enabled devices that nothing in our kernel can drive.

QEMU tests can't catch a missing SoC driver, because the virt machine has its own device tree. That's how the first
Duet boot went without the MediaTek interrupt controller (sysirq, CONFIG_MTK_IRQ): no interrupts, no USB, no boot
disk. This checks the real krane DTB against the build instead.

For every enabled node (status absent/"okay" and every ancestor enabled) with a `compatible` property, it looks for
any of its compatible strings in the kernel Image and in the .ko files under <modules dir>. A driver's
of_device_id table holds those strings, so a node whose strings appear nowhere has no driver in this build.

Expect a few harmless hits: nodes that are only data and have no driver (e.g. a codec link that the sound card's
machine driver parses itself, CPU compatibles, simple memory regions). Review the list; don't take it as a
failure list. Exit status: 0 always; the report is for reading.
"""
import os
import re
import struct
import sys


def parse_dtb(path):
    """Minimal flattened-device-tree reader: returns [(node_path, {prop: bytes})] in tree order."""
    b = open(path, 'rb').read()
    magic, _tot, off_struct, off_strings = struct.unpack_from('>IIII', b, 0)
    if magic != 0xd00dfeed:
        sys.exit('%s: not a DTB' % path)
    nodes, stack, i = [], [], off_struct
    while True:
        tok = struct.unpack_from('>I', b, i)[0]; i += 4
        if tok == 1:  # FDT_BEGIN_NODE
            end = b.index(b'\0', i); name = b[i:end].decode(); i = (end + 4) & ~3
            stack.append((name, {})); nodes.append(('/' + '/'.join(n for n, _ in stack[1:]), stack[-1][1]))
        elif tok == 2:  # FDT_END_NODE
            stack.pop()
        elif tok == 3:  # FDT_PROP
            ln, nameoff = struct.unpack_from('>II', b, i); i += 8
            pname = b[off_strings + nameoff:b.index(b'\0', off_strings + nameoff)].decode()
            stack[-1][1][pname] = b[i:i + ln]; i = (i + ln + 3) & ~3
        elif tok == 4:  # FDT_NOP
            pass
        elif tok == 9:  # FDT_END
            return nodes
        else:
            sys.exit('bad DTB token %d' % tok)


def strs(v):
    return [s.decode(errors='replace') for s in v.split(b'\0') if s]


def blob_strings(paths):
    """Every printable run of 4+ bytes in the given files, as one set (like strings(1))."""
    out = set()
    for p in paths:
        for m in re.finditer(rb'[\x20-\x7e]{4,}', open(p, 'rb').read()):
            out.add(m.group().decode())
    return out


def main():
    if len(sys.argv) < 3:
        sys.exit(__doc__)
    dtb, image = sys.argv[1], sys.argv[2]
    kos = []
    if len(sys.argv) > 3:
        for root, _, files in os.walk(sys.argv[3]):
            kos += [os.path.join(root, f) for f in files if f.endswith('.ko')]
    have = blob_strings([image] + kos)
    nodes = parse_dtb(dtb)
    enabled = {}
    missing = []
    for path, props in nodes:
        parent = path.rsplit('/', 1)[0] or '/'
        st = strs(props.get('status', b'okay\0'))
        on = (st[0] if st else 'okay') in ('okay', 'ok') and enabled.get(parent, True)
        enabled[path] = on
        if not on or 'compatible' not in props:
            continue
        comp = strs(props['compatible'])
        if not any(c in have for c in comp):
            missing.append((path, comp))
    print('%s: %d nodes, %d enabled with compatible; no driver string in Image%s for %d:' % (
        os.path.basename(dtb), len(nodes), sum(1 for p, pr in nodes if enabled.get(p) and 'compatible' in pr),
        ' + %d modules' % len(kos) if kos else '', len(missing)))
    for path, comp in missing:
        print('  %-60s %s' % (path, ', '.join(comp)))


if __name__ == '__main__':
    main()
