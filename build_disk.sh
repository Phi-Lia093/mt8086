#!/bin/sh
# ============================================================
# build_disk.sh - assemble the mt8086 boot disk.
#
# Produces a 16 MB MBR-partitioned disk image (disk.img):
#   LBA 0       boot sector (bootloader + hardcoded MBR partition table)
#   LBA 1..N    kernel (N = system_size sectors)
#   LBA 64..    partition 1: FAT16 (type 0x06), 32704 sectors,
#               populated with the coreutils .COM programs
#
# The partition table is created with sfdisk AND hardcoded in the
# boot sector (system/bootsect.asm); both use start LBA 64 / type 6
# so the kernel can find and mount the root partition at boot. fdisk -l
# verifies the finished layout.
#
# Requires: dd, sfdisk, fdisk, mkfs.vfat, losetup, mount (root/sudo
# for the loop-mount step).
# ============================================================
set -e

cd "$(dirname "$0")"

DISK=disk.img
BOOT=system/bootsect.o
KERNEL=system/system.o
UTIL=coreutils

SECT=512
MB=$((16 * 1024 * 1024))
TOTAL_SECT=$((MB / SECT))            # 32768
PART1_START=64                       # 32 KB of boot area before part1
PART1_SECT=$((TOTAL_SECT - PART1_START))   # 32704

SUDO=""
[ "$(id -u)" != "0" ] && SUDO="sudo"

WORK=$(mktemp -d)
PART1="$WORK/part1.img"
MNT="$WORK/mnt"
LOOP=""
cleanup() {
    if [ -n "$LOOP" ]; then
        $SUDO umount "$MNT" 2>/dev/null
        $SUDO losetup -d "$LOOP" 2>/dev/null
    fi
    rm -rf "$WORK"
}
trap cleanup EXIT

echo "==> blank 16 MB disk image ($TOTAL_SECT sectors)"
dd if=/dev/zero of="$DISK" bs=$SECT count=$TOTAL_SECT status=none

echo "==> write boot sector (bootloader + hardcoded MBR partition table)"
dd if="$BOOT" of="$DISK" bs=$SECT conv=notrunc status=none

echo "==> write kernel (LBA 1+)"
dd if="$KERNEL" of="$DISK" bs=$SECT seek=1 conv=notrunc status=none

# sanity: the kernel must fit in the 32 KB boot area before part1
ksize=$(od -An -tu2 -N2 "$KERNEL" | tr -d ' ')
echo "    kernel = $ksize sectors"
if [ "$ksize" -ge "$PART1_START" ]; then
    echo "ERROR: kernel ($ksize sectors) does not fit before LBA $PART1_START" >&2
    exit 1
fi

echo "==> create the MBR partition table"
# fdisk's interactive prompt enforces 1 MiB alignment (a start below
# LBA 2048 is rejected), so the sector-exact table is written with its
# scriptable sibling sfdisk (same util-linux package); fdisk -l below
# verifies the result. The layout matches bootsect.asm's hardcoded
# table (start 64, type 6).
printf 'label: dos\nstart=%d, size=%d, type=6, bootable\n' \
    "$PART1_START" "$PART1_SECT" | sfdisk "$DISK" >/dev/null

echo "==> re-write boot sector (sfdisk replaced sector 0 with a generic MBR)"
dd if="$BOOT" of="$DISK" bs=$SECT conv=notrunc status=none

echo "==> build FAT16 partition image ($PART1_SECT sectors) with mkfs.vfat"
dd if=/dev/zero of="$PART1" bs=$SECT count=$PART1_SECT status=none
mkfs.vfat -F 16 -n MT8086 "$PART1" >/dev/null

echo "==> populate the partition via loop device + mount + cp"
LOOP=$($SUDO losetup -f)
$SUDO losetup "$LOOP" "$PART1"
mkdir -p "$MNT"
# mount owned by the calling user so the plain `cp` below works
$SUDO mount -o uid=$(id -u),gid=$(id -g) "$LOOP" "$MNT"
cp "$UTIL"/*.bin "$MNT"/
for f in "$MNT"/*.bin; do
    mv "$f" "${f%.bin}.COM"
done
sync
$SUDO umount "$MNT"
$SUDO losetup -d "$LOOP"
LOOP=""

echo "==> write partition 1 into the disk at LBA $PART1_START"
dd if="$PART1" of="$DISK" bs=$SECT seek=$PART1_START conv=notrunc status=none

echo "==> verify"
fdisk -l "$DISK"

echo "OK: $DISK built ($(wc -c < "$DISK") bytes)"
