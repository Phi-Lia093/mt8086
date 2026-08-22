; ============================================================
; TASK4.COM - process control demo (M4c)
; fork / waitpid / exit(status) / getpid / getppid / exec / time / uname
; Rows: banner at 21, child at 22, parent at 23.
; The parent finally EXECs TASK1.COM (which prints its hashes again
; on rows 12/13) - visible proof that exec replaced this process.
; ============================================================
org 0x100
bits 16

start:
    mov ah, 9               ; fork
    int 30h
    test ax, ax
    jnz parent

child:
    mov ah, 7               ; goto_xy(22,0)
    mov al, 22
    xor cl, cl
    int 30h
    mov ah, 2
    mov si, msg_child       ; "CHILD ppid="
    int 30h
    mov ah, 13              ; getppid
    int 30h
    call print_hex
    mov ah, 4               ; sleep 20 ticks
    mov cx, 20
    int 30h
    mov ax, 7               ; exit(7)
    mov ah, 0
    int 30h

parent:
    mov ah, 7               ; goto_xy(23,0)
    mov al, 23
    xor cl, cl
    int 30h
    mov ah, 2
    mov si, msg_wait        ; "PARENT waitpid(0)..."
    int 30h
.wait:
    xor bx, bx              ; pid = 0 (any child)
    mov cx, status_buf
    mov ah, 11
    int 30h
    cmp ax, 0xFFFF
    je .wait                ; child alive -> retry
    mov [child_pid], ax
    mov ah, 7               ; goto_xy(23,0) again to overwrite
    mov al, 23
    xor cl, cl
    int 30h
    mov ah, 2
    mov si, msg_reaped      ; "REAPED pid="
    int 30h
    mov ax, [child_pid]
    call print_hex
    mov ah, 2
    mov si, msg_st          ; " st="
    int 30h
    mov ax, [status_buf]
    call print_hex
    mov ah, 23              ; time
    int 30h
    mov [secs], ax
    mov ah, 2
    mov si, msg_sec         ; " sec="
    int 30h
    mov ax, [secs]
    call print_hex
    mov ah, 2
    mov si, msg_una         ; " uname="
    int 30h
    mov cx, uname_buf
    mov ah, 24              ; uname
    int 30h
    mov si, uname_buf
    mov ah, 2
    int 30h

    ; exec TASK1.COM - never returns on success
    mov si, name_task1
    mov ah, 10              ; exec
    int 30h
    ; only reached if exec failed
    mov ah, 2
    mov si, msg_execfail
    int 30h
    mov ax, 1
    mov ah, 0
    int 30h

; print_hex: print ax as 4 hex digits via SYS_PRINT_CHAR (preserves regs)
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
    shr al, 1               ; al = high nibble
    call .nib
    shl bx, 1
    shl bx, 1
    shl bx, 1
    shl bx, 1               ; next nibble up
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
    mov ah, 3               ; putc
    int 30h
    ret

; ---- data ----
msg_child   db 'CHILD ppid=', 0
msg_wait    db 'PARENT waitpid(0)......', 0
msg_reaped  db 'REAPED pid=', 0
msg_st      db ' st=', 0
msg_sec     db ' sec=', 0
msg_una     db ' uname=', 0
msg_execfail db ' EXEC FAILED', 0
msg_crlf    db 13, 10, 0
name_task1  db 'TASK1.COM', 0
status_buf  dw 0
child_pid   dw 0
secs        dw 0
uname_buf   times 16 db 0
