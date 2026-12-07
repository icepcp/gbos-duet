#!/usr/bin/env python3
"""selabel.py fix|check <stage> [<platform root>]: SELinux file labels of the staged partitions against their file_contexts.

Run as root (sepolicy.sh does: sudo python3 -I). Each staged file's label (its security.selinux xattr) must be
the one the combined file_contexts give its on-device path. That is plat + system_ext + product + vendor, the
order init loads them in. The type must also be one the policy declares: a label naming an unknown type makes
the file "unlabeled" on the device (mica's super_partition_utils_exec was one).
  fix    vendor only: set every vendor file's label from the file_contexts, listing each change
  The platform side's file_contexts and CILs come from <platform root> (default <stage>): sepolicy.sh compile
  passes /mnt/emu, which graft.sh copies them from unchanged.
  check  system, system_ext, product and vendor: report every unlabeled file, unknown type and mismatch; exit 1
         if there is any
Permissive mode ignores wrong labels; enforcing breaks on them. Labels were set by hand until Dec 7 and this
found several gone wrong (notes/FINDINGS.md, "SELinux").
"""
import os, re, stat, subprocess, sys, tempfile

PARTS = [  # (staged dir, its path on the device)
    ('system', ''), ('system_ext', '/system_ext'), ('product', '/product'), ('vendor', '/vendor')]
FC = ['system/system/etc/selinux/plat_file_contexts', 'system_ext/etc/selinux/system_ext_file_contexts',
      'product/etc/selinux/product_file_contexts', 'vendor/etc/selinux/vendor_file_contexts']
CIL = ['system/system/etc/selinux/plat_sepolicy.cil', 'system_ext/etc/selinux/system_ext_sepolicy.cil',
       'product/etc/selinux/product_sepolicy.cil', 'vendor/etc/selinux/vendor_sepolicy.cil']
KIND = {stat.S_IFREG: 'file', stat.S_IFDIR: 'dir', stat.S_IFLNK: 'lnk_file', stat.S_IFCHR: 'chr_file',
        stat.S_IFBLK: 'blk_file', stat.S_IFIFO: 'pipe', stat.S_IFSOCK: 'sock_file'}


def walk(stage, part, prefix):
    """(host path, device path, kind, label or None) for every file under a staged partition."""
    root = os.path.join(stage, part)
    for d, dirs, files in os.walk(root):
        for n in [''] + dirs + files if d == root else dirs + files:
            h = os.path.join(d, n) if n else root
            dev = prefix + h[len(root):] or '/'
            try:
                lab = os.getxattr(h, 'security.selinux', follow_symlinks=False).rstrip(b'\0').decode()
            except OSError:
                lab = None
            yield h, dev, KIND[stat.S_IFMT(os.lstat(h).st_mode)], lab


def expected(fc, entries):
    """Device path -> label from file_contexts, by matchpathcon with each file's real type (-m)."""
    out, by_kind = {}, {}
    for _, dev, kind, _ in entries:
        by_kind.setdefault(kind, []).append(dev)
    for kind, paths in by_kind.items():
        for i in range(0, len(paths), 2000):
            r = subprocess.run(['matchpathcon', '-N', '-m', kind, '-f', fc] + paths[i:i + 2000],
                               capture_output=True, text=True, check=True)
            for line in r.stdout.splitlines():
                p, lab = line.rsplit('\t', 1)
                out[p] = lab
    return out


def main():
    mode, stage = sys.argv[1], sys.argv[2]
    plat = sys.argv[3] if len(sys.argv) > 3 else stage
    src = lambda f: os.path.join(stage if f.startswith('vendor/') else plat, f)
    with tempfile.NamedTemporaryFile('w', suffix='.fc') as fc:
        for f in FC:
            fc.write(open(src(f)).read() + '\n')
        fc.flush()
        types = set()
        for f in CIL:
            types.update(re.findall(r'^\(type (\S+)\)', open(src(f)).read(), re.M))
        parts = [p for p in PARTS if mode == 'check' or p[0] == 'vendor']
        bad = 0
        for part, prefix in parts:
            entries = list(walk(stage, part, prefix))
            exp = expected(fc.name, entries)
            changed = 0
            for h, dev, kind, lab in entries:
                want = exp.get(dev)
                if want is None or want == '<<none>>':
                    print('%s: no file_contexts entry' % dev); bad += 1; continue
                if mode == 'fix':
                    if lab != want:
                        os.setxattr(h, 'security.selinux', want.encode() + b'\0', follow_symlinks=False)
                        print('  %s: %s -> %s' % (dev, lab, want)); changed += 1
                    continue
                if lab is None:
                    print('%s: unlabeled (file_contexts: %s)' % (dev, want)); bad += 1
                elif lab != want:
                    print('%s: %s, file_contexts say %s' % (dev, lab, want)); bad += 1
                elif lab.split(':')[2] not in types:
                    print('%s: %s names a type the policy does not declare' % (dev, lab)); bad += 1
            print('%s: %d files%s' % (part, len(entries), ', %d relabeled' % changed if mode == 'fix' else ''))
        if bad:
            print('%d label problem(s)' % bad); sys.exit(1)


main()
