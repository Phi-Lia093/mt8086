; CAT.COM - dump a file to the console. Args at [TCB_ARGS].
org 0x100
bits 16
%include "defs.inc"

SYS_EXIT    equ 0
SYS_OPEN    equ 14
SYS_READ    equ 15
SYS_FDWRITE equ 16
SYS_CLOSE   equ 17

start:
    mov si, TCB_ARGS
    cmp byte [si], 0
    je .usage
    mov ah, SYS_OPEN
    mov cx, 0               ; read mode
    int 30h
    jc .open_err
    mov bx, ax              ; fd
.loop:
    push bx
    mov cx, buf
    mov dx, 64
    mov ah, SYS_READ
    int 30h
    cmp ax, 0xFFFF
    je .read_err
    test ax, ax
    jz .close
    push ax
    xor bx, bx              ; fd 0 (console)
    mov cx, buf
    mov dx, ax              ; len
    mov ah, SYS_FDWRITE
    int 30h
    pop ax
    pop bx
    jmp .loop
.close:
    pop bx
    mov ah, SYS_CLOSE
    int 30h
    mov ah, SYS_EXIT
    xor bx, bx
    int 30h
.read_err:
    pop bx
    mov ah, SYS_CLOSE
    int 30h
    mov si, msg_read_err
    call puts_fd
    jmp .exit1
.open_err:
    mov si, msg_open_err
    call puts_fd
    jmp .exit1
.usage:
    mov si, msg_usage
    call puts_fd
.exit1:
    mov si, msg_crlf
    call puts_fd
    mov ah, SYS_EXIT
    mov bx, 1
    int 30h

puts_fd:
    push ax
    push bx
    push cx
    push dx
    push si
    push di
    mov di, si
    xor cx, cx
.len:
    cmp byte [di], 0
    je .emit
    inc di
    inc cx
    jmp .len
.emit:
    jcxz .done
    xor bx, bx
    mov dx, cx
    mov cx, si
    mov ah, SYS_FDWRITE
    int 30h
.done:
    pop di
    pop si
    pop dx
    pop cx
    pop bx
    pop ax
    ret

buf       times 64 db 0
msg_usage    db 'usage: cat <file>', 0
msg_open_err db 'cat: open failed', 0
msg_read_err db 'cat: read error', 0
msg_crlf     db 13, 10, 0
