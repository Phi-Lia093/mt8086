; ============================================================
; mt8086 common definitions
; ============================================================

; ---- kernel load / boot protocol ----
KERNEL_SEG   equ 0x1000          ; kernel image is loaded here (0x10000)
MAX_SECTORS  equ 240             ; bootloader load cap (sectors)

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

; ---- syscall numbers (AH) ----
SYS_EXIT       equ 0
SYS_WRITE      equ 1             ; DS:SI = string, CX = length
SYS_PUTS       equ 2             ; DS:SI = null-terminated string
SYS_PRINT_CHAR equ 3             ; AL = char
SYS_SLEEP      equ 4             ; CX = ticks (busy-wait for now)
SYS_YIELD      equ 5             ; no-op until scheduler exists
SYS_GET_TICK   equ 6             ; returns AX = tick counter
