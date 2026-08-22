BOOT_SECT = bootsect.asm
SYSTEM     = system.asm
BOOT_OBJ   = bootsect.o
SYSTEM_OBJ = system.o
DISK_IMG   = disk.img
FAT16_IMG  = fat16.img
FLOPPY_IMG = floppy.img
MKFAT      = tools/mkfat.py
TASK4      = tools/task4.asm
TASK4_OBJ  = task4.bin
TASK5      = tools/task5.asm
TASK5_OBJ  = task5.bin

NASM    = nasm
NASMFLAGS = -fbin
QEMU    = qemu-system-i386
QEMUFLAGS = -M isapc -cpu 486 -m 1
DD      = dd
RM      = rm -f
TRUNCATE = truncate

SECTOR_SIZE = 512
DISK_SIZE_MB = 16
DISK_SIZE = $(shell echo $$(($(DISK_SIZE_MB) * 1024 * 1024)))

# shared defines + driver modules included by system.asm
KERNEL_SRCS = defs.inc pmm.asm pic.asm pit.asm vga.asm syscall.asm sched.asm kbd.asm disk.asm floppy.asm fat16.asm fd.asm dir.asm shell.asm

.PHONY: all
all: $(DISK_IMG) $(FAT16_IMG) $(FLOPPY_IMG)

$(DISK_IMG): $(BOOT_OBJ) $(SYSTEM_OBJ)
	$(DD) if=/dev/zero of=$(DISK_IMG) bs=1M count=$(DISK_SIZE_MB) status=progress
	$(DD) if=$(BOOT_OBJ) of=$(DISK_IMG) bs=$(SECTOR_SIZE) count=1 conv=notrunc
	$(DD) if=$(SYSTEM_OBJ) of=$(DISK_IMG) bs=$(SECTOR_SIZE) seek=1 conv=notrunc

$(FAT16_IMG): $(MKFAT) $(TASK4_OBJ) $(TASK5_OBJ)
	python3 $(MKFAT) fat16 $(FAT16_IMG)

$(TASK4_OBJ): $(TASK4)
	$(NASM) $(NASMFLAGS) $< -o $@

$(TASK5_OBJ): $(TASK5)
	$(NASM) $(NASMFLAGS) $< -o $@

$(FLOPPY_IMG): $(MKFAT)
	python3 $(MKFAT) floppy $(FLOPPY_IMG)

$(BOOT_OBJ): $(BOOT_SECT) defs.inc
	$(NASM) $(NASMFLAGS) $< -o $@

$(SYSTEM_OBJ): $(SYSTEM) $(KERNEL_SRCS)
	$(NASM) $(NASMFLAGS) $< -o $@

.PHONY: run
run: $(DISK_IMG) $(FAT16_IMG) $(FLOPPY_IMG)
	$(QEMU) $(QEMUFLAGS) \
		-drive file=$(DISK_IMG),format=raw,if=ide,index=0 \
		-drive file=$(FAT16_IMG),format=raw,if=ide,index=1 \
		-drive file=$(FLOPPY_IMG),format=raw,if=floppy,index=0


.PHONY: clean
clean:
	$(RM) $(BOOT_OBJ) $(SYSTEM_OBJ) $(DISK_IMG) $(FAT16_IMG) $(FLOPPY_IMG) $(TASK4_OBJ) $(TASK5_OBJ)
