; ============================================================
; mt8086 kernel - milestone 1
; Loaded by bootsect at 0x1000:0x0000.
; First word = sector count (boot protocol, read by bootsect).
; Runtime is BIOS-free: BDA is snapshotted once, then we own
; the hardware directly.
; ============================================================
org 0x0000
bits 16

sector_count dw system_size

entry:
    jmp kernel_start

%include "defs.inc"
%include "pic.asm"
%include "pit.asm"
%include "vga.asm"
%include "syscall.asm"

; ============================================================
kernel_start:
    cli
    mov ax, KERNEL_SEG
    mov ds, ax
    mov es, ax
    mov ss, ax
    mov sp, stack_top

    call bda_snapshot
    call pic_init
    call ivt_install_all
    call pit_init
    call vga_init

    ; unmask IRQ0 (PIT) only; everything else stays masked
    mov al, 0xFE
    out PIC1_DATA, al
    mov al, 0xFF
    out PIC2_DATA, al

    ; boot banner
    mov si, msg_banner
    call vga_puts
    mov si, msg_mem
    call vga_puts
    mov ax, [bda_memsz]
    call vga_putdec16
    mov si, msg_equip
    call vga_puts
    mov ax, [bda_equip]
    call vga_puthex16
    mov si, msg_crlf
    call vga_puts

    sti

main_loop:
    ; dogfood the syscall gate: sleep 5 ticks, then read the counter
    mov ah, SYS_SLEEP
    mov cx, 20
    int 0x30
    mov ah, SYS_GET_TICK
    int 0x30

    push ax
    mov ax, 1
    mov [vga_row], ax
    mov word [vga_col], 0
    mov si, msg_tick
    call vga_puts
    pop ax
    call vga_puthex16
    jmp main_loop

; ------------------------------------------------------------
; bda_snapshot: read hardware info from the BIOS data area
; before we repurpose that memory.
bda_snapshot:
    push ax
    push es
    mov ax, 0x0040
    mov es, ax
    mov ax, [es:0x10]         ; equipment list
    mov [bda_equip], ax
    mov ax, [es:0x13]         ; conventional memory size in KB
    mov [bda_memsz], ax
    pop es
    pop ax
    ret

; ------------------------------------------------------------
ivt_install_all:
    push ax
    push cx
    push dx
    ; dummy handlers for the whole remapped PIC range 0x20..0x2F
    mov al, INT_PIT
.loop:
    mov dx, dummy_isr
    mov cx, KERNEL_SEG
    call ivt_set
    inc al
    cmp al, 0x30
    jb .loop
    ; real handlers
    mov al, INT_PIT
    mov dx, pit_isr
    mov cx, KERNEL_SEG
    call ivt_set
    mov al, INT_KBD
    mov dx, dummy_isr
    mov cx, KERNEL_SEG
    call ivt_set
    mov al, INT_SYSCALL
    mov dx, syscall_isr
    mov cx, KERNEL_SEG
    call ivt_set
    pop dx
    pop cx
    pop ax
    ret

; ivt_set: install al=vector, dx=offset, cx=segment
ivt_set:
    push ax
    push bx
    push es
    mov bl, al
    xor bh, bh
    shl bx, 1
    shl bx, 1
    xor ax, ax
    mov es, ax
    mov [es:bx], dx
    mov [es:bx+2], cx
    pop es
    pop bx
    pop ax
    ret

; dummy_isr: catch unexpected PIC IRQs, just EOI
dummy_isr:
    push ax
    mov al, PIC_EOI
    out PIC1_CMD, al
    pop ax
    iret

; ===================== kernel data =====================
tick_count   dw 0
bda_equip    dw 0
bda_memsz    dw 0
vga_row      dw 0
vga_col      dw 0
vga_attr     db 0x07

msg_banner   db 'mt8086 M1 raw kernel', 13, 10, 0
msg_mem      db 'BDA mem: ', 0
msg_equip    db 'K  equip: ', 0
msg_tick     db 'Tick: ', 0
msg_crlf     db 13, 10, 0

align 4
kernel_stack:
    times 1024 db 0
stack_top:

system_size equ ($-$$)/512 + 1
%if system_size > MAX_SECTORS
  %error "Kernel exceeds MAX_SECTORS - too big to load"
%endif
