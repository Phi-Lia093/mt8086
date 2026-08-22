; ============================================================
; kbd.asm - 8042/PS2 keyboard driver (IRQ1) with ring buffer.
; Scancode set 1. ISR translates the scancode to ASCII and either
; delivers it directly to the first task blocked on a console read
; (TCB_STATE_KBD - it writes the char into the task's pending buffer
; and sets the task's saved-frame AX to 1 = bytes read), or, if no
; task is blocked, pushes it into a 64-byte ring buffer.
; Never switches context.
; ============================================================

; kbd_init: flush any pending output-buffer bytes (BIOS leftovers)
kbd_init:
    push ax
    push cx
    push dx
    mov cx, 16
.flush:
    in al, KBD_STATUS
    test al, 1              ; bit0 = output buffer full
    jz .flush_done
    in al, KBD_DATA         ; discard the byte
    loop .flush
.flush_done:
    pop dx
    pop cx
    pop ax
    ret

; kbd_isr: IRQ1 handler. Read scancode, translate, deliver/enqueue, EOI.
kbd_isr:
    push ax
    push bx
    push cx
    push dx
    push si
    push di
    push ds
    mov ax, KERNEL_SEG
    mov ds, ax
    in al, KBD_DATA
    test al, 0x80           ; key release -> ignore
    jnz .eoi
    xor bx, bx
    mov bl, al
    cmp bl, 58              ; table covers scancodes 0x00..0x39
    jae .eoi
    mov al, [kbd_table + bx]
    test al, al
    jz .eoi                 ; unmapped key (shift/ctrl/alt...)
    mov [kbd_pend], al      ; save the char
    ; is any task blocked on a console read? deliver directly.
    mov cx, N_TASKS
    xor bx, bx
.wake_loop:
    call task_slot_free
    jz .wake_next           ; free slot -> skip
    call tcb_ptr
    cmp byte [es:TCB_STATE], TCB_STATE_KBD
    jne .wake_next
    ; deliver to this task: char -> its pending buffer, frame AX = 1
    mov al, [kbd_pend]
    mov byte [es:TCB_STATE], 1
    mov dx, [es:TCB_RDSEG]  ; buffer segment
    mov di, [es:TCB_RDBCK]  ; buffer offset
    push es
    mov es, dx
    mov [es:di], al
    pop es
    mov si, [es:TCB_SP]     ; saved frame sp
    mov word [es:si], 1     ; frame AX = bytes read
    jmp .eoi
.wake_next:
    inc bx
    loop .wake_loop
    ; no blocked reader: enqueue into the ring buffer
    mov al, [kbd_pend]
    mov bx, [kbd_tail]
    mov si, kbd_buf
    mov [si + bx], al
    inc bx
    cmp bx, KBD_BUF_LEN
    jb .no_wrap
    xor bx, bx
.no_wrap:
    mov [kbd_tail], bx
.eoi:
    mov al, PIC_EOI
    out PIC1_CMD, al
    pop ds
    pop si
    pop di
    pop dx
    pop cx
    pop bx
    pop ax
    iret

; kbd_getc: out ax = next buffered char, or 0xFFFF if empty
kbd_getc:
    mov bx, [kbd_head]
    cmp bx, [kbd_tail]
    je .empty
    mov si, kbd_buf
    mov al, [si + bx]
    inc bx
    cmp bx, KBD_BUF_LEN
    jb .no_wrap
    xor bx, bx
.no_wrap:
    mov [kbd_head], bx
    xor ah, ah
    ret
.empty:
    mov ax, 0xFFFF
    ret

; ---- data ----
kbd_buf  times KBD_BUF_LEN db 0
kbd_head dw 0
kbd_tail dw 0
kbd_pend db 0               ; pending char while the wake scan runs

; scancode set 1 -> ASCII (index = scancode), 0 = unmapped
kbd_table:
    db 0, 0x1B                                  ; 0x00, 0x01 ESC
    db '1','2','3','4','5','6','7','8','9','0'  ; 0x02..0x0B
    db '-','='                                  ; 0x0C, 0x0D
    db 0x08, 0x09                               ; 0x0E BS, 0x0F TAB
    db 'q','w','e','r','t','y','u','i','o','p'  ; 0x10..0x19
    db '[',']',0x0D,0                           ; 0x1A,0x1B,0x1C ENT,0x1D CTRL
    db 'a','s','d','f','g','h','j','k','l'      ; 0x1E..0x26
    db ';', 0x27, 0x60, 0                       ; 0x27 ';', 0x28 '\'', 0x29 '`', 0x2A SHIFT
    db 0x5C,'z','x','c','v','b','n','m'         ; 0x2B '\', 0x2C..0x32
    db ',','.','/',0                            ; 0x33,0x34,0x35,0x36 RSHIFT
    db 0, 0, ' '                                ; 0x37,0x38 ALT,0x39 SPACE