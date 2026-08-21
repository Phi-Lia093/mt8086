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
    cmp ah, SYS_WRITE
    je .write
    cmp ah, SYS_PUTS
    je .puts
    cmp ah, SYS_PRINT_CHAR
    je .print_char
    cmp ah, SYS_SLEEP
    je .sleep
    cmp ah, SYS_YIELD
    je .yield
    cmp ah, SYS_GET_TICK
    je .get_tick
    cmp ah, SYS_GOTO_XY
    je .goto_xy
    cmp ah, SYS_GETC
    je .getc
    jmp .done

.goto_xy:
    ; AL = row, CL = col
    mov ax, [bp-16]
    xor ah, ah
    mov [vga_row], ax
    mov ax, [bp-12]
    xor ah, ah
    mov [vga_col], ax
    call vga_sync_cursor
    jmp .done

.getc:
    ; Blocking read: AX = next buffered char, or 0xFFFF if none.
    ; Tasks block (TCB_STATE_KBD) and are woken by kbd_isr; the
    ; kernel context gets a non-blocking 0xFFFF.
    call kbd_getc
    cmp ax, 0xFFFF
    jne .getc_done
    cmp word [cur_task], 0xFFFF
    je .getc_done
    mov word [bp-16], 0xFFFF   ; task resumes with 0xFFFF, loops on getc
    mov bx, [cur_task]
    call tcb_ptr
    mov byte [si+TCB_STATE], TCB_STATE_KBD
    mov bx, bp
    call sched_save_frame
    call sched_switch          ; woken task resumes after its int 0x30
    ; never returns here for tasks; kernel path exits above
.getc_done:
    mov [bp-16], ax            ; return value in AX
    jmp .done

.get_tick:
    mov ax, [tick_count]
    mov [bp-16], ax           ; return value in AX
    jmp .done

.write:
    ; DS:SI = string, CX = length (string lives in caller's DS)
    mov si, [bp-8]
    mov cx, [bp-12]
    mov ds, [bp-2]
    call vga_write_cx
    jmp .done

.puts:
    mov si, [bp-8]
    mov ds, [bp-2]
    call vga_puts
    jmp .done

.print_char:
    mov ax, [bp-16]
    call vga_putc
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
    ; terminate the current task
    mov bx, bp
    call sched_exit
.exit_loop:                   ; kernel-only fallback
    sti
    hlt
    jmp .exit_loop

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

