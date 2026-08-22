; ============================================================
; task5.asm - SHELL.COM for mt8086 (mini-shell)
; Assembled to a .COM (entry at 0x100, ds=es=ss=cs=task segment).
; All I/O goes through the console device (fd 0):
;   write(fd0)  - text (kernel handles \n \t \b and the cursor)
;   read(fd0)   - blocking, returns 1 char
;   ioctl(0,0)  - clear screen
; Commands:
;   ls  /  cd <path>  /  cat <file>  /  mkdir <dir>  /  exec <com>  /  exit
; ============================================================
org 0x100
bits 16

; ---- syscall numbers ----
SYS_EXIT    equ 0
SYS_SLEEP   equ 4
SYS_YIELD   equ 5
SYS_OPEN    equ 14
SYS_READ    equ 15
SYS_FDWRITE equ 16
SYS_CLOSE   equ 17
SYS_MKDIR   equ 19
SYS_CHDIR   equ 20
SYS_EXEC    equ 10
SYS_READDIR equ 25
SYS_IOCTL   equ 28

start:
    ; clear the screen, write the banner
    mov bx, 0
    xor cx, cx
    mov ah, SYS_IOCTL
    int 30h
    mov si, msg_banner
    call puts_fd
    mov si, msg_crlf
    call puts_fd

main_loop:
    mov si, msg_prompt
    call puts_fd

    ; read a line into line_buf (blocking, 1 char at a time)
    mov di, line_buf
.readline:
    mov bx, 0               ; fd 0
    mov cx, chbuf
    mov dx, 1               ; request 1 char
    mov ah, SYS_READ
    int 30h
    mov al, [chbuf]
    cmp al, 13
    je .done
    cmp al, 27
    je .exit
    cmp al, 8
    je .back
    ; echo the char, then store it
    xor bx, bx              ; fd 0
    mov cx, chbuf           ; buf offset
    mov dx, 1               ; len
    mov ah, SYS_FDWRITE
    int 30h
    mov al, [chbuf]
    mov [di], al
    inc di
    mov ax, di
    sub ax, line_buf
    cmp ax, 60
    jb .readline            ; line too long: drop further input
    jmp .readline
.back:
    ; backspace: erase on screen and step back in the buffer
    cmp di, line_buf
    je .readline
    dec di
    mov si, msg_bs          ; "\b \b"
    call puts_fd
    jmp .readline
.done:
    mov byte [di], 0
    mov si, msg_crlf
    call puts_fd
    mov si, line_buf
    call parse_line
    jmp main_loop
.exit:
    mov ah, SYS_EXIT
    mov bx, 0
    int 30h

; ---- command dispatch ----
; in: ds:si = command line. First token compared against each command.
parse_line:
.skip_spaces:
    cmp byte [si], ' '
    jne .have
    inc si
    jmp .skip_spaces
.have:
    cmp byte [si], 0
    je .done
    mov bx, si               ; save the line start (starts_with clobbers si)
    ; ls
    mov si, bx
    mov di, str_ls
    call starts_with
    jc .not_ls
    call cmd_ls
    jmp .done
.not_ls:
    mov si, bx
    mov di, str_cd
    call starts_with
    jc .not_cd
    call cmd_cd
    jmp .done
.not_cd:
    mov si, bx
    mov di, str_cat
    call starts_with
    jc .not_cat
    call cmd_cat
    jmp .done
.not_cat:
    mov si, bx
    mov di, str_mkdir
    call starts_with
    jc .not_mkdir
    call cmd_mkdir
    jmp .done
.not_mkdir:
    mov si, bx
    mov di, str_exec
    call starts_with
    jc .not_exec
    call cmd_exec
    jmp .done
.not_exec:
    mov si, bx
    mov di, str_exit
    call starts_with
    jc .not_exit
    jmp .exit_cmd
.not_exit:
    mov si, msg_unknown
    call puts_fd
    mov si, msg_crlf
    call puts_fd
.done:
    ret
.exit_cmd:
    mov ah, SYS_EXIT
    mov bx, 0
    int 30h

; starts_with: is the string at ds:si prefixed by ds:di?
; out cf=0 if yes; si advanced past the command + one space.
starts_with:
    push di
.loop:
    mov al, [di]
    test al, al
    jz .matched
    cmp al, [si]
    jne .no
    inc di
    inc si
    jmp .loop
.matched:
    ; skip a trailing space
    cmp byte [si], ' '
    jne .no_space
    inc si
.no_space:
    pop di
    clc
    ret
.no:
    pop di
    stc
    ret

; puts_fd: write the NUL-terminated string at ds:si to fd 0.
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

; cmd_ls: list the cwd via SYS_READDIR, names space-separated.
cmd_ls:
    mov bx, 0                ; entry index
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
    ret

; cmd_cd: cd <path>. ds:si = arg.
cmd_cd:
    cmp byte [si], 0
    je .usage
    mov ah, SYS_CHDIR
    int 30h
    jc .err
    ret
.usage:
    mov si, msg_usage
    call puts_fd
    mov si, msg_crlf
    call puts_fd
    ret
.err:
    mov si, msg_cd_err
    call puts_fd
    mov si, msg_crlf
    call puts_fd
    ret

; cmd_cat: cat <file>. open/read/write in 64-byte chunks.
cmd_cat:
    cmp byte [si], 0
    je .usage
    mov ah, SYS_OPEN
    mov cx, 0                ; read mode
    int 30h
    jc .open_err
    mov bx, ax               ; fd
.loop:
    push bx
    mov cx, name_buf
    mov dx, 64
    mov ah, SYS_READ
    int 30h
    cmp ax, 0xFFFF
    je .read_err
    test ax, ax
    jz .close
    push ax
    xor bx, bx               ; fd 0 (console)
    mov cx, name_buf        ; buf offset
    mov dx, ax              ; len = bytes read
    mov ah, SYS_FDWRITE
    int 30h
    pop ax
    pop bx
    jmp .loop
.close:
    pop bx
    mov ah, SYS_CLOSE
    int 30h
    ret
.read_err:
    pop bx
    mov ah, SYS_CLOSE
    int 30h
    mov si, msg_read_err
    call puts_fd
    mov si, msg_crlf
    call puts_fd
    ret
.open_err:
    mov si, msg_open_err
    call puts_fd
    mov si, msg_crlf
    call puts_fd
    ret
.usage:
    mov si, msg_usage
    call puts_fd
    mov si, msg_crlf
    call puts_fd
    ret

; cmd_mkdir: mkdir <dir>.
cmd_mkdir:
    cmp byte [si], 0
    je .usage
    mov ah, SYS_MKDIR
    int 30h
    jc .err
    ret
.usage:
    mov si, msg_usage
    call puts_fd
    mov si, msg_crlf
    call puts_fd
    ret
.err:
    mov si, msg_mkdir_err
    call puts_fd
    mov si, msg_crlf
    call puts_fd
    ret

; cmd_exec: exec <com>.
cmd_exec:
    cmp byte [si], 0
    je .usage
    mov ah, SYS_EXEC
    int 30h
    mov si, msg_exec_err
    call puts_fd
    mov si, msg_crlf
    call puts_fd
    ret
.usage:
    mov si, msg_usage
    call puts_fd
    mov si, msg_crlf
    call puts_fd
    ret

; ---- data ----
line_buf  times 64 db 0
name_buf  times 64 db 0
chbuf     db 0
str_ls    db 'ls', 0
str_cd    db 'cd', 0
str_cat   db 'cat', 0
str_mkdir db 'mkdir', 0
str_exec  db 'exec', 0
str_exit  db 'exit', 0
msg_banner  db 'mt8086 mini-shell (ls/cd/cat/mkdir/exec/exit)', 0
msg_prompt  db 'mt8086> ', 0
msg_bs      db 8, ' ', 8, 0
msg_space   db ' ', 0
msg_crlf    db 13, 10, 0
msg_unknown db 'unknown command', 0
msg_usage   db 'usage', 0
msg_cd_err  db 'cd: no such dir', 0
msg_err     db 'ls: error', 0
msg_open_err db 'cat: open failed', 0
msg_read_err db 'cat: read error', 0
msg_mkdir_err db 'mkdir: failed', 0
msg_exec_err  db 'exec: failed', 0
