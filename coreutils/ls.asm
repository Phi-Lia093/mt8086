; LS.COM - list the current directory (SYS_READDIR)
org 0x100
bits 16
%include "defs.inc"

SYS_EXIT    equ 0
SYS_READDIR equ 25

start:
    xor bx, bx              ; entry index
.loop:
    mov cx, name_buf
    mov ah, SYS_READDIR
    int 30h
    cmp ax, 0xFFFF
    je .err
    cmp ax, 1
    je .done
    mov si, name_buf
    call puts_fd
    mov si, msg_space
    call puts_fd
    inc bx
    jmp .loop
.err:
    mov si, msg_err
    call puts_fd
.done:
    mov si, msg_crlf
    call puts_fd
    mov ah, SYS_EXIT
    xor bx, bx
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

name_buf  times 13 db 0
msg_space db ' ', 0
msg_crlf  db 13, 10, 0
msg_err   db 'ls: error', 0
