; ============================================================
; 8254 PIT driver
; Channel 0, mode 3 (square wave), PIT_RATE_HZ ticks/sec.
; IRQ0 ISR bumps the global tick counter (scheduler hooks
; come in milestone 2).
; ============================================================

; pit_init: program channel 0 for PIT_RATE_HZ
pit_init:
    push ax
    push cx
    push dx
    mov dx, PIT_FREQ >> 16
    mov ax, PIT_FREQ & 0xFFFF
    mov cx, PIT_RATE_HZ
    div cx                   ; ax = divisor = 1193182 / rate
    mov cx, ax
    mov al, 0x36             ; ch0 | lobyte/hibyte | mode 3 | binary
    out PIT_CMD, al
    mov al, cl
    out PIT_CH0, al
    mov al, ch
    out PIT_CH0, al
    pop dx
    pop cx
    pop ax
    ret

; pit_isr: IRQ0 handler. Bumps the tick, wakes sleeping tasks, and
; PREEMPTS: if the interrupt landed in a task context, save its frame
; and switch to the next ready task (round-robin). The kernel context
; (cur_task == 0xFFFF) is never preempted - it yields cooperatively.
; Frame layout is the SAME canonical 9-register frame as syscall_isr
; (ax at [bp-16] ... bp at [bp]), so sched_save_frame / sched_switch
; work identically for both interrupt sources.
pit_isr:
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
    inc word [tick_count]
    ; wake sleeping tasks whose deadline has passed
    mov cx, N_TASKS
    xor bx, bx
.wake_loop:
    call task_slot_free
    jz .wake_next        ; free slot -> skip
    call tcb_ptr
    cmp byte [es:TCB_STATE], 2
    jne .wake_next
    mov ax, [tick_count]
    cmp [es:TCB_WAKE], ax
    ja .wake_next
    mov byte [es:TCB_STATE], 1
.wake_next:
    inc bx
    loop .wake_loop
    ; EOI must go out BEFORE a possible context switch: once we switch
    ; away this ISR never returns to its own stack, so the acknowledge
    ; has to happen now or the master PIC will withhold further IRQs.
    mov al, PIC_EOI
    out PIC1_CMD, al
    ; preempt only if we interrupted a task, never the kernel
    cmp word [cur_task], 0xFFFF
    je .restore
    mov bx, bp
    call sched_save_frame
    call sched_switch        ; iret's into the next context, never returns
.restore:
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
