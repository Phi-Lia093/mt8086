; FORK.COM - fork/waitpid demo: the child prints its ppid, sleeps,
; exits(7); the parent reaps it and prints status + uptime + uname.
org 0x100
bits 16
%include "defs.inc"

SYS_EXIT    equ 0
SYS_SLEEP   equ 4
SYS_FORK    equ 9
SYS_WAITPID equ 11
SYS_GETPPID equ 13
SYS_FDWRITE equ 16
SYS_TIME    equ 23
SYS_UNAME   equ 24

start:
    mov ah, SYS_FORK
    int 30h
    test ax, ax
    jnz parent

child:
    mov si, msg_child
    call puts_fd
    mov ah, SYS_GETPPID
    int 30h
    call print_hex
    mov si, msg_crlf
    call puts_fd
    mov ah, SYS_SLEEP
    mov cx, 20
    int 30h
    mov ax, 7
    mov ah, SYS_EXIT
    int 30h

parent:
    mov si, msg_wait
    call puts_fd
.wait:
    xor bx, bx              ; any child
    mov cx, status_buf
    mov ah, SYS_WAITPID
    int 30h
    cmp ax, 0xFFFF
    je .wait
    mov [child_pid], ax
    mov si, msg_reaped
    call puts_fd
    mov ax, [child_pid]
    call print_hex
    mov si, msg_st
    call puts_fd
    mov ax, [status_buf]
    call print_hex
    mov si, msg_sec
    call puts_fd
    mov ah, SYS_TIME
    int 30h
    call print_hex
    mov si, msg_crlf
    call puts_fd
    mov ah, SYS_EXIT
    xor bx, bx
    int 30h

; puts_fd: write the NUL string at ds:si to fd 0.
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
    xor bx, bx              ; fd 0
    mov dx, cx              ; len
    mov cx, si              ; buf offset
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

; putc_fd: write the char in al to fd 0.
putc_fd:
    push ax
    push bx
    push cx
    push dx
    push si
    mov [chbuf], al
    xor bx, bx
    mov cx, chbuf
    mov dx, 1
    mov ah, SYS_FDWRITE
    int 30h
    pop si
    pop dx
    pop cx
    pop bx
    pop ax
    ret

; print_hex: print ax as 4 hex digits via putc_fd.
print_hex:
    push ax
    push bx
    push cx
    mov bx, ax
    mov cx, 4
.ph:
    mov al, bh
    shr al, 1
    shr al, 1
    shr al, 1
    shr al, 1
    call .nib
    shl bx, 1
    shl bx, 1
    shl bx, 1
    shl bx, 1
    loop .ph
    pop cx
    pop bx
    pop ax
    ret
.nib:
    cmp al, 10
    jb .dig
    add al, 'A' - 10
    jmp .put
.dig:
    add al, '0'
.put:
    call putc_fd
    ret

; ---- data ----
msg_child   db 'CHILD ppid=', 0
msg_wait    db 'PARENT waitpid(0)......', 0
msg_reaped  db 13, 10, 'REAPED pid=', 0
msg_st      db ' st=', 0
msg_sec     db ' sec=', 0
msg_crlf    db 13, 10, 0
status_buf  dw 0
child_pid   dw 0
chbuf       db 0
