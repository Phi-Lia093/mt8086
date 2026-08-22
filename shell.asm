; ============================================================
; shell.asm - mini-shell task + brk support (M4g)
; ============================================================
; The shell runs as a task (loaded from FAT16 as SHELL.COM) that
; reads a command line from the keyboard (SYS_GETC) and executes:
;   ls          - list the cwd (root or subdir)
;   cd <path>   - change dir (resolves relative to TCB_CWD)
;   cat <file>  - dump a file (open/read/write)
;   mkdir <dir> - create a dir
;   exec <com>  - exec a .COM file from FAT16 (replaces the shell)
;   exit        - exit the shell
; Each command is a SYS_* call (no raw FAT access from the task).
; The kernel also gets a brk() syscall (SYS_BRK) that reports how
; many pages the task currently owns - a foundation for dynamic
; per-process heap growth later.
; ============================================================

; task_shell: the shell's entry (run as a spawned task).
task_shell:
    ; clear the shell window (rows 18-23), write the banner
    mov al, 18
    call vga_clear_row_task
    mov al, 19
    call vga_clear_row_task
    mov al, 20
    call vga_clear_row_task
    mov al, 21
    call vga_clear_row_task
    mov al, 22
    call vga_clear_row_task
    mov al, 23
    call vga_clear_row_task
    mov ax, 18
    mov [vga_row], ax
    mov word [vga_col], 0
    mov si, msg_shell_banner
    call vga_puts

    ; spawn the demo helper (SHELL2.COM = a tiny "uname" printer)
    mov si, name_shell2
    call task_load_com
    jc .spawn_fail
    mov si, ax
    call task_spawn
    jc .spawn_fail
    jmp .loop
.spawn_fail:
    mov ax, 19
    mov [vga_row], ax
    mov word [vga_col], 0
    mov si, msg_shell_spawn_fail
    call vga_puts
    jmp .loop

.loop:
    ; prompt
    mov ax, 21
    mov [vga_row], ax
    mov word [vga_col], 0
    mov si, msg_shell_prompt
    call vga_puts
    ; read a line (GETC until Enter / ESC)
    mov word [shell_len], 0
    mov word [shell_ptr], shell_line
.readline:
    mov ah, SYS_GETC
    int 0x30
    cmp ax, 0xFFFF
    je .readline          ; no key yet: keep polling (kernel keeps tick alive)
    cmp al, 13
    je .line_done
    cmp al, 27
    je .exit               ; ESC: quit the shell
    cmp al, 8
    je .back
    ; echo the char + store it
    push ax
    call vga_putc
    pop ax
    mov bx, [shell_ptr]
    cmp bx, shell_line+60
    jae .readline          ; line too long: drop the char
    mov [bx], al
    inc word [shell_ptr]
    inc word [shell_len]
    jmp .readline
.back:
    ; backspace: move the cursor left + blank (store nothing)
    mov ax, [vga_col]
    test ax, ax
    jz .readline
    dec ax
    mov [vga_col], ax
    call vga_sync_cursor
    mov al, ' '
    call vga_putc
    mov ax, [vga_col]
    dec ax
    mov [vga_col], ax
    call vga_sync_cursor
    cmp word [shell_len], 0
    jz .readline
    dec word [shell_len]
    dec word [shell_ptr]
    jmp .readline
.line_done:
    ; NUL-terminate, newline, parse
    mov bx, [shell_ptr]
    mov byte [bx], 0
    mov al, 13
    call vga_putc
    mov al, 10
    call vga_putc
    mov si, shell_line
    call shell_parse
    jmp .loop
.exit:
    mov ah, SYS_EXIT
    mov bx, 0
    int 0x30

; vga_clear_row_task: clear one VGA row (in-task helper).
; in al = row
vga_clear_row_task:
    push ax
    push bx
    push cx
    push di
    push es
    xor ah, ah
    mov bx, 80
    mul bx                  ; dx:ax = row*80
    shl ax, 1               ; *2
    mov bx, 0xB800
    mov es, bx
    mov di, ax
    mov ax, 0x0720
    mov cx, 80
.clr:
    mov [es:di], ax
    add di, 2
    loop .clr
    pop es
    pop di
    pop cx
    pop bx
    pop ax
    ret

; ---- shell data (part 1) ----
shell_line  times 64 db 0
shell_ptr   dw 0
shell_len   dw 0
shell_tok   dw 0
shell_fd    dw 0
name_shell2 db 'SHELL2.COM', 0
msg_shell_banner   db 'mt8086 mini-shell (ls/cd/cat/mkdir/exec/exit)', 13, 10, 0
msg_shell_spawn_fail db 'shell: spawn SHELL2 failed', 13, 10, 0
; shell_parse: parse + dispatch one command line (ds:si = shell_line).
shell_parse:
    mov [shell_ptr], si     ; reuse as line cursor
    ; skip leading spaces
.skip:
    cmp byte [si], ' '
    jne .have
    inc si
    mov [shell_ptr], si
    jmp .skip
.have:
    cmp byte [si], 0
    jne .check
    ret                     ; empty line
.check:
    ; compare the first token against each command name
    mov di, cmd_ls
    call shell_starts
    jc .not_ls
    jmp .is_ls
.not_ls:
    mov di, cmd_cd
    call shell_starts
    jc .not_cd
    jmp .is_cd
.not_cd:
    mov di, cmd_cat
    call shell_starts
    jc .not_cat
    jmp .is_cat
.not_cat:
    mov di, cmd_mkdir
    call shell_starts
    jc .not_mkdir
    jmp .is_mkdir
.not_mkdir:
    mov di, cmd_exec
    call shell_starts
    jc .not_exec
    jmp .is_exec
.not_exec:
    mov di, cmd_exit
    call shell_starts
    jc .not_exit
    jmp .is_exit
.not_exit:
    mov si, msg_shell_unknown
    call vga_puts
    ret
.is_ls:
    call shell_ls
    ret
.is_cd:
    call shell_cd
    ret
.is_cat:
    call shell_cat
    ret
.is_mkdir:
    call shell_mkdir
    ret
.is_exec:
    call shell_exec
    ret
.is_exit:
    mov ah, SYS_EXIT
    mov bx, 0
    int 0x30

; shell_starts: does the line start with the string at ds:di?
; in ds:si = line, ds:di = command ; out cf=0 if yes (si = rest)
; NOTE: uses only AX/BX/CX/DX (no BP/DI/SI clobber beyond SI).
shell_starts:
    push di
    push cx
.loop:
    mov al, [di]
    test al, al
    jz .matched           ; command exhausted
    mov ah, [si]
    cmp al, ah
    jne .not_cmd
    inc di
    inc si
    jmp .loop
.matched:
    ; skip a trailing space after the command
    cmp byte [si], ' '
    jne .no_rest
    inc si
.no_rest:
    pop cx
    pop di
    clc
    ret
.not_cmd:
    pop cx
    pop di
    stc
    ret

; shell_ls: list the cwd via SYS_READDIR (one entry per call).
;   SYS_READDIR = 25, in BX = index, CX = buffer offset (caller DS),
;   out AX = 0 ok (name copied), 1 end, 0xFFFF error.
shell_ls:
    mov word [shell_idx], 0
.ls_loop:
    mov bx, [shell_idx]
    mov cx, shell_name
    mov ah, SYS_READDIR
    int 0x30
    cmp ax, 0xFFFF
    je .err
    cmp ax, 1
    je .done
    ; print the name + padding
    mov si, shell_name
    call vga_puts
    mov al, ' '
    call vga_putc
    call vga_putc
    mov al, 13
    call vga_putc
    mov al, 10
    call vga_putc
    inc word [shell_idx]
    jmp .ls_loop
.err:
    mov si, msg_shell_ls_err
    call vga_puts
.done:
    ret

; shell_cd: cd <path>. arg = rest of the line (ds:si).
shell_cd:
    cmp byte [si], 0
    je .need_arg
    mov ah, SYS_CHDIR
    int 0x30
    jc .err
    ret
.need_arg:
    mov si, msg_shell_usage
    call vga_puts
    ret
.err:
    mov si, msg_shell_cd_err
    call vga_puts
    ret

; shell_cat: cat <file>. open/read/write in chunks.
shell_cat:
    cmp byte [si], 0
    je .need_arg
    mov word [shell_fd], 3     ; placeholder, replaced by the real fd
    mov ah, SYS_OPEN
    mov cx, 0                  ; read mode
    int 0x30
    jc .err
    mov [shell_fd], ax
.cat_loop:
    mov bx, [shell_fd]
    mov cx, shell_name
    mov dx, 64
    mov ah, SYS_READ
    int 0x30
    cmp ax, 0xFFFF
    je .close_err
    test ax, ax
    jz .close                 ; EOF
    ; write the chunk to stdout (SYS_WRITE)
    push ax
    mov si, shell_name
    mov cx, ax
    mov ah, SYS_WRITE
    int 0x30
    pop ax
    jmp .cat_loop
.close:
    mov bx, [shell_fd]
    mov ah, SYS_CLOSE
    int 0x30
    ret
.close_err:
    mov si, msg_shell_read_err
    call vga_puts
    ret
.need_arg:
    mov si, msg_shell_usage
    call vga_puts
    ret
.err:
    mov si, msg_shell_open_err
    call vga_puts
    ret

; shell_mkdir: mkdir <dir>.
shell_mkdir:
    cmp byte [si], 0
    je .need_arg
    mov ah, SYS_MKDIR
    int 0x30
    jc .err
    ret
.need_arg:
    mov si, msg_shell_usage
    call vga_puts
    ret
.err:
    mov si, msg_shell_mkdir_err
    call vga_puts
    ret

; shell_exec: exec <com>. Replaces the shell with the .COM.
shell_exec:
    cmp byte [si], 0
    je .need_arg
    mov ah, SYS_EXEC
    int 0x30
    ; only returns on error
    mov si, msg_shell_exec_err
    call vga_puts
    ret
.need_arg:
    mov si, msg_shell_usage
    call vga_puts
    ret

; ---- shell data (part 2) ----
shell_idx   dw 0
shell_name  times 13 db 0
cmd_ls     db 'ls', 0
cmd_cd     db 'cd', 0
cmd_cat    db 'cat', 0
cmd_mkdir  db 'mkdir', 0
cmd_exec   db 'exec', 0
cmd_exit   db 'exit', 0
msg_shell_unknown   db 'unknown command', 13, 10, 0
msg_shell_usage     db 'usage', 13, 10, 0
msg_shell_cd_err    db 'cd: no such dir', 13, 10, 0
msg_shell_ls_err    db 'ls: error', 13, 10, 0
msg_shell_open_err  db 'cat: open failed', 13, 10, 0
msg_shell_read_err  db 'cat: read error', 13, 10, 0
msg_shell_mkdir_err db 'mkdir: failed', 13, 10, 0
msg_shell_exec_err  db 'exec: failed', 13, 10, 0

msg_shell_prompt   db 'mt8086> ', 0