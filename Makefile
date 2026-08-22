# ============================================================
# mt8086 - top-level build
#   system/     kernel (bootsect + system.asm + drivers)
#   coreutils/  user .COM programs (SHELL, LS, CAT, MKDIR, FORK)
# Output images land here: disk.img (boot+sys), fat16.img, floppy.img
# ============================================================
NASM    = nasm
NASMFLAGS = -fbin -I$(SYS)
QEMU    = qemu-system-i386
QEMUFLAGS = -M isapc -cpu 486 -m 1
DD      = dd
RM      = rm -f

SYS      = system
UTIL     = coreutils

BOOT_OBJ   = $(SYS)/bootsect.o
SYSTEM_OBJ = $(SYS)/system.o
KERNEL_SRCS = $(wildcard $(SYS)/*.asm $(SYS)/*.inc)

UTIL_ASM  = $(wildcard $(UTIL)/*.asm)
UTIL_BINS = $(patsubst $(UTIL)/%.asm,$(UTIL)/%.bin,$(UTIL_ASM))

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

$(UTIL)/%.bin: $(UTIL)/%.asm $(SYS)/defs.inc
	$(NASM) $(NASMFLAGS) $< -o $@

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
	$(RM) $(BOOT_OBJ) $(SYSTEM_OBJ) $(UTIL_BINS) $(DISK_IMG) $(FAT16_IMG) $(FLOPPY_IMG)
