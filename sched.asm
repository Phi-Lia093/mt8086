; ============================================================
; sched.asm - task loader + round-robin scheduler (M4b)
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
; TCB-in-process: each task's TCB + fd table live in the task's own
; first page (seg:0x000..0x0FF); code loads at seg:0x100 (TASK_ENTRY).
; Stack at the top of the task's page run (SP init = pages*0x1000 - 24).
; The kernel keeps only task_list[] (TCB segments), cur_task, next_pid
; and kernel_save_ss/sp. All per-task state is in the task's own memory.
; ============================================================

; tcb_ptr: in bx = task index, out es = task's TCB segment. bx preserved.
tcb_ptr:
    push bx
    shl bx, 1
    mov es, [task_list + bx]
    pop bx
    ret

; task_slot_free: in bx = task index, out ZF=1 if the slot is free
task_slot_free:
    push bx
    shl bx, 1
    cmp word [task_list + bx], 0xFFFF
    pop bx
    ret

; task_find_slot: out cf=0, bx = free task index
task_find_slot:
    push cx
    mov cx, N_TASKS
    xor bx, bx
.loop:
    call task_slot_free
    je .found
    inc bx
    loop .loop
    stc
    jmp .done
.found:
    clc
.done:
    pop cx
    ret

; task_load_com: in ds:si = "NAME.COM" string, ds=KERNEL_SEG
; out: cf=0, bx = task index, es = task segment
task_load_com:
    push si
    call fat_pack_name
    mov si, fat_name_buf
    call fat_find_entry          ; out cx = file size
    jc .fail
    mov [ld_size], cx
    call task_find_slot
    jc .fail
    mov [ld_slot], bx
    ; pages = ceil((size + TCB 0x100 + entry 0x100 + stack 0x1000)/0x1000)
    mov ax, [ld_size]
    add ax, 0x21FF
    mov cl, 12
    shr ax, cl
    cmp ax, 16
    ja .fail                     ; needs more than one 64KB window
    mov [ld_pages], ax
    call pmm_alloc_pages         ; in ax=pages, out ax=segment
    jc .fail
    mov bx, [ld_slot]
    shl bx, 1
    mov [task_list + bx], ax     ; register the TCB segment
    mov es, ax
    ; zero the TCB page, then set basics
    xor di, di
    xor ax, ax
    mov cx, 0x80
    rep stosw
    mov bx, [ld_slot]
    mov ax, [ld_pages]
    mov [es:TCB_PAGES], ax
    mov byte [es:TCB_STATE], 1   ; ready
    mov word [es:TCB_PPID], 0    ; parent = kernel (pid 0)
    ; load the file into es:TASK_ENTRY
    mov si, fat_name_buf
    mov di, TASK_ENTRY
    call fat_read_file           ; out cx = bytes read
    jc .fail_free
    test cx, cx
    jz .fail_free
    mov ax, es
    mov bx, [ld_slot]
    pop si
    clc
    ret
.fail_free:
    ; unregister + free the pages
    mov bx, [ld_slot]
    shl bx, 1
    mov ax, [task_list + bx]
    mov word [task_list + bx], 0xFFFF
    mov cx, [ld_pages]
    call pmm_free_pages
    pop si
    stc
    ret
.fail:
    pop si
    stc
    ret

; task_spawn: in bx = task index (TCB registered by task_load_com)
; out: cf=0, ax = pid
task_spawn:
    push cx
    push di
    push es
    call tcb_ptr
    mov ax, [next_pid]
    inc word [next_pid]
    mov [es:TCB_PID], ax
    mov byte [es:TCB_STATE], 1
    ; stack top-24: sp = pages*0x1000 - 24
    ;   (16 pages wraps to 0xFFE8, the real top of a 64KB segment)
    mov ax, [es:TCB_PAGES]
    mov cl, 12
    shl ax, cl
    sub ax, 24
    mov cx, es
    mov [es:TCB_SS], cx
    mov [es:TCB_SP], ax
    ; fake canonical frame at es:sp (restore order: pop 9 regs, iret)
    mov di, ax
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
    mov word [es:di+18], TASK_ENTRY  ; ip = .COM entry
    mov ax, es
    mov [es:di+20], ax       ; cs = task seg
    mov word [es:di+22], 0x0200   ; flags: IF=1
    mov ax, [es:TCB_PID]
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
    mov [es:TCB_SS], cx
    mov [es:TCB_SP], ax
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
    mov ax, [es:TCB_SS]
    mov ss, ax
    mov sp, [es:TCB_SP]      ; mov ss immediately followed by mov sp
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
    mov cx, N_TASKS
    mov bx, [cur_task]
    inc bx
.scan:
    cmp bx, N_TASKS
    jb .in_range
    xor bx, bx
.in_range:
    call task_slot_free
    jz .next             ; free slot -> skip
    call tcb_ptr
    cmp byte [es:TCB_STATE], 1
    je .found
.next:
    inc bx
    loop .scan
    mov bx, 0xFFFF
.found:
    pop cx
    ret

; sched_yield: cooperative. in: bx = bp (frame base).
sched_yield:
    call sched_save_frame
    call sched_switch        ; returns here only if this context is re-picked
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
    mov [es:TCB_WAKE], ax
    mov byte [es:TCB_STATE], 2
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
    mov byte [es:TCB_STATE], 3   ; zombie
    pop bx                   ; bx = bp
    call sched_save_frame
    call sched_switch        ; never returns here
.halt:
    sti
    hlt
    jmp .halt

; ---- scheduler data ----
; task_list: segment of each task's TCB (0xFFFF = free slot)
task_list      times N_TASKS dw 0xFFFF
cur_task       dw 0xFFFF          ; 0xFFFF = kernel context
next_pid       dw 1
kernel_save_ss dw 0
kernel_save_sp dw 0
ld_size        dw 0               ; task_load_com scratch
ld_slot        dw 0
ld_pages       dw 0

