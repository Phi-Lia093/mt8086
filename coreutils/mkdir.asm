; MKDIR.COM - create a directory. Args at [TCB_ARGS].
org 0x100
bits 16
%include "defs.inc"

SYS_EXIT  equ 0
SYS_MKDIR equ 19

start:
    mov si, TCB_ARGS
    cmp byte [si], 0
    je .usage
    mov ah, SYS_MKDIR
    int 30h
    jc .err
    mov ah, SYS_EXIT
    xor bx, bx
    int 30h
.err:
    mov si, msg_err
    call puts_fd
    mov si, msg_crlf
    call puts_fd
    mov ah, SYS_EXIT
    mov bx, 1
    int 30h
.usage:
    mov si, msg_usage
    call puts_fd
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

msg_usage db 'usage: mkdir <dir>', 0
msg_err   db 'mkdir: failed', 0
msg_crlf  db 13, 10, 0
