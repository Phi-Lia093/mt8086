; ============================================================
; mt8086 common definitions
; ============================================================

; ---- kernel load / boot protocol ----
KERNEL_SEG   equ 0x0100          ; kernel image loaded here (physical 0x1000)
MAX_SECTORS  equ 54              ; bootloader load cap (27KB: 0x1000..0x7C00)

; ---- physical memory manager (4KB pages over 0x00000..0x9FFFF) ----
PAGE_SIZE        equ 0x1000
PMM_NPAGES       equ 160         ; 0x00000..0x9FFFF / 4KB
PMM_KERNEL_PAGES equ 0x10        ; pages 0x0..0xF reserved (kernel + low bufs)
PMM_USER_START   equ 0x10        ; first user page (physical 0x10000)
PMM_USER_END     equ 0xA0        ; one past last user page (0x9F000+0x1000)

; ---- PIC 8259 ----
PIC1_CMD     equ 0x20
PIC1_DATA    equ 0x21
PIC2_CMD     equ 0xA0
PIC2_DATA    equ 0xA1
PIC_EOI      equ 0x20

; ---- PIT 8254 ----
PIT_CH0      equ 0x40
PIT_CMD      equ 0x43
PIT_FREQ     equ 1193182
PIT_RATE_HZ  equ 100             ; scheduler/tick rate

; ---- VGA text mode 3 (80x25) ----
VGA_SEG      equ 0xB800
VGA_COLS     equ 80
VGA_ROWS     equ 25
VGA_CRTC     equ 0x3D4

; ---- IVT vectors (after PIC remap) ----
INT_PIT      equ 0x20            ; IRQ0 -> PIT tick
INT_KBD      equ 0x21            ; IRQ1 -> keyboard (milestone 3)
INT_SYSCALL  equ 0x30            ; software syscall gate

; ---- ATA/IDE (raw PIO, LBA28) ----
ATA_PRI      equ 0x1F0
ATA_SEC      equ 0x170
ATA_CMD_READ equ 0x20
ATA_CMD_WRITE equ 0x30
ATA_CMD_IDENT equ 0xEC

; ---- floppy FDC 82077AA + 8237 DMA channel 2 ----
FDC_DOR      equ 0x3F2
FDC_MSR      equ 0x3F4
FDC_DATA     equ 0x3F5
FDC_DIR      equ 0x3F7
DMA_PAGE2    equ 0x81
DMA_ADDR2    equ 0x04
DMA_CNT2     equ 0x05
DMA_MODE     equ 0x0B
DMA_CFF      equ 0x0C
DMA_MASK     equ 0x0A
DMA_BUF_SEG  equ 0x0A00        ; DMA-safe buffer at physical 0xA000 (page 0xA)

; ---- FAT ----
FAT_DEV_ATA0 equ 0            ; primary master
FAT_DEV_ATA1 equ 1            ; primary slave
FAT_DEV_ATA2 equ 2            ; secondary master
FAT_DEV_ATA3 equ 3            ; secondary slave
FAT_DEV_FDD  equ 4            ; floppy drive A:

; ---- multitasking ----
N_TASKS       equ 8           ; max task slots
TASK_BASE_SEG equ 0x2000      ; slot k -> segment TASK_BASE_SEG + k*0x1000

; TCB states
TCB_STATE_KBD equ 4           ; blocked waiting for a keyboard key

; ---- keyboard (8042 / PS/2) ----
KBD_DATA     equ 0x60
KBD_STATUS   equ 0x64
KBD_BUF_LEN  equ 64           ; ring buffer size

; ---- syscall numbers (AH) ----
SYS_EXIT       equ 0
SYS_WRITE      equ 1             ; DS:SI = string, CX = length
SYS_PUTS       equ 2             ; DS:SI = null-terminated string
SYS_PRINT_CHAR equ 3             ; AL = char
SYS_SLEEP      equ 4             ; CX = ticks (busy-wait for now)
SYS_YIELD      equ 5             ; no-op until scheduler exists
SYS_GET_TICK   equ 6             ; returns AX = tick counter
SYS_GOTO_XY    equ 7             ; AL = row, CL = col (VGA cursor)
SYS_GETC       equ 8             ; returns AX = char or 0xFFFF if none
