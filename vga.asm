; ============================================================
; VGA text mode driver (mode 3, 80x25) - direct hardware only.
; Framebuffer at VGA_SEG:0, cursor via CRTC ports 0x3D4/0x3D5.
; Cursor position is tracked in vga_row / vga_col (kernel data).
; ============================================================

; vga_init: clear screen, home cursor
vga_init:
    push ax
    mov al, 0x07
    call vga_clear
    mov word [vga_row], 0
    mov word [vga_col], 0
    call vga_sync_cursor
    pop ax
    ret

; vga_clear: fill all cells with space, attr in al
vga_clear:
    push ax
    push cx
    push di
    push es
    push ax
    mov ax, VGA_SEG
    mov es, ax
    pop ax
    mov ah, al
    mov al, ' '
    mov cx, VGA_COLS * VGA_ROWS
    mov di, 0
.clr:
    mov [es:di], ax
    inc di
    inc di
    loop .clr
    pop es
    pop di
    pop cx
    pop ax
    ret

; vga_clear_row: fill the row in al with spaces (attr from vga_attr)
vga_clear_row:
    push ax
    push bx
    push cx
    push di
    push es
    push ds
    mov bx, KERNEL_SEG
    mov ds, bx
    mov bx, VGA_SEG
    mov es, bx
    xor ah, ah
    mov cl, VGA_COLS
    mul cl                   ; ax = row * 80
    shl ax, 1                ; ax = row * 160 (bytes per cell)
    mov di, ax
    mov ah, [vga_attr]
    mov al, ' '
    mov cx, VGA_COLS
.loop:
    mov [es:di], ax
    inc di
    inc di
    loop .loop
    pop ds
    pop es
    pop di
    pop cx
    pop bx
    pop ax
    ret

; vga_putc: print char in al at the cursor, advance cursor
vga_putc:
    push ax
    push bx
    push cx
    push di
    push es
    push ds
    mov bx, KERNEL_SEG
    mov ds, bx
    mov bx, VGA_SEG
    mov es, bx
    cmp al, 0x0A
    je .newline
    cmp al, 0x0D
    je .carriage
    ; offset = (row * 80 + col) * 2
    mov bx, ax               ; save char
    mov al, [vga_row]
    mov cl, VGA_COLS
    mul cl                   ; ax = row * 80
    xor ch, ch
    mov cl, [vga_col]
    add ax, cx               ; ax = row*80 + col
    shl ax, 1                ; *2 bytes per cell
    mov di, ax
    mov ax, bx               ; restore char
    mov ah, [vga_attr]
    mov [es:di], ax
    inc word [vga_col]
    mov ax, [vga_col]
    cmp ax, VGA_COLS
    jb .sync
.newline:
    mov word [vga_col], 0
    inc word [vga_row]
    mov ax, [vga_row]
    cmp ax, VGA_ROWS
    jb .sync
    call vga_scroll
    mov word [vga_row], VGA_ROWS - 1
    jmp .sync
.carriage:
    mov word [vga_col], 0
.sync:
    call vga_sync_cursor
    pop ds
    pop es
    pop di
    pop cx
    pop bx
    pop ax
    ret

; vga_sync_cursor: write vga_row/vga_col to the CRTC
vga_sync_cursor:
    push ax
    push bx
    push cx
    push dx
    mov ax, [vga_row]
    mov cl, VGA_COLS
    mul cl                   ; ax = row * 80
    xor ch, ch
    mov cl, [vga_col]
    add ax, cx               ; ax = offset
    mov bx, ax
    mov dx, VGA_CRTC
    mov al, 0x0E
    out dx, al
    inc dx
    mov al, bh
    out dx, al
    dec dx
    mov al, 0x0F
    out dx, al
    inc dx
    mov al, bl
    out dx, al
    pop dx
    pop cx
    pop bx
    pop ax
    ret

; vga_scroll: scroll one line up, blank the last row
vga_scroll:
    push ax
    push cx
    push si
    push di
    push ds
    push es
    mov ax, VGA_SEG
    mov ds, ax
    mov es, ax
    mov si, 160               ; start of row 1 (bytes)
    mov di, 0                 ; start of row 0
    mov cx, (VGA_ROWS - 1) * VGA_COLS
    rep movsw
    ; blank last row
    mov cx, VGA_COLS
    mov ax, 0x0720
.clr:
    mov [es:di], ax
    inc di
    inc di
    loop .clr
    pop es
    pop ds
    pop di
    pop si
    pop cx
    pop ax
    ret

; vga_puts: print null-terminated string at DS:SI
vga_puts:
    push ax
    push si
.next:
    lodsb
    test al, al
    jz .done
    call vga_putc
    jmp .next
.done:
    pop si
    pop ax
    ret

; vga_write_cx: print CX chars from DS:SI
vga_write_cx:
    push ax
    push cx
    push si
    jcxz .done
.next:
    lodsb
    call vga_putc
    loop .next
.done:
    pop si
    pop cx
    pop ax
    ret

; vga_puthex16: print AX as 4 hex digits
vga_puthex16:
    push ax
    push bx
    push cx
    push dx
    mov cx, 4
    mov bx, ax
.hex_loop:
    rol bx, 1
    rol bx, 1
    rol bx, 1
    rol bx, 1
    mov ax, bx
    and ax, 0x000F
    cmp al, 10
    jb .digit
    add al, 'A' - 10
    jmp .emit
.digit:
    add al, '0'
.emit:
    call vga_putc
    loop .hex_loop
    pop dx
    pop cx
    pop bx
    pop ax
    ret

; vga_putdec16: print AX as a fixed-width 5-digit decimal
vga_putdec16:
    push ax
    push cx
    push dx
    mov cx, 10000
    call .digit
    mov cx, 1000
    call .digit
    mov cx, 100
    call .digit
    mov cx, 10
    call .digit
    mov cx, 1
    call .digit
    pop dx
    pop cx
    pop ax
    ret
.digit:
    xor dx, dx
    div cx                   ; ax = digit, dx = remainder
    push dx
    add al, '0'
    call vga_putc
    pop ax                   ; ax = remainder, continue dividing
    ret

; ============================================================
; Console device text output (fd 0). The kernel tracks the cursor
; in vga_row/vga_col. Handles the ASCII controls a console needs:
;   \n (0x0A) newline+carriage, \r (0x0D) carriage, \t (0x09) tab
;   to the next 8-column stop, \b (0x08) backspace. Printable
;   0x20..0x7E are drawn; all other control bytes are ignored.
; ============================================================

; vga_con_putc: console putc for the byte in al.
; Clobbers ax, bx, cx, di, es, ds.
vga_con_putc:
    push ax
    push bx
    push cx
    push di
    push es
    push ds
    mov bx, KERNEL_SEG
    mov ds, bx
    mov bx, VGA_SEG
    mov es, bx
    cmp al, 0x0A
    je .nl
    cmp al, 0x0D
    je .cr
    cmp al, 0x09
    je .tab
    cmp al, 0x08
    je .bs
    cmp al, 0x20
    jb .done                 ; other control chars: ignore
    cmp al, 0x7E
    ja .done
    ; printable: write the cell at the cursor
    mov bx, ax               ; save char in bl
    mov al, [vga_row]
    mov cl, VGA_COLS
    mul cl                   ; ax = row * 80
    xor ch, ch
    mov cl, [vga_col]
    add ax, cx
    shl ax, 1                ; *2 bytes per cell
    mov di, ax
    mov ax, bx
    mov ah, [vga_attr]
    mov [es:di], ax
    inc word [vga_col]
    mov ax, [vga_col]
    cmp ax, VGA_COLS
    jb .sync
    jmp .nl                  ; wrap at the right edge
.tab:
    mov ax, [vga_col]
    add ax, 8
    and ax, 0xFFF8
    cmp ax, VGA_COLS
    jae .nl
    mov [vga_col], ax
    jmp .sync
.bs:
    cmp word [vga_col], 0
    je .done
    dec word [vga_col]
    jmp .sync
.cr:
    mov word [vga_col], 0
    jmp .sync
.nl:
    mov word [vga_col], 0
    inc word [vga_row]
    mov ax, [vga_row]
    cmp ax, VGA_ROWS
    jb .sync
    call vga_scroll
    mov word [vga_row], VGA_ROWS - 1
.sync:
    call vga_sync_cursor
.done:
    pop ds
    pop es
    pop di
    pop cx
    pop bx
    pop ax
    ret

; vga_con_write: print CX bytes from DS:SI through the console.
; Clobbers ax, cx, si.
vga_con_write:
    push ax
    push cx
    push si
    jcxz .done
.next:
    lodsb
    call vga_con_putc
    loop .next
.done:
    pop si
    pop cx
    pop ax
    ret

; vga_console_clear: clear the screen and home the cursor (ioctl 0).
vga_console_clear:
    push ax
    mov al, 0x07
    call vga_clear
    mov word [vga_row], 0
    mov word [vga_col], 0
    call vga_sync_cursor
    pop ax
    ret
