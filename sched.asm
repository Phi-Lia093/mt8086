; ============================================================
; sched.asm - task loader + round-robin scheduler (milestone 2a)
; ============================================================
; Context-switch protocol (8086-pure, no pusha):
;   Both ISRs (syscall / pit) push the SAME canonical frame:
;       [sp+0]  ax    (top of stack after 9 pushes)
;       [sp+2]  bx
;       [sp+4]  cx
;       [sp+6]  dx
;       [sp+8]  si
;       [sp+10] di
;       [sp+12] es
;       [sp+14] ds
;       [sp+16] bp
;       [sp+18] iret ip
;       [sp+20] iret cs
;       [sp+22] iret flags
;   sched_switch() runs with ds=KERNEL_SEG, IF=0.
;
; TCB layout (12 bytes/slot):
;   +0  state db   0 free, 1 ready, 2 sleeping, 3 zombie
;   +2  ss    dw   saved stack segment
;   +4  sp    dw   saved stack pointer
;   +6  wake  dw   wake tick for sleeping tasks
;   +8  seg   dw   task segment
;   +10 pid   dw
;
; A .COM task occupies its 64KB slot: PSP at +0x000 (256B),
; code loaded at +0x100, stack top at +0xFC00 (SP init 0xFC00).
; ============================================================

TCB_STATE equ 0
TCB_SS    equ 2
TCB_SP    equ 4
TCB_WAKE  equ 6
TCB_SEG   equ 8
TCB_PID   equ 10
TCB_SIZE  equ 12

; tcb_ptr: in bx=slot, out si=&tcb_table[slot]
tcb_ptr:
    push ax
    mov si, bx
    shl si, 1
    shl si, 1               ; slot*4
    mov ax, si
    shl si, 1               ; slot*8
    add si, ax              ; slot*12
    add si, tcb_table
    pop ax
    ret

; task_seg_of_slot: in ax=slot, out ax=segment
;   seg = TASK_BASE_SEG + slot*0x1000
task_seg_of_slot:
    push bx
    push cx
    mov bx, ax
    mov ax, TASK_BASE_SEG
    mov cx, 12
.shift:
    shl bx, 1
    loop .shift             ; bx = slot*0x1000
    add ax, bx
    pop cx
    pop bx
    ret

; task_find_slot: out cf=0, bx=free slot
task_find_slot:
    push cx
    push si
    mov cx, N_TASKS
    xor bx, bx
.loop:
    call tcb_ptr
    cmp byte [si+TCB_STATE], 0
    je .found
    inc bx
    loop .loop
    stc
    jmp .done
.found:
    clc
.done:
    pop si
    pop cx
    ret

; task_load_com: in ds:si = "NAME.COM" string, ds=KERNEL_SEG
; out: cf=0, bx=slot, es=task segment
task_load_com:
    push si
    call task_find_slot
    jc .fail
    call tcb_ptr
    mov byte [si+TCB_STATE], 1   ; reserve the slot
    mov ax, bx
    call task_seg_of_slot
    mov es, ax                   ; es = task segment
    pop si                       ; name pointer
    call fat_pack_name
    mov si, fat_name_buf
    mov di, 0x0100               ; .COM load / entry address
    call fat_read_file           ; es:di dest, out cx=bytes read
    jc .fail_unreserve
    test cx, cx
    jz .fail_unreserve           ; empty file is useless
    mov ax, es
    clc
    jmp .done
.fail_unreserve:
    call tcb_ptr
    mov byte [si+TCB_STATE], 0   ; free the slot again
    stc
    jmp .done
.fail:
    pop si
    stc
.done:
    ret

; task_spawn: in bx=slot (reserved by task_load_com)
; out: cf=0, ax=pid
task_spawn:
    push cx
    push di
    push es
    call tcb_ptr
    mov ax, [next_pid]
    inc word [next_pid]
    mov [si+TCB_PID], ax
    mov byte [si+TCB_STATE], 1
    mov ax, bx
    call task_seg_of_slot
    mov [si+TCB_SEG], ax
    mov es, ax
    ; fake frame at seg:0xFBE8 (stack top 0xFC00, 24 bytes)
    ; restore order: pop ax,bx,cx,dx,si,di,es,ds,bp then iret ip,cs,flags
    mov di, 0xFC00 - 24
    xor ax, ax
    mov [es:di], ax          ; ax
    mov [es:di+2], ax        ; bx
    mov [es:di+4], ax        ; cx
    mov [es:di+6], ax        ; dx
    mov [es:di+8], ax        ; si
    mov [es:di+10], ax       ; di
    mov ax, es
    mov [es:di+12], ax       ; es = task seg
    mov [es:di+14], ax       ; ds = task seg
    xor ax, ax
    mov [es:di+16], ax       ; bp
    mov word [es:di+18], 0x0100   ; ip = .COM entry
    mov ax, es
    mov [es:di+20], ax       ; cs = task seg
    mov word [es:di+22], 0x0200   ; flags: IF=1
    call tcb_ptr
    mov ax, es
    mov [si+TCB_SS], ax
    mov word [si+TCB_SP], 0xFC00 - 24
    mov ax, [si+TCB_PID]
    clc
    pop es
    pop di
    pop cx
    ret

; sched_save_frame: save the current context's ss/sp.
; in: bx = bp as set by syscall_isr (canonical frame, ax at [bp-16])
sched_save_frame:
    mov ax, bx
    sub ax, 16                 ; ax = frame top = sp to save
    mov cx, ss
    cmp word [cur_task], 0xFFFF
    je .kernel
    push bx
    mov bx, [cur_task]
    call tcb_ptr
    mov [si+TCB_SS], cx
    mov [si+TCB_SP], ax
    pop bx
    ret
.kernel:
    mov [kernel_save_ss], cx
    mov [kernel_save_sp], ax
    ret

; sched_switch: pick the next context and restore it.
; Never returns in the current context.
sched_switch:
    call sched_next          ; out bx = slot to run, or 0xFFFF
    cmp bx, 0xFFFF
    je .restore_kernel
    mov [cur_task], bx
    call tcb_ptr
    mov ax, [si+TCB_SS]
    mov ss, ax
    mov sp, [si+TCB_SP]      ; mov ss immediately followed by mov sp
    jmp sched_restore_regs
.restore_kernel:
    mov word [cur_task], 0xFFFF
    mov ax, [kernel_save_ss]
    mov ss, ax
    mov sp, [kernel_save_sp]
sched_restore_regs:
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

; sched_next: round-robin scan; out bx = slot or 0xFFFF (kernel)
sched_next:
    push cx
    push si
    mov cx, N_TASKS
    mov bx, [cur_task]
    inc bx
.scan:
    cmp bx, N_TASKS
    jb .in_range
    xor bx, bx
.in_range:
    call tcb_ptr
    cmp byte [si+TCB_STATE], 1
    je .found
    inc bx
    loop .scan
    mov bx, 0xFFFF
.found:
    pop si
    pop cx
    ret

; sched_yield: cooperative. in: bx = bp (frame base).
sched_yield:
    call sched_save_frame
    call sched_switch        ; returns here only if kernel re-picked
    ret

; sched_sleep: in bx = bp (frame base), cx = ticks.
; Tasks block; kernel busy-waits.
sched_sleep:
    cmp word [cur_task], 0xFFFF
    je .kernel_wait
    mov ax, [tick_count]
    add ax, cx
    push bx
    mov bx, [cur_task]
    call tcb_ptr
    mov [si+TCB_WAKE], ax
    mov byte [si+TCB_STATE], 2
    pop bx                   ; bx = bp
    call sched_save_frame
    call sched_switch        ; never returns here
    ret
.kernel_wait:
    mov ax, [tick_count]
    add ax, cx
    sti
.kl:
    cmp ax, [tick_count]
    ja .kl
    cli
    ret

; sched_exit: in bx = bp (frame base). Current task terminates.
sched_exit:
    cmp word [cur_task], 0xFFFF
    je .halt
    push bx
    mov bx, [cur_task]
    call tcb_ptr
    mov byte [si+TCB_STATE], 3   ; zombie
    pop bx                   ; bx = bp
    call sched_save_frame
    call sched_switch        ; never returns here
.halt:
    sti
    hlt
    jmp .halt

; ---- scheduler data ----
tcb_table      times N_TASKS*TCB_SIZE db 0
cur_task       dw 0xFFFF          ; 0xFFFF = kernel context
next_pid       dw 1
kernel_save_ss dw 0
kernel_save_sp dw 0

