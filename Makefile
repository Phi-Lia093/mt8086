BOOT_SECT = bootsect.asm
SYSTEM     = system.asm
BOOT_OBJ   = bootsect.o
SYSTEM_OBJ = system.o
DISK_IMG   = disk.img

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
KERNEL_SRCS = defs.inc pic.asm pit.asm vga.asm syscall.asm

.PHONY: all
all: $(DISK_IMG)

$(DISK_IMG): $(BOOT_OBJ) $(SYSTEM_OBJ)
	$(DD) if=/dev/zero of=$(DISK_IMG) bs=1M count=$(DISK_SIZE_MB) status=progress
	$(DD) if=$(BOOT_OBJ) of=$(DISK_IMG) bs=$(SECTOR_SIZE) count=1 conv=notrunc
	$(DD) if=$(SYSTEM_OBJ) of=$(DISK_IMG) bs=$(SECTOR_SIZE) seek=1 conv=notrunc

$(BOOT_OBJ): $(BOOT_SECT) defs.inc
	$(NASM) $(NASMFLAGS) $< -o $@

$(SYSTEM_OBJ): $(SYSTEM) $(KERNEL_SRCS)
	$(NASM) $(NASMFLAGS) $< -o $@

.PHONY: run
run: $(DISK_IMG)
	$(QEMU) $(QEMUFLAGS) -hda $(DISK_IMG)

.PHONY: clean
clean:
	$(RM) $(BOOT_OBJ) $(SYSTEM_OBJ) $(DISK_IMG)
