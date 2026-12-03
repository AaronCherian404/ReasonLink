#!/usr/bin/env python3
"""Edit the board's initramfs without rebuilding its root file system (2026-12-03).

  image_tool.py extract <linux.bin> <out.cpio>
      Find the gzip-compressed initramfs inside an ESP linux.bin (OpenSBI
      fw_payload with the kernel Image) and write it uncompressed (newc cpio).
  image_tool.py edit <in.cpio> <out.cpio> [ops...]
      --move OLD NEW          rename an entry (keeps its data, mode, owner)
      --dir PATH MODE         add a directory (octal mode, e.g. 755)
      --file PATH SRC MODE    add or replace a regular file with SRC's bytes
  image_tool.py list <in.cpio>

Paths are archive paths without a leading slash (opt/drivers/opendla.ko).
Every other entry (device nodes, symlinks, owners, modes) is copied unchanged.
The new cpio becomes the kernel's CONFIG_INITRAMFS_SOURCE (board/ops/build_image.sh).
"""
import sys, zlib

FIELDS = ['ino', 'mode', 'uid', 'gid', 'nlink', 'mtime', 'filesize', 'devmajor', 'devminor',
          'rdevmajor', 'rdevminor', 'namesize', 'check']


def pad4(n):
    return (4 - n % 4) % 4


def parse(b):
    out, o = [], 0
    while True:
        if b[o:o + 6] != b'070701':
            raise SystemExit(f'bad cpio magic at {o}')
        h = {k: int(b[o + 6 + 8 * i:o + 14 + 8 * i], 16) for i, k in enumerate(FIELDS)}
        o += 110
        name = b[o:o + h['namesize'] - 1].decode()
        o += h['namesize'] + pad4(110 + h['namesize'])
        data = b[o:o + h['filesize']]
        o += h['filesize'] + pad4(h['filesize'])
        if name == 'TRAILER!!!':
            return out
        out.append([name, h, data])


def write(entries, path):
    parts = []
    def emit(name, h, data):
        nb = name.encode() + b'\0'
        h = dict(h, namesize=len(nb), filesize=len(data))
        hdr = b'070701' + b''.join(b'%08X' % h[k] for k in FIELDS)
        parts.append(hdr + nb + b'\0' * pad4(110 + len(nb)) + data + b'\0' * pad4(len(data)))
    for name, h, data in entries:
        emit(name, h, data)
    emit('TRAILER!!!', {**dict.fromkeys(FIELDS, 0), 'nlink': 1}, b'')
    blob = b''.join(parts)
    blob += b'\0' * pad4(len(blob))
    open(path, 'wb').write(blob)


def extract(linux_bin, out):
    b = open(linux_bin, 'rb').read()
    o = 0
    while True:
        o = b.find(b'\x1f\x8b\x08', o)
        if o < 0:
            raise SystemExit('no gzip-compressed cpio found')
        try:
            d = zlib.decompressobj(16 + zlib.MAX_WBITS).decompress(b[o:])
            if d.startswith(b'070701') and b'TRAILER!!!' in d:
                open(out, 'wb').write(d)
                print(f'initramfs at offset {o}: {len(d)} bytes, {len(parse(d))} entries -> {out}')
                return
        except zlib.error:
            pass
        o += 1


def edit(src, dst, ops):
    entries = parse(open(src, 'rb').read())
    by = {e[0].lstrip('/'): e for e in entries}
    ino = max(e[1]['ino'] for e in entries) + 1
    i = 0
    while i < len(ops):
        op = ops[i]
        if op == '--move':
            old, new = ops[i + 1], ops[i + 2]
            e = by.pop(old)
            e[0] = new
            by[new] = e
            i += 3
        elif op == '--dir':
            path, mode = ops[i + 1], int(ops[i + 2], 8)
            if path not in by:
                h = {**dict.fromkeys(FIELDS, 0), 'ino': ino, 'mode': 0o040000 | mode, 'nlink': 2}
                ino += 1
                e = [path, h, b'']
                entries.append(e)
                by[path] = e
            i += 3
        elif op == '--file':
            path, f, mode = ops[i + 1], ops[i + 2], int(ops[i + 3], 8)
            data = open(f, 'rb').read()
            if path in by:
                by[path][2] = data
                by[path][1]['mode'] = 0o100000 | mode
            else:
                h = {**dict.fromkeys(FIELDS, 0), 'ino': ino, 'mode': 0o100000 | mode, 'nlink': 1}
                ino += 1
                e = [path, h, data]
                entries.append(e)
                by[path] = e
            i += 4
        else:
            raise SystemExit(f'unknown op {op}')
    # parents before children (gen_init_cpio order is not required by the kernel,
    # but a directory must exist before files are created in it)
    entries = [e for e in entries if e[0].lstrip('/') in by and by[e[0].lstrip('/')] is e]
    entries.sort(key=lambda e: e[0].lstrip('/').count('/'))
    write(entries, dst)
    print(f'{dst}: {len(entries)} entries')


if __name__ == '__main__':
    a = sys.argv
    if len(a) >= 4 and a[1] == 'extract':
        extract(a[2], a[3])
    elif len(a) >= 4 and a[1] == 'edit':
        edit(a[2], a[3], a[4:])
    elif len(a) == 3 and a[1] == 'list':
        for name, h, data in parse(open(a[2], 'rb').read()):
            print(f"{h['mode']:07o} {h['uid']:4d} {h['gid']:4d} {len(data):9d} {name}")
    else:
        print(__doc__)
        sys.exit(2)
