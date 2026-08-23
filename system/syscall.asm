; ============================================================
; Syscall gate: software interrupt INT 0x30
;   AH = syscall number (see defs.inc SYS_*)
;   args in registers, see each handler
;   AX = return value for calls that return one
; Frame (BP = sp right after "push bp"; pushes grow DOWNWARD):
;   [bp+2]  iret ip     [bp+4]  iret cs     [bp+6]  iret flags
;   [bp+0]  old bp
;   [bp-2]  old ds      [bp-4]  old es
;   [bp-6]  old di      [bp-8]  old si
;   [bp-10] old dx      [bp-12] old cx
;   [bp-14] old bx      [bp-16] old ax
; ============================================================

syscall_isr:
    push bp
    mov bp, sp
    push ds
    push es
    push di
    push si
    push dx
    push cx
    push bx
    push ax

    mov ax, KERNEL_SEG
    mov ds, ax
    mov es, ax

    mov ax, [bp-16]           ; old ax -> ah = syscall number
    cmp ah, SYS_EXIT
    je .exit
    cmp ah, SYS_SLEEP
    je .sleep
    cmp ah, SYS_YIELD
    je .yield
    cmp ah, SYS_FORK
    je .fork
    cmp ah, SYS_EXEC
    je .exec
    cmp ah, SYS_WAITPID
    je .waitpid
    cmp ah, SYS_GETPID
    je .getpid
    cmp ah, SYS_GETPPID
    je .getppid
    cmp ah, SYS_OPEN
    je .open
    cmp ah, SYS_READ
    je .read
    cmp ah, SYS_FDWRITE
    je .fwrite
    cmp ah, SYS_CLOSE
    je .close
    cmp ah, SYS_LSEEK
    je .lseek
    cmp ah, SYS_MKDIR
    je .mkdir
    cmp ah, SYS_CHDIR
    je .chdir
    cmp ah, SYS_RENAME
    je .rename
    cmp ah, SYS_DUP
    je .dup
    cmp ah, SYS_READDIR
    je .readdir
    cmp ah, SYS_BRK
    je .brk
    cmp ah, SYS_TIME
    je .time
    cmp ah, SYS_UNAME
    je .uname
    cmp ah, SYS_ATA_MASK
    je .ata_mask
    cmp ah, SYS_IOCTL
    je .ioctl
    cmp ah, SYS_UNLINK
    je .unlink
    cmp ah, SYS_DUP2
    je .dup2
    jmp .done

.sleep:
    ; CX = ticks. Tasks block until then; kernel busy-waits.
    mov cx, [bp-12]
    mov bx, bp
    call sched_sleep
    jmp .done

.yield:
    ; cooperative yield to the next ready task
    mov bx, bp
    call sched_yield
    jmp .done

.exit:
    ; terminate the current task; AX = status
    mov ax, [bp-16]
    mov bx, bp
    call proc_exit
.exit_loop:                   ; kernel-only fallback
    sti
    hlt
    jmp .exit_loop

; ---- process control (M4c) ----
.getpid:
    call proc_getpid
    jmp .done_ret
.getppid:
    call proc_getppid
    jmp .done_ret
.time:
    call proc_time
    jmp .done_ret
.uname:
    mov cx, [bp-12]          ; dest offset (caller DS)
    mov bx, bp
    call proc_uname
    jmp .done_ret
.ata_mask:
    mov al, [ata_drive_mask]
    xor ah, ah               ; AX = present-drive bitmask (bit n = drive n)
    jmp .done_ret
.fork:
    mov bx, bp
    call proc_fork
    jmp .done_ret
.exec:
    mov si, [bp-8]           ; path offset (caller DS)
    mov bx, bp
    call proc_exec
    jmp .done_ret            ; only on failure (success never returns)
.waitpid:
    mov ax, [bp-14]          ; want_pid in BX (0 = any child)
    mov cx, [bp-12]          ; &status in CX (0 = none)
    mov bx, bp
    call proc_waitpid
    jmp .done_ret

; ---- fd layer (M4e) ----
.open:
    mov si, [bp-8]           ; path offset (caller DS)
    mov cx, [bp-12]          ; mode
    mov bx, bp
    call fd_open
    jmp .done_ret
.read:
    mov ax, [bp-14]          ; fd
    mov cx, [bp-12]          ; buf offset
    mov dx, [bp-10]          ; len
    mov bx, bp
    call fd_read
    jmp .done_ret
.fwrite:
    mov ax, [bp-14]          ; fd
    mov cx, [bp-12]          ; buf offset
    mov dx, [bp-10]          ; len
    mov bx, bp
    call fd_write
    jmp .done_ret
.close:
    mov ax, [bp-14]          ; fd
    mov bx, bp
    call fd_close
    jmp .done_ret
.lseek:
    mov ax, [bp-14]          ; fd
    mov cx, [bp-12]          ; offset
    mov bx, bp
    call fd_lseek
    jmp .done_ret
.mkdir:
    mov si, [bp-8]           ; path offset (caller DS)
    mov bx, bp
    call dir_mkdir
    jmp .done_ret
.chdir:
    mov si, [bp-8]           ; path offset (caller DS)
    mov bx, bp
    call dir_chdir
    jmp .done_ret
.rename:
    mov si, [bp-8]           ; old path offset (caller DS)
    mov cx, [bp-12]          ; new name offset (caller DS)
    mov bx, bp
    call dir_rename
    jmp .done_ret
.readdir:
    ; SYS_READDIR: BX = entry index, CX = buffer offset (caller DS)
    ; out AX = 0 ok (name copied), 1 end, 0xFFFF error
    mov ax, [bp-14]          ; BX (index)
    mov cx, [bp-12]          ; CX (buffer offset)
    mov bx, bp
    call dir_readdir
    jmp .done_ret
.brk:
    ; SYS_BRK: BX = new break offset (0xFFFF = query current).
    ; out AX = current break (cf=0), or 0xFFFF + CF if out of range.
    mov bx, [bp-14]
    call proc_brk
    jmp .done_ret
.brk_kern:
    mov ax, 0xFFFF
    jmp .done_ret
.dup:
    mov ax, [bp-14]          ; fd
    mov bx, bp
    call fd_dup
    jmp .done_ret
.ioctl:
    mov ax, [bp-14]          ; fd
    mov cx, [bp-12]          ; data
    mov bx, bp
    call fd_ioctl
    jmp .done_ret
.unlink:
    mov si, [bp-8]           ; path offset (caller DS)
    mov bx, bp
    call dir_unlink
    jmp .done_ret
.dup2:
    mov ax, [bp-14]          ; fd (passed in BX)
    mov cx, [bp-12]          ; 0 = redirect console writes to fd
    mov bx, bp
    call fd_dup2
    jmp .done_ret

.done_ret:
    mov [bp-16], ax
    jnc .done
    or byte [bp+6], 1        ; propagate CF into the iret flags word
    jmp .done

.done:
    pop ax
    pop bx
    pop cx
    pop dx
    pop si
    pop di
    pop es
    pop ds
    pop bp
    iret

