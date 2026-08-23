; ============================================================
; proc.asm - process control (M4c)
; fork / exec / waitpid / exit(status) / getpid / getppid / time / uname
; ============================================================
; Syscall ABI: handler passes bx = bp (syscall frame base). Caller
; registers are read from the frame ([bp-16]=ax, [bp-12]=cx, [bp-8]=si,
; [bp-2]=caller ds). Error = AX=0xFFFF with CF set (the dispatcher
; propagates CF into the iret flags word).
;
; fork: full page-run copy. Parent gets AX=child pid; the child resumes
; right after `int 0x30` with AX=0 (its copied frame is patched).
; exec: reloads the task's own image from FAT16, resets its fd table,
; rebuilds a fresh fake frame at the stack top, switches away.
; waitpid: AX=pid (0=any), CX=&status. Returns child pid; if the child
; is alive the task blocks in TCB_STATE_WAIT and retries when woken
; (AX=0xFFFF). Child exit wakes the parent via proc_exit.
; ============================================================

; proc_getpid: out ax = current pid
proc_getpid:
    push bx
    mov bx, [cur_task]
    call tcb_ptr
    mov ax, [es:TCB_PID]
    pop bx
    ret

; proc_getppid: out ax = parent pid
proc_getppid:
    push bx
    mov bx, [cur_task]
    call tcb_ptr
    mov ax, [es:TCB_PPID]
    pop bx
    ret

; proc_time: out ax = seconds since boot
proc_time:
    push dx
    push cx
    mov ax, [tick_count]
    xor dx, dx
    mov cx, 100
    div cx
    pop cx
    pop dx
    ret

; proc_uname: in cx = dest offset (caller DS), bx = bp. Writes NUL string.
proc_uname:
    push ds
    push es
    push si
    push di
    push cx
    mov ax, [ss:bx-2]        ; caller's ds (frame lives on SS)
    mov es, ax
    pop di
    mov si, os_uname_str
    mov cx, os_uname_len
    rep movsb
    pop di
    pop si
    pop es
    pop ds
    xor ax, ax
    clc
    ret

; proc_exit: in ax = status, bx = bp. Current task -> zombie, wakes parent.
; If a parent is blocked in waitpid for us, we reap DIRECTLY into its
; pending request: its resume AX becomes our pid and the status is
; written to its status pointer, so the parent's waitpid returns with
; the real result (no "try again" retry dance). Our task slot is freed
; here; our pages are freed by the parent's next waitpid call (they are
; parked in proc_orphan_seg/pages) because we cannot free our own stack.
proc_exit:
    cmp word [cur_task], 0xFFFF
    je .halt
    mov [proc_bp], bx
    mov bx, [cur_task]
    call tcb_ptr
    mov [es:TCB_STATUS], ax
    mov byte [es:TCB_STATE], 3
    mov ax, es
    mov [proc_my_seg], ax     ; my (child) segment
    mov ax, [es:TCB_PAGES]
    mov [proc_my_pages], ax
    mov ax, [es:TCB_PID]
    mov [proc_my_pid], ax    ; my pid
    mov ax, [es:TCB_STATUS]
    mov [proc_my_status], ax ; my status
    call fd_close_pid       ; free this task's open files
    mov ax, [es:TCB_PPID]
    mov [proc_my_ppid], ax   ; my ppid = the waiting parent's pid
    push es                  ; es is clobbered by the scan
    mov byte [proc_woke], 0
    mov cx, N_TASKS
    xor bx, bx
.wscan:
    call task_slot_free
    jz .wnext
    call tcb_ptr
    cmp byte [es:TCB_STATE], TCB_STATE_WAIT
    jne .wnext
    mov ax, [proc_my_ppid]
    cmp [es:TCB_PID], ax     ; waiter is my parent?
    jne .wnext
    mov ax, [es:TCB_WAIT]
    test ax, ax
    jz .wake
    cmp ax, [proc_my_pid]    ; waiter waiting for me?
    jne .wnext
.wake:
    ; es = the parent's TCB segment. Reap ourselves into its pending
    ; waitpid: ready + resume AX = our pid + status written to its ptr.
    mov byte [proc_woke], 1
    mov byte [es:TCB_STATE], 1
    mov si, [es:TCB_SP]
    mov ax, [proc_my_pid]
    mov word [es:si], ax     ; parent resume AX = child pid
    mov bx, [proc_status_ptr]
    test bx, bx
    jz .wnext
    push ds
    mov ax, es               ; the parent's segment is its own data segment
    mov ds, ax
    mov ax, [proc_my_status]
    mov [bx], ax
    pop ds
.wnext:
    inc bx
    loop .wscan
    ; only free the slot (and park our pages) if a parent was direct-reaped.
    ; Otherwise stay a zombie: the parent's later waitpid reaps us normally.
    cmp byte [proc_woke], 0
    je .stay_zombie
    mov bx, [cur_task]
    shl bx, 1
    mov word [task_list + bx], 0xFFFF
    mov ax, [proc_my_seg]
    mov [proc_orphan_seg], ax
    mov ax, [proc_my_pages]
    mov [proc_orphan_pages], ax
.stay_zombie:
    pop es
    mov bx, [proc_bp]
    call sched_save_frame
    call sched_switch        ; never returns for a task
    ret
.halt:
    sti
    hlt
    jmp .halt

; proc_waitpid: in ax = want_pid (0=any), cx = &status (0=none), bx = bp
; out ax = child pid (cf=0); or 0xFFFF with cf=1 if no such child.
; If a matching child is alive, the task blocks; when it exits, proc_exit
; reaps directly into this pending request (resume AX = child pid).
proc_waitpid:
    ; save the arguments BEFORE the orphan cleanup (it clobbers ax/cx)
    mov [proc_want], ax
    mov [proc_status_ptr], cx
    mov [proc_bp], bx
    ; free orphan pages left by a previous direct-reap (see proc_exit)
    mov ax, [proc_orphan_pages]
    test ax, ax
    jz .no_orphan
    mov cx, ax
    mov ax, [proc_orphan_seg]
    mov word [proc_orphan_pages], 0
    call pmm_free_pages
.no_orphan:
    push bx
    mov bx, [cur_task]
    call tcb_ptr
    mov ax, [es:TCB_PID]
    mov [proc_my_pid], ax
    mov ax, es
    mov [proc_cur_seg], ax
    pop bx
    mov cx, N_TASKS
    xor bx, bx
.scan:
    call task_slot_free
    jz .next
    push bx
    call tcb_ptr
    pop bx
    mov ax, [proc_my_pid]
    cmp [es:TCB_PPID], ax
    jne .next
    mov ax, [proc_want]
    test ax, ax
    jz .match
    cmp [es:TCB_PID], ax
    jne .next
.match:
    cmp byte [es:TCB_STATE], 3
    je .reap
    ; child alive -> block; proc_exit will direct-reap into us on exit
    mov es, [proc_cur_seg]
    mov byte [es:TCB_STATE], TCB_STATE_WAIT
    mov ax, [proc_want]
    mov [es:TCB_WAIT], ax
    mov bx, [proc_bp]
    mov word [ss:bx-16], 0xFFFF ; placeholder AX (proc_exit overwrites it)
    call sched_save_frame
    call sched_switch        ; never returns
    ret
.next:
    inc bx
    loop .scan
    mov ax, 0xFFFF
    stc
    ret
.reap:
    ; es = child TCB, bx = child index
    mov ax, [es:TCB_STATUS]
    mov [proc_ch_status], ax
    mov ax, [es:TCB_PID]
    mov [proc_ch_pid], ax
    mov cx, [es:TCB_PAGES]
    mov [proc_ch_pages], cx
    mov ax, es
    mov [proc_ch_seg], ax
    shl bx, 1
    mov word [task_list + bx], 0xFFFF
    ; write the status to the caller's memory
    mov cx, [proc_status_ptr]
    test cx, cx
    jz .no_status
    push es
    push ds
    mov bx, cx               ; bx = status ptr (valid base reg)
    mov ax, [proc_ch_status] ; read BEFORE switching ds to the caller
    push ax
    mov si, [proc_bp]
    mov ax, [ss:si-2]        ; caller's ds (frame lives on SS)
    mov ds, ax
    pop ax
    mov [bx], ax
    pop ds
    pop es
.no_status:
    mov ax, [proc_ch_seg]
    mov cx, [proc_ch_pages]
    call pmm_free_pages
    mov ax, [proc_ch_pid]
    clc
    ret

; proc_fork: in bx = bp. Parent: out ax = child pid (cf=0).
; Child copies resume after int 0x30 with AX=0. Kernel cannot fork.
proc_fork:
    mov [proc_bp], bx
    cmp word [cur_task], 0xFFFF
    je .fail
    push bx
    mov bx, [cur_task]
    call tcb_ptr
    mov ax, [es:TCB_PAGES]
    mov [proc_ch_pages], ax
    mov ax, [es:TCB_PID]
    mov [proc_my_pid], ax
    mov ax, es
    mov [proc_parent_seg], ax
    pop bx
    call task_find_slot
    jc .fail
    mov [proc_ch_slot], bx
    mov ax, [proc_ch_pages]
    call pmm_alloc_pages
    jc .fail
    mov [proc_ch_seg], ax
    mov bx, [proc_ch_slot]
    shl bx, 1
    mov [task_list + bx], ax
    ; copy the parent's whole run into the child
    mov ax, [proc_ch_pages]
    mov cx, 0x800
    mul cx                   ; ax = pages*0x800 words (compute before ds switch)
    mov cx, ax
    mov ax, [proc_ch_seg]
    mov es, ax
    mov ds, [proc_parent_seg]
    xor si, si
    xor di, di
    cld
    rep movsw
    mov ax, KERNEL_SEG
    mov ds, ax
    mov es, [proc_ch_seg]
    ; patch the child TCB
    mov ax, [next_pid]
    inc word [next_pid]
    mov [es:TCB_PID], ax
    mov [proc_child_pid], ax
    ; the child inherits the parent's open files
    mov ax, [proc_my_pid]
    mov bx, [proc_child_pid]
    call fd_fork_inherit
    mov ax, [proc_my_pid]
    mov [es:TCB_PPID], ax
    mov byte [es:TCB_STATE], 1
    mov word [es:TCB_WAKE], 0
    mov ax, [proc_ch_seg]
    mov [es:TCB_SEG], ax
    mov [es:TCB_SS], ax
    ; The child resumes from the CURRENT fork syscall frame - the rep
    ; movsw above copied the parent's whole run (incl. its stack), so
    ; the same frame bytes live at [childseg:proc_bp-16]. Point the
    ; child's TCB there and patch it, so the child iret's right after
    ; its fork int 0x30 with AX=0 (the fork-return child path).
    mov ax, [proc_bp]
    sub ax, 16
    mov bx, [proc_ch_seg]
    mov [es:TCB_SP], ax
    mov [es:TCB_SS], bx
    mov di, ax
    mov word [es:di], 0      ; child AX = 0 (fork return)
    mov [es:di+12], bx       ; es = child seg
    mov [es:di+14], bx       ; ds = child seg
    mov [es:di+20], bx       ; cs = child seg
    mov ax, [proc_child_pid]
    clc
    ret
.fail:
    mov ax, 0xFFFF
    stc
    ret

; proc_brk: in bx = new program break (0xFFFF = query current), bx = bp.
; The break is an offset within the task's segment; it may grow up to
; (window bytes - BRK_STACK_RESERVE) so the stack at the top is safe.
; out ax = current break (cf=0), or ax=0xFFFF + CF if rejected (unchanged).
proc_brk:
    cmp word [cur_task], 0xFFFF
    je .fail
    push bx
    mov bx, [cur_task]
    call tcb_ptr            ; es = task segment
    mov ax, [es:TCB_PAGES]
    mov cl, 12
    shl ax, cl              ; window bytes
    sub ax, BRK_STACK_RESERVE
    mov cx, ax              ; cx = max allowed break
    pop bx
    cmp bx, 0xFFFF
    je .query
    cmp bx, cx
    ja .fail
    mov [es:TCB_BRK], bx
.query:
    mov ax, [es:TCB_BRK]
    clc
    ret
.fail:
    mov ax, 0xFFFF
    stc
    ret

; proc_exec: in si = path offset (caller DS), bx = bp.
; On success never returns (switches to the new image).
proc_exec:
    mov [proc_bp], bx
    mov ax, [ss:bx-2]        ; caller's ds (frame lives on SS)
    mov [proc_caller_ds], ax
    ; copy the path (max 12 chars) from the caller into kernel scratch
    mov ax, KERNEL_SEG
    mov es, ax
    mov di, proc_path_buf
    mov ds, [proc_caller_ds]
    mov cx, 12
.copy:
    mov al, [si]
    mov [es:di], al
    inc si
    inc di
    test al, al
    jz .copied
    loop .copy
    mov byte [es:di-1], 0
.copied:
    mov ax, KERNEL_SEG
    mov ds, ax
    mov si, proc_path_buf
    call fat_pack_name
    mov si, fat_name_buf
    call fat_find_entry      ; cx = size
    jc .fail
    mov [proc_size], cx
    ; current task segment + pages
    mov bx, [cur_task]
    call tcb_ptr
    mov [proc_cur_seg], es
    mov ax, [es:TCB_PAGES]
    mov [proc_pages], ax
    ; size must fit pages*0x1000 - TASK_ENTRY
    mov ax, [proc_pages]
    mov cl, 12
    shl ax, cl
    sub ax, TASK_ENTRY
    cmp ax, [proc_size]
    jb .fail
    ; read the new image into the task segment
    mov ax, KERNEL_SEG
    mov ds, ax
    mov si, fat_name_buf
    mov es, [proc_cur_seg]
    mov di, TASK_ENTRY
    call fat_read_file
    jc .fail
    ; close all fds owned by this pid, KEEPING the console-redirect
    ; target (TCB_OUT) so `cmd > file` survives exec
    mov bx, [cur_task]
    call tcb_ptr
    mov ax, [es:TCB_PID]
    mov dx, [es:TCB_OUT]
    call fd_close_pid_keep
    ; a fresh image starts with a fresh program break (crt0 sets it)
    mov bx, [cur_task]
    call tcb_ptr
    mov word [es:TCB_BRK], 0
    mov ax, [proc_pages]
    mov cl, 12
    shl ax, cl
    sub ax, 24
    mov cx, [proc_cur_seg]
    mov [es:TCB_SS], cx
    mov [es:TCB_SP], ax
    mov di, ax
    xor ax, ax
    mov [es:di], ax
    mov [es:di+2], ax
    mov [es:di+4], ax
    mov [es:di+6], ax
    mov [es:di+8], ax
    mov [es:di+10], ax
    mov ax, cx
    mov [es:di+12], ax       ; es
    mov [es:di+14], ax       ; ds
    xor ax, ax
    mov [es:di+16], ax       ; bp
    mov word [es:di+18], TASK_ENTRY
    mov ax, cx
    mov [es:di+20], ax       ; cs
    mov word [es:di+22], 0x0200  ; flags IF=1
    mov bx, [proc_bp]
    call sched_switch        ; never returns
    ret
.fail:
    mov ax, 0xFFFF
    stc
    ret

; ---- proc data ----
os_uname_str db 'mt8086 v0.5', 0
os_uname_len equ $ - os_uname_str
proc_bp         dw 0
proc_want       dw 0
proc_status_ptr dw 0
proc_my_seg     dw 0            ; exiting task's segment
proc_my_pages   dw 0            ; exiting task's page count
proc_my_status  dw 0            ; exiting task's exit status
proc_orphan_seg dw 0            ; pages to free on the next waitpid
proc_orphan_pages dw 0
proc_woke       db 0            ; proc_exit: a parent was direct-reaped
proc_my_pid     dw 0
proc_my_ppid    dw 0
proc_cur_seg    dw 0
proc_parent_seg dw 0
proc_ch_slot    dw 0
proc_ch_seg     dw 0
proc_ch_pages   dw 0
proc_ch_pid     dw 0
proc_ch_status  dw 0
proc_child_pid  dw 0
proc_size       dw 0
proc_pages      dw 0
proc_caller_ds  dw 0
proc_path_buf   times 16 db 0

