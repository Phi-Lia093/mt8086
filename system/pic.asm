; ============================================================
; 8259 PIC driver
; Remaps IRQ0..7  -> INT 0x20..0x27
;          IRQ8..15 -> INT 0x28..0x2F  (8086 mode, cascade)
; All IRQs masked on exit; kernel unmasks as drivers initialize.
; ============================================================

pic_init:
    push ax
    ; ICW1: cascade, edge triggered, ICW4 needed
    mov al, 0x11
    out PIC2_CMD, al
    out PIC1_CMD, al
    ; ICW2: vector bases
    mov al, 0x28
    out PIC2_DATA, al
    mov al, 0x20
    out PIC1_DATA, al
    ; ICW3: slave on IRQ2 (master), slave id 2
    mov al, 0x02
    out PIC2_DATA, al
    mov al, 0x04
    out PIC1_DATA, al
    ; ICW4: 8086 mode
    mov al, 0x01
    out PIC2_DATA, al
    out PIC1_DATA, al
    ; OCW1: mask everything
    mov al, 0xFF
    out PIC2_DATA, al
    out PIC1_DATA, al
    pop ax
    ret
