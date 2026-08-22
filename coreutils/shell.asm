; ============================================================
; SHELL.COM - mt8086 mini-shell
; Builtins: cd <path> / exit / help.
; Any other command runs an external <CMD>.COM from FAT16 via
; fork + exec + waitpid. The shell stores the command's arguments
; at [TCB_ARGS] (offset 0x20 of its own page) before forking; the
; child inherits them and exec preserves that region, so the util
; reads its argument string from [0x20].
; ============================================================
org 0x100
bits 16
%include "defs.inc"

SYS_EXIT    equ 0
SYS_FORK    equ 9
SYS_EXEC    equ 10
SYS_WAITPID equ 11
SYS_CHDIR   equ 20
SYS_IOCTL   equ 28

start:
    ; clear the screen
    mov bx, 0
    xor cx, cx
    mov ah, SYS_IOCTL
    int 30h
    mov si, msg_banner
    call puts_fd

main_loop:
    mov si, msg_crlf
    call puts_fd
    mov si, msg_prompt
    call puts_fd

    ; read a line into line_buf (blocking, 1 char at a time)
    mov di, line_buf
.readline:
    mov bx, 0               ; fd 0
    mov cx, chbuf
    mov dx, 1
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
    push di
    mov bx, 0
    mov cx, chbuf
    mov dx, 1
    mov ah, SYS_FDWRITE
    int 30h
    pop di
    mov al, [chbuf]
    mov [di], al
    inc di
    mov ax, di
    sub ax, line_buf
    cmp ax, 60
    jb .readline
    jmp .readline
.back:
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
    xor bx, bx
    int 30h

; ---- parse_line: ds:si = command line ----
parse_line:
    ; skip leading spaces
.skip:
    cmp byte [si], ' '
    jne .have
    inc si
    jmp .skip
.have:
    cmp byte [si], 0
    je .empty
    ; copy the first token to cmd_buf
    mov di, cmd_buf
.tok:
    mov al, [si]
    test al, al
    jz .tok_done
    cmp al, ' '
    je .tok_done
    mov [di], al
    inc di
    inc si
    cmp di, cmd_buf + 8
    jae .tok_done
    jmp .tok
.tok_done:
    mov byte [di], 0
    ; copy the arguments to TCB_ARGS
    jmp .argskip
.argskip:
    cmp byte [si], ' '
    jne .argcopy
    inc si
    jmp .argskip
.argcopy:
    mov di, TCB_ARGS
.acp:
    mov al, [si]
    mov [di], al
    test al, al
    jz .args_done
    inc si
    inc di
    cmp di, TCB_ARGS + 190
    jb .acp
    mov byte [di], 0
.args_done:

    ; builtin: cd
    mov si, cmd_buf
    mov di, str_cd
    call streq
    jc .not_cd
    mov si, TCB_ARGS
    cmp byte [si], 0
    je .cd_usage
    mov ah, SYS_CHDIR
    int 30h
    jc .cd_err
    ret
.cd_err:
    mov si, msg_cd_err
    call puts_fd
    ret
.cd_usage:
    mov si, msg_usage
    call puts_fd
    ret
.not_cd:
    ; builtin: exit
    mov si, cmd_buf
    mov di, str_exit
    call streq
    jc .not_exit
    mov ah, SYS_EXIT
    xor bx, bx
    int 30h
.not_exit:
    ; builtin: help
    mov si, cmd_buf
    mov di, str_help
    call streq
    jc .not_help
    mov si, msg_help
    call puts_fd
    ret
.not_help:
    ; external command: build <CMD>.COM, fork + exec + waitpid
    call build_name
    mov ah, SYS_FORK
    int 30h
    test ax, ax
    jnz .parent
    ; child: exec the util
    mov si, name_buf
    mov ah, SYS_EXEC
    int 30h
    ; exec failed
    mov si, msg_exec_err
    call puts_fd
    mov bx, 1
    mov ah, SYS_EXIT
    int 30h
.parent:
    ; wait for the child
    mov bx, ax
    mov cx, status_buf
    mov ah, SYS_WAITPID
    int 30h
    ret
.empty:
    ret

; build_name: cmd_buf + ".COM" -> name_buf
build_name:
    mov si, cmd_buf
    mov di, name_buf
.bn:
    mov al, [si]
    test al, al
    jz .ext
    mov [di], al
    inc si
    inc di
    jmp .bn
.ext:
    mov si, msg_com
.ext_l:
    mov al, [si]
    test al, al
    jz .done
    mov [di], al
    inc si
    inc di
    jmp .ext_l
.done:
    mov byte [di], 0
    ret

; streq: compare NUL strings ds:si and ds:di. cf=0 if equal.
streq:
    push si
    push di
.loop:
    mov al, [si]
    cmp al, [di]
    jne .no
    test al, al
    jz .yes
    inc si
    inc di
    jmp .loop
.yes:
    pop di
    pop si
    clc
    ret
.no:
    pop di
    pop si
    stc
    ret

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

; ---- data ----
line_buf   times 64 db 0
cmd_buf    times 9 db 0
name_buf   times 13 db 0
chbuf      db 0
status_buf dw 0
str_cd     db 'cd', 0
str_exit   db 'exit', 0
str_help   db 'help', 0
msg_com    db '.COM', 0
msg_banner db 'mt8086 shell: cd/exit/help + ls, cat, mkdir, fork', 0
msg_prompt db 'mt8086> ', 0
msg_bs     db 8, ' ', 8, 0
msg_crlf   db 13, 10, 0
msg_cd_err db 'cd: no such dir', 0
msg_usage  db 'usage', 0
msg_exec_err db 'exec: not found', 0
msg_help   db 'commands: cd <dir> | ls | cat <file> | mkdir <dir> | fork | exit', 0
