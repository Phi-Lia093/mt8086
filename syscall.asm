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
    ; CX = ticks to wait. Busy-wait until tick_count passes target.
    mov cx, [bp-12]
    mov ax, [tick_count]
    add ax, cx
    mov bx, ax                ; target tick
    sti                       ; let IRQ0 advance the counter
.wait:
    mov ax, [tick_count]
    cmp ax, bx
    jb .wait
    cli
    jmp .done

.yield:
    ; no scheduler yet in milestone 1
    jmp .done

.exit:
    ; no scheduler yet; a task that exits hangs here
.exit_loop:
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

