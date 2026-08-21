; ============================================================
; 8254 PIT driver
; Channel 0, mode 3 (square wave), PIT_RATE_HZ ticks/sec.
; IRQ0 ISR bumps the global tick counter (scheduler hooks
; come in milestone 2).
; ============================================================

; pit_init: program channel 0 for PIT_RATE_HZ
pit_init:
    push ax
    push cx
    push dx
    mov dx, PIT_FREQ >> 16
    mov ax, PIT_FREQ & 0xFFFF
    mov cx, PIT_RATE_HZ
    div cx                   ; ax = divisor = 1193182 / rate
    mov cx, ax
    mov al, 0x36             ; ch0 | lobyte/hibyte | mode 3 | binary
    out PIT_CMD, al
    mov al, cl
    out PIT_CH0, al
    mov al, ch
    out PIT_CH0, al
    pop dx
    pop cx
    pop ax
    ret

; pit_isr: IRQ0 handler - bump tick counter, send EOI
pit_isr:
    push ax
    push ds
    mov ax, KERNEL_SEG
    mov ds, ax
    inc word [tick_count]
    mov al, PIC_EOI
    out PIC1_CMD, al
    pop ds
    pop ax
    iret
