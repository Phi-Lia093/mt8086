# ============================================================
# mt8086 - top-level build
#   system/     kernel (bootsect + system.asm + drivers)  [NASM]
#   coreutils/  user .COM programs (C via bcc + bin86)
#
# Output image: disk.img - a 16 MB MBR-partitioned disk:
#   LBA 0      boot sector (bootloader + hardcoded partition table)
#   LBA 1..N   kernel
#   LBA 64..   partition 1: FAT16 (type 0x06), populated with the
#              coreutils .COM programs.
# The image is assembled by build_disk.sh with host tools
# (fdisk, mkfs.vfat, losetup, mount, cp) - no python.
# ============================================================
NASM    = nasm
NASMFLAGS = -fbin -I$(SYS)
QEMU    = qemu-system-i386
QEMUFLAGS = -M isapc -cpu 486 -m 1
RM      = rm -f

# ---- C toolchain (bcc + bin86) ----
# -T 0x100: ld86 emits text at segment offset 0x100 so all absolute
# data references match the kernel's .COM load point (seg:0x100).
BCC       = bcc
BCCFLAGS   = -0 -c -I -I$(UTIL)/inc
AS86      = as86
AS86FLAGS  = -0 -u
LD86      = ld86
LD86FLAGS  = -0 -d -T 0x100

SYS      = system
UTIL     = coreutils
UTIL_INC = $(UTIL)/inc
UTIL_LIB = $(UTIL)/lib

BOOT_OBJ   = $(SYS)/bootsect.o
SYSTEM_OBJ = $(SYS)/system.o
KERNEL_SRCS = $(wildcard $(SYS)/*.asm $(SYS)/*.inc)

# user programs: assembly .asm and C .c sources
UTIL_ASM  = $(wildcard $(UTIL)/*.asm)
UTIL_CSRC = $(wildcard $(UTIL)/*.c)
UTIL_BINS = $(patsubst $(UTIL)/%.asm,$(UTIL)/%.bin,$(UTIL_ASM)) \
            $(patsubst $(UTIL)/%.c,$(UTIL)/%.bin,$(UTIL_CSRC))

# C runtime: crt0 + syscall wrappers + libc + bcc runtime helpers
CRT_OBJ   = $(UTIL_LIB)/crt0.o
LIBC_OBJS = $(UTIL_LIB)/syscalls.o $(UTIL_LIB)/rt.o \
            $(UTIL_LIB)/ctype.o $(UTIL_LIB)/string.o \
            $(UTIL_LIB)/stdlib.o $(UTIL_LIB)/stdio.o \
            $(UTIL_LIB)/alloc.o

DISK_IMG  = disk.img
BUILD_SH  = build_disk.sh

.PHONY: all
all: $(DISK_IMG)

# The disk image is assembled by build_disk.sh: it needs the compiled
# boot sector, kernel, and every .COM binary (copied into part1).
$(DISK_IMG): $(BOOT_OBJ) $(SYSTEM_OBJ) $(UTIL_BINS) $(BUILD_SH)
	./$(BUILD_SH)

$(SYSTEM_OBJ): $(SYS)/system.asm $(KERNEL_SRCS)
	$(NASM) $(NASMFLAGS) $< -o $@

$(BOOT_OBJ): $(SYS)/bootsect.asm $(SYS)/defs.inc
	$(NASM) $(NASMFLAGS) $< -o $@

# ---- assembly .COM ----
$(UTIL)/%.bin: $(UTIL)/%.asm $(SYS)/defs.inc
	$(NASM) $(NASMFLAGS) $< -o $@

# ---- C .COM: compile, then link with crt0 + libc ----
$(UTIL)/%.o: $(UTIL)/%.c $(UTIL_INC)/mt8086.h
	$(BCC) $(BCCFLAGS) $< -o $@

$(UTIL_LIB)/%.o: $(UTIL_LIB)/%.c $(UTIL_INC)/mt8086.h
	$(BCC) $(BCCFLAGS) $< -o $@

$(UTIL_LIB)/%.o: $(UTIL_LIB)/%.s
	$(AS86) $(AS86FLAGS) -o $@ $<

$(UTIL)/%.bin: $(UTIL)/%.o $(CRT_OBJ) $(LIBC_OBJS)
	$(LD86) $(LD86FLAGS) -o $@ $(CRT_OBJ) $(LIBC_OBJS) $<

.PHONY: run
run: $(DISK_IMG)
	$(QEMU) $(QEMUFLAGS) -drive file=$(DISK_IMG),format=raw,if=ide,index=0

.PHONY: clean
clean:
	$(RM) $(BOOT_OBJ) $(SYSTEM_OBJ) $(UTIL_BINS) $(DISK_IMG) \
	      $(UTIL)/*.o $(UTIL_LIB)/*.o

