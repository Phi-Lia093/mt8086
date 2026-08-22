# ============================================================
# mt8086 - top-level build
#   system/     kernel (bootsect + system.asm + drivers)  [NASM]
#   coreutils/  user .COM programs:
#     *.asm     assembly programs (NASM)
#     *.c       C programs (bcc) linked with coreutils/lib/ (bin86)
# Output images land here: disk.img (boot+sys), fat16.img, floppy.img
# ============================================================
NASM    = nasm
NASMFLAGS = -fbin -I$(SYS)
QEMU    = qemu-system-i386
QEMUFLAGS = -M isapc -cpu 486 -m 1
DD      = dd
RM      = rm -f

# ---- C toolchain (bcc + bin86) ----
BCC       = bcc
BCCFLAGS   = -0 -c -I -I$(UTIL)/inc
AS86      = as86
AS86FLAGS  = -0 -u
LD86      = ld86
LD86FLAGS  = -0 -d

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
            $(UTIL_LIB)/string.o $(UTIL_LIB)/stdio.o

DISK_IMG  = disk.img
FAT16_IMG = fat16.img
FLOPPY_IMG = floppy.img

.PHONY: all
all: $(DISK_IMG) $(FAT16_IMG) $(FLOPPY_IMG)

$(DISK_IMG): $(BOOT_OBJ) $(SYSTEM_OBJ)
	$(DD) if=/dev/zero of=$@ bs=1M count=16 status=none
	$(DD) if=$(BOOT_OBJ) of=$@ bs=512 count=1 conv=notrunc
	$(DD) if=$(SYSTEM_OBJ) of=$@ bs=512 seek=1 conv=notrunc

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

$(FAT16_IMG): $(SYS)/tools/mkfat.py $(UTIL_BINS)
	python3 $(SYS)/tools/mkfat.py fat16 $@

$(FLOPPY_IMG): $(SYS)/tools/mkfat.py
	python3 $(SYS)/tools/mkfat.py floppy $@

.PHONY: run
run: $(DISK_IMG) $(FAT16_IMG) $(FLOPPY_IMG)
	$(QEMU) $(QEMUFLAGS) \
		-drive file=$(DISK_IMG),format=raw,if=ide,index=0 \
		-drive file=$(FAT16_IMG),format=raw,if=ide,index=1 \
		-drive file=$(FLOPPY_IMG),format=raw,if=floppy,index=0

.PHONY: clean
clean:
	$(RM) $(BOOT_OBJ) $(SYSTEM_OBJ) $(UTIL_BINS) $(DISK_IMG) $(FAT16_IMG) $(FLOPPY_IMG) \
	      $(UTIL)/*.o $(UTIL_LIB)/*.o

