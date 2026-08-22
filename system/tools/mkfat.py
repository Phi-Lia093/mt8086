#!/usr/bin/env python3
"""Generate mt8086 test disk images.

  mkfat.py fat16 fat16.img    16MB FAT16 volume (HELLO.TXT, TASK1.COM)
  mkfat.py floppy floppy.img  1.44MB FAT12 floppy (FDC.TXT)

Pure-struct byte writer, no external deps. Created for the mt8086
raw ATA/FDC/FAT16 driver milestone.
"""
import struct
import sys

BPB = {}


def make_boot(total, root_entries, fat_size, spc, media, label, fat12, drive_num):
    b = bytearray(512)
    b[0:3] = b"\xEB\x3C\x90"
    b[3:11] = b"MT8086  "
    struct.pack_into("<H", b, 11, 512)            # bytes per sector
    b[13] = spc
    struct.pack_into("<H", b, 14, 1)              # reserved sectors
    b[16] = 2                                      # num FATs
    struct.pack_into("<H", b, 17, root_entries)
    struct.pack_into("<H", b, 19, total)
    b[21] = media
    struct.pack_into("<H", b, 22, fat_size)
    struct.pack_into("<H", b, 24, 18 if fat12 else 63)   # sectors/track
    struct.pack_into("<H", b, 26, 2 if fat12 else 16)    # heads
    struct.pack_into("<I", b, 28, 0)              # hidden sectors
    struct.pack_into("<I", b, 32, 0)              # total sectors 32
    b[36] = drive_num
    b[38] = 0x29
    struct.pack_into("<I", b, 39, 0x1234ABCD)
    b[43:54] = label.ljust(11, b" ")[:11]
    b[54:62] = b"FAT12   " if fat12 else b"FAT16   "
    b[510:512] = b"\x55\xAA"
    return b


def make_entry(name, size, cluster, attr=0x20):
    e = bytearray(32)
    # split "NAME.EXT" into proper 8.3: 8-byte name + 3-byte ext, padded
    base, dot, ext = name.partition(b".")
    name8 = (base + b" " * 8)[:8]
    ext3 = (ext + b" " * 3)[:3]
    e[0:11] = name8 + ext3
    e[11] = attr
    struct.pack_into("<H", e, 26, cluster)
    struct.pack_into("<I", e, 28, size)
    return e


def set_fat12(fat, n, val):
    off = n + (n >> 1)
    if n & 1:
        fat[off] = (fat[off] & 0x0F) | ((val & 0xFF) << 4)
        fat[off + 1] = (val >> 4) & 0xFF
    else:
        fat[off] = val & 0xFF
        fat[off + 1] = (fat[off + 1] & 0xF0) | ((val >> 8) & 0x0F)


def build_image(fname, total, root_entries, fat_size, spc, media, label, fat12,
                drive_num, files):
    reserved, nfats = 1, 2
    rootsecs = (root_entries * 32 + 511) // 512
    data_start = reserved + nfats * fat_size + rootsecs
    root_lba = reserved + nfats * fat_size

    # assign cluster chains
    cl = 2
    chains = []
    entries = []
    for name, content in files.items():
        ncl = max(1, (len(content) + spc * 512 - 1) // (spc * 512))
        chains.append((cl, ncl))
        entries.append(make_entry(name, len(content), cl))
        cl += ncl

    fat = bytearray(fat_size * 512)
    if fat12:
        fat[0], fat[1], fat[2], fat[3] = media, 0xFF, 0xFF, 0xFF
        for start, n in chains:
            for i in range(n):
                cur = start + i
                nxt = (cur + 1) if i < n - 1 else 0xFFF
                set_fat12(fat, cur, nxt)
    else:
        struct.pack_into("<H", fat, 0, 0xFFF8)
        struct.pack_into("<H", fat, 2, 0xFFFF)
        for start, n in chains:
            for i in range(n):
                cur = start + i
                nxt = (cur + 1) if i < n - 1 else 0xFFFF
                struct.pack_into("<H", fat, cur * 2, nxt)

    img = bytearray(total * 512)
    img[0:512] = make_boot(total, root_entries, fat_size, spc, media,
                           label, fat12, drive_num)
    for i in range(nfats):
        base = (reserved + i * fat_size) * 512
        img[base:base + len(fat)] = fat

    for i, e in enumerate(entries):
        off = (root_lba + i // (512 // 32)) * 512 + (i % (512 // 32)) * 32
        img[off:off + 32] = e

    for (name, content), (start, _n) in zip(files.items(), chains):
        lba = data_start + (start - 2) * spc
        img[lba * 512:lba * 512 + len(content)] = content

    with open(fname, "wb") as f:
        f.write(img)
    print(f"{fname}: {total} sectors, {cl - 2} clusters, "
          f"{'FAT12' if fat12 else 'FAT16'}")


def fat16():
    total = 32768
    spc = 1
    root_entries = 512
    rootsecs = root_entries * 32 // 512
    # smallest FAT holding (clusters + 2) entries
    fat_size = 1
    while True:
        data_start = 1 + 2 * fat_size + rootsecs
        clusters = (total - data_start) // spc
        if 256 * fat_size >= clusters + 2:
            break
        fat_size += 1
    hello = (b"Hello from mt8086 FAT16!\r\n" * 120)  # 3480 bytes, 7 clusters
    files = {b"HELLO.TXT": hello}
    # coreutils: every *.bin in ../coreutils becomes <NAME>.COM
    # (sources are *.asm for NASM programs and *.c for bcc programs)
    import os
    utils_dir = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "coreutils")
    for fn in sorted(os.listdir(utils_dir)):
        if not fn.endswith(".bin"):
            continue
        name = fn[:-4].upper() + ".COM"
        try:
            with open(os.path.join(utils_dir, fn), "rb") as f:
                files[name.encode()] = f.read()
        except OSError:
            pass
    build_image("fat16.img", total, root_entries, fat_size, spc, 0xF8,
                b"MT8086FAT16", False, 0x80, files)


def floppy():
    total = 2880
    spc = 1
    root_entries = 224
    fat_size = 9
    content = b"FDC + FAT12 read OK\r\n"
    build_image("floppy.img", total, root_entries, fat_size, spc, 0xF0,
                b"MT8086FLOP", True, 0x00,
                {b"FDC.TXT": content})


if __name__ == "__main__":
    kind = sys.argv[1] if len(sys.argv) > 1 else "all"
    if kind == "fat16":
        fat16()
    elif kind == "floppy":
        floppy()
    elif kind == "all":
        fat16()
        floppy()
    else:
        sys.exit("usage: mkfat.py [fat16|floppy|all]")
