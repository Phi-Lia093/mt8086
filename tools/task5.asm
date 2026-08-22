; ============================================================
; task5.asm - SHELL.COM for mt8086 (M4g mini-shell)
; Assembled to a .COM (entry at 0x100, ds=es=ss=cs=task segment).
; Uses only SYS_* calls (no raw FAT access). Commands:
;   ls            - list the cwd (SYS_READDIR)
;   cd <path>     - SYS_CHDIR
;   cat <file>    - open/read/write (SYS_OPEN/READ/WRITE/CLOSE)
;   mkdir <dir>   - SYS_MKDIR
;   exec <com>    - SYS_EXEC
;   exit / ESC    - SYS_EXIT
; ============================================================
org 0x100
bits 16

; ---- constants (syscall numbers) ----
SYS_EXIT    equ 0
SYS_WRITE   equ 1
SYS_PUTS    equ 2
SYS_PRINT   equ 3
SYS_YIELD   equ 5
SYS_GETC    equ 8
SYS_OPEN    equ 14
SYS_READ    equ 15
SYS_FDWRITE equ 16
SYS_CLOSE   equ 17
SYS_MKDIR   equ 19
SYS_CHDIR   equ 20
SYS_EXEC    equ 10
SYS_READDIR equ 25
SYS_CLEAR   equ 27

start:
    ; banner at row 20 (rows 21-23 stay as the scroll/command area)
    mov al, 20
    mov cl, 0
    mov ah, 7
    int 0x30
    mov si, msg_banner
    mov ah, SYS_PUTS
    int 0x30

main_loop:
    ; prompt at row 21 (each command's output scrolls within 21-23)
    mov al, 21
    mov cl, 0
    mov ah, 7
    int 0x30
    mov si, msg_prompt
    mov ah, SYS_PUTS
    int 0x30

    ; read a line into line_buf (bx = cursor, cx = len)
    mov bx, line_buf
    xor cx, cx
.readline:
    mov ah, SYS_GETC
    int 0x30
    cmp ax, 0xFFFF
    jne .have_key
    mov ah, SYS_YIELD       ; no key: yield, let others run
    int 0x30
    jmp .readline
.have_key:
    cmp al, 13
    je .done
    cmp al, 27
    je .exit
    cmp al, 8
    je .back
    ; echo at the prompt line, col = 8 + len (cx)
    push ax
    push cx
    mov al, 21
    add cl, 8                ; col = 8 + cx
    mov ah, 7
    int 0x30                 ; goto_xy(21, 8+cx)
    pop cx
    pop ax
    push ax
    mov ah, SYS_PRINT
    int 0x30
    pop ax
    cmp cx, 60
    jae .readline           ; line full: drop
    mov [bx], al
    inc bx
    inc cx
    jmp .readline
.back:
    ; backspace
    cmp cx, 0
    je .readline
    dec cx
    dec bx
    mov byte [bx], ' '
    mov si, msg_bs
    mov ah, SYS_PUTS
    int 0x30
    jmp .readline
.done:
    mov byte [bx], 0
    ; (no CRLF here: the prompt redraws at row 21, output goes to row 22)

    ; parse the line
    mov si, line_buf
    call parse_line
    jmp main_loop
.exit:
    mov ah, SYS_EXIT
    mov bx, 0
    int 0x30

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
    call msg_row22
    mov si, msg_unknown
    mov ah, SYS_PUTS
    int 0x30
.done:
    ret
.exit_cmd:
    mov ah, SYS_EXIT
    mov bx, 0
    int 0x30

; msg_row22: position the output cursor at row 22, col 0 (clobbers ax, cl)
msg_row22:
    mov al, 22
    mov ah, SYS_CLEAR
    int 0x30
    mov al, 22
    mov cl, 0
    mov ah, 7
    int 0x30
    ret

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

; cmd_ls: list the cwd via SYS_READDIR.
cmd_ls:
    ; clear + output at row 22 (below the prompt)
    mov al, 22
    mov ah, SYS_CLEAR
    int 0x30
    mov al, 22
    mov cl, 0
    mov ah, 7
    int 0x30
    mov bx, 0                ; entry index
.loop:
    mov cx, name_buf
    mov ah, SYS_READDIR
    int 0x30
    cmp ax, 0xFFFF
    je .err
    cmp ax, 1
    je .done
    mov si, name_buf
    mov ah, SYS_PUTS
    int 0x30
    mov al, ' '
    mov ah, SYS_PRINT
    int 0x30
    inc bx
    jmp .loop
.err:
    call msg_row22
    mov si, msg_err
    mov ah, SYS_PUTS
    int 0x30
.done:
    ret

; cmd_cd: cd <path>. ds:si = arg.
cmd_cd:
    cmp byte [si], 0
    je .usage
    mov ah, SYS_CHDIR
    int 0x30
    jc .err
    ret
.usage:
    call msg_row22
    mov si, msg_usage
    mov ah, SYS_PUTS
    int 0x30
    ret
.err:
    call msg_row22
    mov si, msg_cd_err
    mov ah, SYS_PUTS
    int 0x30
    ret

; cmd_cat: cat <file>. open/read/write in 64-byte chunks.
cmd_cat:
    cmp byte [si], 0
    je .usage
    ; output at row 22
    mov al, 22
    mov ah, SYS_CLEAR
    int 0x30
    mov al, 22
    mov cl, 0
    mov ah, 7
    int 0x30
    mov ah, SYS_OPEN
    mov cx, 0                ; read mode
    int 0x30
    jc .open_err
    mov bx, ax               ; fd
.loop:
    push bx
    mov cx, name_buf
    mov dx, 64
    mov ah, SYS_READ
    int 0x30
    cmp ax, 0xFFFF
    je .read_err
    test ax, ax
    jz .close
    push ax
    mov si, name_buf
    mov cx, ax
    mov ah, SYS_WRITE
    int 0x30
    pop ax
    pop bx
    jmp .loop
.close:
    pop bx
    mov ah, SYS_CLOSE
    int 0x30
    ret
.read_err:
    pop bx
    call msg_row22
    mov si, msg_read_err
    mov ah, SYS_PUTS
    int 0x30
    ret
.open_err:
    call msg_row22
    mov si, msg_open_err
    mov ah, SYS_PUTS
    int 0x30
    ret
.usage:
    call msg_row22
    mov si, msg_usage
    mov ah, SYS_PUTS
    int 0x30
    ret

; cmd_mkdir: mkdir <dir>.
cmd_mkdir:
    cmp byte [si], 0
    je .usage
    mov ah, SYS_MKDIR
    int 0x30
    jc .err
    ret
.usage:
    call msg_row22
    mov si, msg_usage
    mov ah, SYS_PUTS
    int 0x30
    ret
.err:
    call msg_row22
    mov si, msg_mkdir_err
    mov ah, SYS_PUTS
    int 0x30
    ret

; cmd_exec: exec <com>.
cmd_exec:
    cmp byte [si], 0
    je .usage
    mov ah, SYS_EXEC
    int 0x30
    call msg_row22
    mov si, msg_exec_err
    mov ah, SYS_PUTS
    int 0x30
    ret
.usage:
    call msg_row22
    mov si, msg_usage
    mov ah, SYS_PUTS
    int 0x30
    ret

; ---- data ----
line_buf  times 64 db 0
name_buf  times 13 db 0
str_ls    db 'ls', 0
str_cd    db 'cd', 0
str_cat   db 'cat', 0
str_mkdir db 'mkdir', 0
str_exec  db 'exec', 0
str_exit  db 'exit', 0
msg_banner db 'mt8086 mini-shell (ls/cd/cat/mkdir/exec/exit)', 13, 10, 0
msg_prompt db 'mt8086> ', 0
msg_bs     db 8, ' ', 8, 0
msg_unknown db 'unknown command', 0
msg_usage  db 'usage', 0
msg_cd_err db 'cd: no such dir', 0
msg_err    db 'ls: error', 0
msg_open_err db 'cat: open failed', 0
msg_read_err db 'cat: read error', 0
msg_mkdir_err db 'mkdir: failed', 0
msg_exec_err db 'exec: failed', 0

    ; parse the line
    mov si, line_buf
    call parse_line
    jmp main_loop
.exit:
    mov ah, SYS_EXIT
    mov bx, 0
    int 0x30
