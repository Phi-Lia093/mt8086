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


def com_task1():
    """TASK1.COM: entry at 0x100 (PSP convention). Moves to row 12,
    prints a message, then prints 8 '#' on row 13, col = 8-bl, with a
    20-tick (200ms) blocking sleep between each, then exits. Counter is
    BX (byte-alias BL), never CX/DX, and the task repositions with
    SYS_GOTO_XY before every char."""
    code = bytearray()
    code += b"\xB4\x07"              # mov ah, 7        SYS_GOTO_XY
    code += b"\xB0\x0C"              # mov al, 12       row
    code += b"\xB1\x00"              # mov cl, 0        col
    code += b"\xCD\x30"              # int 0x30
    code += b"\xB4\x02"              # mov ah, 2        SYS_PUTS
    code += b"\xBE\x00\x00"          # mov si, msg      (patched)
    code += b"\xCD\x30"              # int 0x30
    code += b"\xBB\x08\x00"          # mov bx, 8        iteration counter
    loop_start = 0x100 + len(code)
    code += b"\xB4\x07"              # mov ah, 7        SYS_GOTO_XY
    code += b"\xB0\x0D"              # mov al, 13       row
    code += b"\xB1\x08"              # mov cl, 8
    code += b"\x28\xD9"              # sub cl, bl       col = 8 - bl (28=dest r/m, D9=cl,bl)
    code += b"\xCD\x30"              # int 0x30
    code += b"\xB4\x03"              # mov ah, 3        SYS_PRINT_CHAR
    code += b"\xB0\x23"              # mov al, '#'
    code += b"\xCD\x30"              # int 0x30
    code += b"\xB4\x04"              # mov ah, 4        SYS_SLEEP
    code += b"\xB9\x14\x00"          # mov cx, 20       ticks
    code += b"\xCD\x30"              # int 0x30
    code += b"\x4B"                  # dec bx
    jnz_off = 0x100 + len(code)
    disp = loop_start - (jnz_off + 2)
    assert -128 <= disp <= 127, disp
    code += bytes([0x75, disp & 0xFF])   # jnz loop
    code += b"\xB4\x00"              # mov ah, 0        SYS_EXIT
    code += b"\xCD\x30"              # int 0x30
    msg = b"TASK1.COM from FAT16 OK\r\n\x00"
    off = 0x100 + len(code)          # msg offset in segment
    idx = code.index(b"\xBE\x00\x00")    # mov si, imm16
    struct.pack_into("<H", code, idx + 1, off)
    return bytes(code) + msg


def com_task2():
    """TASK2.COM: CPU-bound spinner (never yields) - proves PREEMPTION.
    Holds the digit in DL (untouched by syscalls). Each loop iteration
    spins 20000 cycles (no syscall - only IRQ0 can take the CPU away),
    then prints the digit at row 15, col = digit-'0' (a left-to-right
    sweep 0..9), so its progress is visible while TASK1 is scheduled in
    between its preemption points. Every digit-wrap it sleeps 2 ticks
    so the kernel idle loop can still update the tick row."""
    code = bytearray()
    code += b"\xB2\x30"              # mov dl, '0'        digit
    # main:
    code += b"\xBB\x20\x4E"          # mov bx, 20000      spin counter
    # inner:
    code += b"\x4B"                  # dec bx
    code += b"\x75\xFD"              # jnz inner (rel -3)
    code += b"\xB4\x07"              # mov ah, 7          SYS_GOTO_XY
    code += b"\xB0\x0F"              # mov al, 15         row
    code += b"\x8A\xCA"              # mov cl, dl
    code += b"\x80\xE9\x30"          # sub cl, '0'        col = digit-'0'
    code += b"\xCD\x30"              # int 0x30
    code += b"\xB4\x03"              # mov ah, 3          SYS_PRINT_CHAR
    code += b"\x8A\xC2"              # mov al, dl
    code += b"\xCD\x30"              # int 0x30
    code += b"\xFE\xC2"              # inc dl
    code += b"\x80\xFA\x3A"          # cmp dl, '9'+1
    main_off = 0x100 + 2
    jnz_off = 0x100 + len(code) + 2
    disp = main_off - jnz_off
    assert -128 <= disp <= 127, disp
    code += bytes([0x75, disp & 0xFF])   # jnz main
    code += b"\xB2\x30"              # mov dl, '0'        reset digit
    code += b"\xB4\x04"              # mov ah, 4          SYS_SLEEP
    code += b"\xB9\x02\x00"          # mov cx, 2          ticks
    code += b"\xCD\x30"              # int 0x30
    jmp_off = 0x100 + len(code) + 2
    disp = main_off - jmp_off
    assert -128 <= disp <= 127, disp
    code += bytes([0xEB, disp & 0xFF])   # jmp main
    return bytes(code)


def com_task3():
    """TASK3.COM: keyboard echo demo. Prompts at row 19, echoes typed
    printable chars at row 20 (col in DL, char in BL). Uses the BLOCKING
    SYS_GETC: with no key pending the task blocks (woken by kbd_isr),
    so it burns no CPU while idle. ESC exits."""
    code = bytearray()

    def emit(b):
        code.extend(b)

    def rel8(at, target):
        d = target - (at + 2)
        assert -128 <= d <= 127, (hex(at), hex(target), d)
        code[at - 0x100 + 1] = d & 0xFF

    emit(b"\xB4\x07\xB0\x13\xB1\x00\xCD\x30")   # goto_xy(19, 0)
    emit(b"\xB4\x02\xBE\x00\x00\xCD\x30")       # puts prompt (offset patched)
    emit(b"\xB2\x00")                           # mov dl, 0   echo column
    main = 0x100 + len(code)                    # getc:
    emit(b"\xB4\x08\xCD\x30")                   # mov ah,8 / int 0x30 (SYS_GETC)
    emit(b"\x3D\xFF\xFF")                       # cmp ax, 0xFFFF
    j1 = 0x100 + len(code); emit(b"\x74\x00")   # je getc     (blocked/empty)
    emit(b"\x8A\xD8")                           # mov bl, al  save char
    emit(b"\x80\xFB\x1B")                       # cmp bl, 0x1B (ESC)
    j2 = 0x100 + len(code); emit(b"\x74\x00")   # je exit
    emit(b"\x80\xFB\x20")                       # cmp bl, ' '
    j3 = 0x100 + len(code); emit(b"\x72\x00")   # jb getc     (ignore ctrl)
    emit(b"\x80\xFB\x7E")                       # cmp bl, '~'
    j4 = 0x100 + len(code); emit(b"\x77\x00")   # ja getc     (ignore high)
    emit(b"\xB4\x07\xB0\x14\x8A\xCA\xCD\x30")   # goto_xy(20, dl)
    emit(b"\xB4\x03\x8A\xC3\xCD\x30")           # putc(bl)
    emit(b"\xFE\xC2")                           # inc dl
    emit(b"\x80\xFA\x50")                       # cmp dl, 80
    j5 = 0x100 + len(code); emit(b"\x75\x00")   # jne getc
    emit(b"\xB2\x00")                           # mov dl, 0   wrap column
    j6 = 0x100 + len(code); emit(b"\xEB\x00")   # jmp getc
    exit_ = 0x100 + len(code)
    emit(b"\xB4\x00\xCD\x30")                   # exit: SYS_EXIT
    rel8(j1, main); rel8(j2, exit_)
    rel8(j3, main); rel8(j4, main)
    rel8(j5, main); rel8(j6, main)
    prompt = 0x100 + len(code)
    idx = code.index(b"\xBE\x00\x00")
    struct.pack_into("<H", code, idx + 1, prompt)
    return bytes(code) + b"KBD: type keys, ESC exits\r\n\x00"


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
    task = com_task1()
    task2 = com_task2()
    task3 = com_task3()
    files = {b"HELLO.TXT": hello, b"TASK1.COM": task,
             b"TASK2.COM": task2, b"TASK3.COM": task3}
    # TASK4.COM is assembled by the Makefile (tools/task4.asm -> task4.bin)
    try:
        task4 = open("task4.bin", "rb").read()
    except OSError:
        task4 = b""
    if task4:
        files[b"TASK4.COM"] = task4
    # SHELL.COM is assembled by the Makefile (tools/task5.asm -> task5.bin)
    try:
        shell = open("task5.bin", "rb").read()
    except OSError:
        shell = b""
    if shell:
        files[b"SHELL.COM"] = shell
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
