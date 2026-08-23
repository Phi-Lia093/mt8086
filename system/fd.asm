; ============================================================
; fd.asm - file descriptor layer
; ============================================================
; fds 0-255 are system "device files" (0 = console). fds 256+ are
; open files backed by a kernel-global fdtab (fd = FD_BASE + index).
; Each entry is 16 bytes (FD_OWNER..FD_DIROFF in defs.inc); the owner
; pid guards access (kernel context owns owner==0 entries).
;
; During a call the entry is mirrored into kernel scratch fd_ent,
; worked on, and written back.
;
; Syscall ABI: handlers receive bx = bp (syscall frame base, frame
; on SS) and read args from the frame. Error = AX=0xFFFF + CF.
; ============================================================

; fd_entry: in ax = fd. out si = offset into fdtab (kernel DS).
; cf=0 ok; cf=1 bad fd (not in the 256+ file range).
fd_entry:
    sub ax, FD_BASE
    jb .bad
    cmp ax, N_OFILES
    jae .bad
    shl ax, 1
    shl ax, 1
    shl ax, 1
    shl ax, 1               ; ax = (fd-256)*16
    mov si, ax
    clc
    ret
.bad:
    stc
    ret

; fd_ent_load: copy the fdtab entry for [fd_num] into kernel fd_ent.
; out cf=0 ok. Uses kernel DS/es.
fd_ent_load:
    push ax
    push cx
    push si
    push di
    push ds
    push es
    mov ax, KERNEL_SEG
    mov ds, ax
    mov es, ax
    mov ax, [fd_num]
    call fd_entry
    jc .err
    add si, fdtab
    mov di, fd_ent
    mov cx, 8               ; 16 bytes = 8 words
    rep movsw
    clc
    jmp .done
.err:
    stc
.done:
    pop es
    pop ds
    pop di
    pop si
    pop cx
    pop ax
    ret

; fd_ent_store: copy kernel fd_ent back into the fdtab entry for [fd_num].
fd_ent_store:
    push ax
    push cx
    push si
    push di
    push ds
    push es
    mov ax, KERNEL_SEG
    mov ds, ax
    mov es, ax
    mov ax, [fd_num]
    call fd_entry
    jc .err
    add si, fdtab           ; si = fdtab entry offset
    mov di, si
    mov si, fd_ent          ; source = scratch entry
    mov cx, 8               ; 16 bytes = 8 words
    rep movsw
    clc
    jmp .done
.err:
    stc
.done:
    pop es
    pop ds
    pop di
    pop si
    pop cx
    pop ax
    ret

; fd_owner_check: is the fd_ent entry owned by the current caller's PID?
; (kernel context owns owner==0 entries). cf=1 not owned.
fd_owner_check:
    mov ax, [cur_task]
    cmp ax, 0xFFFF
    je .kern
    push es
    push bx
    mov bx, ax
    call tcb_ptr
    mov ax, [es:TCB_PID]
    pop bx
    pop es
    cmp ax, [fd_ent+FD_OWNER]
    jne .bad
    clc
    ret
.kern:
    cmp word [fd_ent+FD_OWNER], 0
    jne .bad
    clc
    ret
.bad:
    stc
    ret

; fd_sector_lba: compute the LBA of a sector within a cluster.
; in ax = cluster, dx = sector offset within cluster
; out fd_sec_lba = lba
fd_sector_lba:
    push bx
    push dx
    mov bx, ax
    sub bx, 2
    mov al, [fat_spc]
    xor ah, ah
    mul bx                  ; (cluster-2)*spc
    add ax, [fat_data_lba]
    pop dx
    add ax, dx
    mov [fd_sec_lba], ax
    pop bx
    ret

; fd_walk: walk the cluster chain to a file sector.
; in ax = sector index within the file ; out ax = cluster,
; dx = sector offset within that cluster. cf=1 chain too short.
fd_walk:
    push cx
    push bx
    mov [fd_tmp], ax        ; sector index
    mov cl, [fat_spc]
    xor ch, ch
    xor dx, dx
    div cx                  ; ax = cluster step, dx = off-in-cluster
    mov [fd_rem], dx
    mov bx, [fd_ent+FD_FIRST]
    test bx, bx
    jz .fail
.step:
    test ax, ax
    jz .have
    push ax
    mov ax, bx
    call fat_get_entry
    cmp ax, 0xFFFF
    je .fail
    mov bx, ax
    pop ax
    dec ax
    jmp .step
.have:
    mov ax, bx
    mov dx, [fd_rem]
    clc
    jmp .done
.fail:
    stc
.done:
    pop bx
    pop cx
    ret

; fd_ensure_sector: make sure the sector at file sector index ax
; exists (allocating clusters as needed for append writes).
; in ax = sector index ; out fd_sec_lba set. cf=1 error.
fd_ensure_sector:
    push cx
    push bx
    mov [fd_tmp], ax
    test ax, ax
    jnz .not_first
    ; sector 0: need the first cluster
    mov ax, [fd_ent+FD_FIRST]
    test ax, ax
    jnz .have_first
    call fat_alloc_cluster
    jc .fail
    mov [fd_ent+FD_FIRST], ax
    mov [fd_ent+FD_CUR], ax
    ; update the dir entry's first-cluster field
    mov ax, [fd_ent+FD_DIRLBA]
    call fat_read_lba
    jc .fail
    mov di, [fd_ent+FD_DIROFF]
    mov ax, [fd_ent+FD_FIRST]
    mov [fat_sector_buf+di+26], ax
    mov ax, [fd_ent+FD_DIRLBA]
    call fat_write_lba
    jc .fail
.have_first:
    mov ax, [fd_ent+FD_FIRST]
    xor dx, dx
    mov [fd_rem], dx
    call fd_sector_lba
    clc
    jmp .done
.not_first:
    ; walk to the last existing sector (sector_idx - 1)
    mov ax, [fd_tmp]
    dec ax
    mov cl, [fat_spc]
    xor ch, ch
    xor dx, dx
    div cx                  ; ax = step to last sector, dx = off-in-cluster
    mov [fd_rem], dx
    mov bx, [fd_ent+FD_FIRST]
    test bx, bx
    jz .fail
.step:
    test ax, ax
    jz .walked
    push ax
    mov ax, bx
    call fat_get_entry
    cmp ax, 0xFFFF
    je .fail
    mov bx, ax
    pop ax
    dec ax
    jmp .step
.walked:
    ; bx = cluster of the last sector; next sector is off+1 in it,
    ; or in a freshly appended cluster if that overflows spc.
    mov ax, [fd_rem]
    inc ax
    mov [fd_rem], ax
    mov cl, [fat_spc]
    xor ch, ch
    cmp ax, cx
    jb .same_cluster
    mov ax, bx
    call fat_append_cluster
    jc .fail
    mov bx, ax
    mov word [fd_rem], 0
.same_cluster:
    mov ax, bx
    mov dx, [fd_rem]
    call fd_sector_lba
    clc
.done:
    pop bx
    pop cx
    ret
.fail:
    stc
    pop bx
    pop cx
    ret

; fd_open: open a file by name.
; in: si = path offset (caller DS), cx = mode, bx = bp.
;     mode: 0 read, 1 write/truncate (create), 2 append (create), 4 create
; out: ax = fd (3+), cf=0 ; ax=0xFFFF, cf=1 error
fd_open:
    mov [fd_bp], bx
    mov [fd_mode_in], cx
    cmp cx, 0
    je .mode_ok
    cmp cx, 1
    je .mode_ok
    cmp cx, 2
    je .mode_ok
    cmp cx, 4
    je .mode_ok
    jmp .err
.mode_ok:
    ; copy the path from the caller (max 12 chars) into fd_path.
    ; NOTE: ds = the caller's segment, so the destination MUST use es
    ; (kernel), otherwise we'd write into the caller's memory at the
    ; kernel's fd_path offset.
    mov ax, [ss:bx-2]       ; caller ds
    push es
    mov ds, ax
    mov ax, KERNEL_SEG
    mov es, ax
    mov di, fd_path
    mov cx, 12
.cp:
    mov al, [si]
    mov [es:di], al
    inc si
    inc di
    test al, al
    jz .cpd
    loop .cp
    mov byte [es:di-1], 0
.cpd:
    pop es
    mov ax, KERNEL_SEG
    mov ds, ax
    ; find a free fd slot (owner == 0)
    mov ax, KERNEL_SEG
    mov es, ax
    mov si, fdtab
    mov cx, N_OFILES
.find:
    cmp word [es:si+FD_OWNER], 0
    je .fdslot
    add si, 16
    loop .find
    jmp .err
.fdslot:
    mov ax, si
    sub ax, fdtab
    shr ax, 1
    shr ax, 1
    shr ax, 1
    shr ax, 1               ; ax = slot index
    add ax, FD_BASE
    mov [fd_num], ax
    ; owner = current task's PID (kernel context: 0); set it in BOTH the
    ; slot and the scratch (fd_ent_store copies the whole scratch over
    ; the slot, so the scratch must carry the owner too)
    mov ax, [cur_task]
    cmp ax, 0xFFFF
    je .owner_kern
    push es
    push bx
    mov bx, ax
    call tcb_ptr
    mov ax, [es:TCB_PID]
    pop bx
    pop es
    jmp .have_owner
.owner_kern:
    xor ax, ax
.have_owner:
    mov [es:si+FD_OWNER], ax
    mov [fd_ent+FD_OWNER], ax
    ; split the path: find the last '/' (bx = its offset, 0 = none)
    mov si, fd_path
    xor bx, bx
    mov cx, 16
.scan:
    mov al, [si]
    test al, al
    jz .scanned
    cmp al, '/'
    jne .scn
    mov bx, si
.scn:
    inc si
    loop .scan
.scanned:
    ; base parent = cwd
    cmp word [cur_task], 0xFFFF
    je .kern_cwd
    push bx
    mov bx, [cur_task]
    call tcb_ptr
    mov ax, [es:TCB_CWD]
    pop bx
    jmp .have_parent
.kern_cwd:
    mov ax, [kern_cwd]       ; kernel-context tests use the kernel cwd
.have_parent:
    mov [fd_parent_cl], ax
    test bx, bx
    jz .name_only
    ; parent path present: terminate it and resolve it
    mov byte [bx], 0
    mov si, fd_path
    call fat_resolve        ; ds = KERNEL_SEG here
    jc .err
    mov [fd_parent_cl], ax
    mov si, bx
    inc si                  ; name part
    jmp .have_name
.name_only:
    mov si, fd_path
.have_name:
    ; pack the name and look it up in the parent dir
    call fat_pack_name
    mov ax, [fd_parent_cl]
    mov si, fat_name_buf
    call fat_lookup_entry   ; cf=1 not found; ax=first, cx=size
    jc .notfound
.found:
    mov [fd_ent+FD_FIRST], ax
    mov [fd_ent+FD_SIZE], cx
    mov ax, [fat_last_lba]
    mov [fd_ent+FD_DIRLBA], ax
    mov ax, [fat_last_off]
    mov [fd_ent+FD_DIROFF], ax
    mov cx, [fd_mode_in]
    cmp cx, 1
    jne .not_trunc
    ; mode 1 = write/truncate
    mov ax, [fd_ent+FD_FIRST]
    test ax, ax
    jz .trunc_done
    call fat_truncate
    ; zero the dir entry's first-cluster + size fields
    mov ax, [fd_ent+FD_DIRLBA]
    call fat_read_lba
    jc .err
    mov di, [fd_ent+FD_DIROFF]
    mov word [fat_sector_buf+di+26], 0
    mov word [fat_sector_buf+di+28], 0
    mov ax, [fd_ent+FD_DIRLBA]
    call fat_write_lba
    jc .err
.trunc_done:
    mov word [fd_ent+FD_FIRST], 0
    mov word [fd_ent+FD_SIZE], 0
.not_trunc:
    mov cx, [fd_mode_in]
    cmp cx, 2
    jne .not_append
    mov ax, [fd_ent+FD_SIZE]
    mov [fd_ent+FD_POS], ax     ; append: start at end
    jmp .open_ok
.not_append:
    mov word [fd_ent+FD_POS], 0
    jmp .open_ok
.notfound:
    ; create when mode asks for it, else error
    mov cx, [fd_mode_in]
    cmp cx, 4
    je .create
    cmp cx, 1
    je .create
    cmp cx, 2
    je .create
    jmp .err
.create:
    mov si, fat_name_buf
    mov ax, [fd_parent_cl]  ; parent dir cluster
    xor bx, bx              ; first cluster = 0 (alloc on first write)
    xor dx, dx              ; size = 0
    mov cl, 0x20            ; archive attr
    call fat_dir_commit
    jc .err
    ; re-find to capture dirlba/diroff
    mov ax, [fd_parent_cl]
    mov si, fat_name_buf
    call fat_lookup_entry
    jc .err
    mov [fd_ent+FD_FIRST], ax
    mov [fd_ent+FD_SIZE], cx
    mov ax, [fat_last_lba]
    mov [fd_ent+FD_DIRLBA], ax
    mov ax, [fat_last_off]
    mov [fd_ent+FD_DIROFF], ax
    mov word [fd_ent+FD_POS], 0
.open_ok:
    mov byte [fd_ent+FD_TYPE], 1    ; file
    mov cx, [fd_mode_in]
    mov byte [fd_ent+FD_MODE], cl
    mov ax, [fd_ent+FD_FIRST]
    mov [fd_ent+FD_CUR], ax
    ; store into the table
    mov ax, [fd_num]
    call fd_ent_store
    jc .err
    mov ax, [fd_num]
    clc
    ret
.err:
    mov ax, 0xFFFF
    stc
    ret

; fd_read: read from a fd.
; in: ax = fd, cx = buf offset (caller DS), dx = len, bx = bp.
; out: ax = bytes read (0 = EOF), cf=0 ; ax=0xFFFF, cf=1 error.
fd_read:
    mov [fd_bp], bx
    mov [fd_num], ax
    mov [fd_buf_off], cx
    mov [fd_len], dx
    mov ax, [ss:bx-2]
    mov [fd_caller_ds], ax
    mov ax, [fd_num]
    cmp ax, 0
    je .kbd
    cmp ax, FD_PART_SWITCH
    je .part_read
    cmp ax, PART_LAST_FD
    jbe .blk
    cmp ax, FD_BASE
    jb .err                  ; reserved device fds: no such device
    ; file read
    mov ax, [fd_num]
    call fd_ent_load
    jc .err
    call fd_owner_check
    jc .err
    cmp byte [fd_ent+FD_TYPE], 1
    jne .err
    mov ax, [fd_len]
    test ax, ax
    jz .eof
    mov ax, [fd_ent+FD_POS]
    cmp ax, [fd_ent+FD_SIZE]
    jae .eof
    ; sector index of the current position
    mov cl, 9
    shr ax, cl
    call fd_walk             ; ax = cluster, dx = off-in-cluster
    jc .err
    call fd_sector_lba       ; sets fd_sec_lba
    mov ax, [fd_sec_lba]
    call fat_read_lba
    jc .err
    ; bytes available from this position to the sector end
    mov si, [fd_ent+FD_POS]
    and si, 511
    mov ax, 512
    sub ax, si
    cmp ax, [fd_len]
    jbe .n1
    mov ax, [fd_len]
.n1:
    mov [fd_n], ax
    ; clamp to EOF
    mov ax, [fd_ent+FD_SIZE]
    sub ax, [fd_ent+FD_POS]
    cmp ax, [fd_n]
    jae .n_ok
    mov [fd_n], ax
.n_ok:
    mov ax, [fd_n]
    test ax, ax
    jz .eof
    ; copy fat_sector_buf+off -> caller buffer (ds=KERNEL, es=caller)
    mov ax, [fd_caller_ds]
    mov es, ax
    mov di, [fd_buf_off]
    mov si, [fd_ent+FD_POS]
    and si, 511
    add si, fat_sector_buf
    mov cx, [fd_n]
    rep movsb
    ; advance position and store the entry back
    mov ax, [fd_ent+FD_POS]
    add ax, [fd_n]
    mov [fd_ent+FD_POS], ax
    mov ax, [fd_num]
    call fd_ent_store
    mov ax, [fd_n]
    clc
    ret
.kbd:
    ; fd 0 = console: blocking read, returns exactly 1 char
    call kbd_getc
    cmp ax, 0xFFFF
    jne .kbd_got
    cmp word [cur_task], 0xFFFF
    je .eof                  ; kernel context: no data, return 0
    mov bx, [cur_task]
    call tcb_ptr
    mov ax, [fd_caller_ds]
    mov [es:TCB_RDSEG], ax   ; pending buffer segment
    mov ax, [fd_buf_off]
    mov [es:TCB_RDBCK], ax   ; pending buffer offset
    mov byte [es:TCB_STATE], TCB_STATE_KBD
    mov bx, [fd_bp]
    mov word [ss:bx-16], 0xFFFF   ; placeholder; kbd_isr sets AX=1
    call sched_save_frame
    call sched_switch
    ; never returns here for a task (iret delivers char + AX=1)
.kbd_got:
    mov bx, ax               ; saved char
    mov ax, [fd_caller_ds]
    mov es, ax
    mov di, [fd_buf_off]
    mov [es:di], bl
    mov ax, 1
    clc
    ret
.eof:
    xor ax, ax
    clc
    ret
.blk:
    call fd_blk_read
    ret
.part_read:
    call fd_part_read
    ret
.err:
    mov ax, 0xFFFF
    stc
    ret

; fd_write: write to a fd.
; in: ax = fd, cx = buf offset (caller DS), dx = len, bx = bp.
; out: ax = bytes written, cf=0 ; ax=0xFFFF, cf=1 error.
fd_write:
    mov [fd_bp], bx
    mov [fd_num], ax
    mov [fd_buf_off], cx
    mov [fd_len], dx
    mov ax, [ss:bx-2]
    mov [fd_caller_ds], ax
    mov ax, [fd_num]
    cmp ax, 0
    je .console
    cmp ax, FD_PART_SWITCH
    je .part_write
    cmp ax, PART_LAST_FD
    jbe .blk
    cmp ax, FD_BASE
    jb .err                  ; reserved device fds: no such device
    mov ax, [fd_num]
    call fd_ent_load
    jc .err
    call fd_owner_check
    jc .err
    cmp byte [fd_ent+FD_TYPE], 1
    jne .err
    cmp byte [fd_ent+FD_MODE], 0
    je .err                  ; read-only fd
    jmp fd_file_write
.console:
    ; fd 0: if TCB_OUT is set (dup2'd), route to that file fd instead
    cmp word [cur_task], 0xFFFF
    je .con_direct
    push bx
    mov bx, [cur_task]
    call tcb_ptr            ; es = task segment
    mov ax, [es:TCB_OUT]
    pop bx
    test ax, ax
    jz .con_direct
    mov [fd_num], ax
    mov ax, [fd_num]
    call fd_ent_load
    jc .err
    call fd_owner_check
    jc .err
    cmp byte [fd_ent+FD_TYPE], 1
    jne .err
    cmp byte [fd_ent+FD_MODE], 0
    je .err
    jmp fd_file_write
.con_direct:
    ; fd 0: console write, the kernel handles the cursor
    mov si, [fd_buf_off]
    mov cx, [fd_len]
    mov ds, [fd_caller_ds]
    call vga_con_write
    mov ax, KERNEL_SEG
    mov ds, ax
    mov ax, [fd_len]
    clc
    ret
.blk:
    call fd_blk_write
    ret
.part_write:
    call fd_part_write
    ret
.err:
    mov ax, 0xFFFF
    stc
    ret

; fd_file_write: append/in-place write loop using the scratch entry.
fd_file_write:
    mov word [fd_ret], 0
.loop:
    mov ax, [fd_len]
    test ax, ax
    jz .done
    mov ax, [fd_ent+FD_POS]
    cmp ax, [fd_ent+FD_SIZE]
    jae .append
    ; in-place: sector exists, walk to it and read (RMW)
    mov cl, 9
    shr ax, cl               ; sector index
    call fd_walk
    jc .err
    call fd_sector_lba
    mov ax, [fd_sec_lba]
    call fat_read_lba
    jc .err
    jmp .have
.append:
    ; appending: ensure the sector exists (may allocate clusters)
    mov ax, [fd_ent+FD_POS]
    mov cl, 9
    shr ax, cl               ; sector index
    call fd_ensure_sector
    jc .err
    ; mid-sector append -> read the existing partial sector for RMW
    mov ax, [fd_ent+FD_POS]
    and ax, 511
    jz .have
    mov ax, [fd_sec_lba]
    call fat_read_lba
    jc .err
.have:
    ; off in sector, n = min(len, 512 - off)
    mov ax, [fd_ent+FD_POS]
    and ax, 511
    mov si, ax
    mov ax, 512
    sub ax, si
    cmp ax, [fd_len]
    jbe .n1
    mov ax, [fd_len]
.n1:
    mov [fd_n], ax
    ; grow size if this extends the file
    mov ax, [fd_ent+FD_POS]
    add ax, [fd_n]
    cmp ax, [fd_ent+FD_SIZE]
    jbe .sz_ok
    mov [fd_ent+FD_SIZE], ax
.sz_ok:
    ; copy caller buf -> fat_sector_buf+off (es=KERNEL dest, ds=caller src)
    mov si, [fd_buf_off]     ; read all kernel vars while ds = KERNEL_SEG
    mov ax, [fd_caller_ds]
    mov bx, ax               ; bx = caller ds
    mov ax, KERNEL_SEG
    mov es, ax
    mov di, [fd_ent+FD_POS]
    and di, 511
    add di, fat_sector_buf
    mov cx, [fd_n]
    mov ds, bx
    rep movsb
    mov ax, KERNEL_SEG
    mov ds, ax
    ; write the sector back
    mov ax, [fd_sec_lba]
    call fat_write_lba
    jc .err
    ; advance position, buffer, remaining length, total
    mov ax, [fd_ent+FD_POS]
    add ax, [fd_n]
    mov [fd_ent+FD_POS], ax
    mov ax, [fd_buf_off]
    add ax, [fd_n]
    mov [fd_buf_off], ax
    mov ax, [fd_len]
    sub ax, [fd_n]
    mov [fd_len], ax
    mov ax, [fd_ret]
    add ax, [fd_n]
    mov [fd_ret], ax
    ; sync the dir entry size after each sector
    mov ax, [fd_ent+FD_DIRLBA]
    mov di, [fd_ent+FD_DIROFF]
    mov cx, [fd_ent+FD_SIZE]
    call fat_update_size
    jc .err
    jmp .loop
.done:
    mov ax, [fd_num]
    call fd_ent_store
    mov ax, [fd_ret]
    clc
    ret
.err:
    mov ax, [fd_num]
    call fd_ent_store
    mov ax, 0xFFFF
    stc
    ret

; ============================================================
; Block-device fds (1..20) + root-partition switch (fd 21)
; ============================================================

; fd_blk_setup: resolve [fd_num] -> [dev_drive], [dev_base], [dev_base_hi].
; cf=1 invalid fd or empty partition slot.
fd_blk_setup:
    mov ax, [fd_num]
    cmp ax, FD_DISK_0
    jb .bad
    cmp ax, 4
    jbe .disk
    cmp ax, PART_LAST_FD
    jbe .part
    jmp .bad
.disk:
    dec ax
    mov [dev_drive], al
    mov word [dev_base], 0
    mov byte [dev_base_hi], 0
    clc
    ret
.part:
    sub ax, FD_PART_0 - 1        ; part_n = fd - 4  (1..16)
    call part_lookup             ; ax = n -> dl = drive, si = entry
    jc .bad
    mov [dev_drive], dl
    mov ax, [si+PART_START]
    mov [dev_base], ax
    mov al, [si+PART_START_HI]
    mov [dev_base_hi], al
    clc
    ret
.bad:
    stc
    ret

; fd_dev_pos_get: in ax = fd, out dx:ax = 32-bit stream position
fd_dev_pos_get:
    push bx
    shl ax, 1
    shl ax, 1
    mov bx, ax
    mov ax, [dev_pos+bx]
    mov dx, [dev_pos+bx+2]
    pop bx
    ret

; fd_dev_pos_set: in ax = fd, cx = low, dx = high
fd_dev_pos_set:
    push bx
    shl ax, 1
    shl ax, 1
    mov bx, ax
    mov [dev_pos+bx], cx
    mov [dev_pos+bx+2], dx
    pop bx
    ret

; fd_blk_read: stream read from a block-device fd.
; in: [fd_num] 1..20, [fd_buf_off], [fd_len], [fd_caller_ds]
; out: ax = bytes read, cf=0; 0xFFFF, cf=1 on error.
fd_blk_read:
    mov word [fd_ret], 0
    call fd_blk_setup
    jc .err
    mov ax, [fd_num]
    call fd_dev_pos_get
    mov [dev_pos_tmp], ax
    mov [dev_pos_tmp+2], dx
.loop:
    mov ax, [fd_len]
    test ax, ax
    jz .done
    ; pos = dev_pos_tmp (32-bit dx:ax)
    mov ax, [dev_pos_tmp]
    mov dx, [dev_pos_tmp+2]
    ; pos = dev_pos_tmp (32-bit dx:ax)
    mov ax, [dev_pos_tmp]
    mov dx, [dev_pos_tmp+2]
    ; keep the two halves (si = pos low, di = pos high) so the
    ; cl-based shifts below never touch cx (the LBA accumulator)
    mov si, ax
    mov di, dx
    ; bx = byte offset in sector = pos_low & 511
    mov bx, ax
    and bx, 511
    ; pos_high << 7 -> ax, saved to si after pos_low is consumed
    mov ax, di
    shl ax, 1
    shl ax, 1
    shl ax, 1
    shl ax, 1
    shl ax, 1
    shl ax, 1
    shl ax, 1
    ; pos_low >> 9 -> dx
    mov dx, si
    mov cl, 9
    shr dx, cl
    mov si, ax              ; si = pos_high << 7
    ; pos_high >> 9 -> al (LBA[23:16])
    mov ax, di
    mov cl, 9
    shr ax, cl
    ; NOW assemble cx (no further cl ops until dev_read_lba)
    mov cx, dx
    add cx, si              ; cx = LBA[15:0]
    ; sector LBA += partition base (24-bit): cx += dev_base, al += carry+base_hi
    add cx, [dev_base]
    mov dl, 0
    adc dl, 0               ; carry
    mov dh, [dev_base_hi]
    add al, dl
    add al, dh              ; al = LBA[23:16]
    ; n = min(len, 512 - off)
    mov dx, 512
    sub dx, bx
    cmp dx, [fd_len]
    jbe .n1
    mov dx, [fd_len]
.n1:
    test dx, dx
    jz .done
    mov [fd_n], dx
    mov dl, [dev_drive]
    call dev_read_lba
    jc .err
    ; copy fat_sector_buf+off -> caller buffer
    mov ax, [fd_caller_ds]
    mov es, ax
    mov di, [fd_buf_off]
    mov si, bx
    add si, fat_sector_buf
    mov cx, [fd_n]
    rep movsb
    ; advance pos / buf / len / total
    mov ax, [fd_n]
    mov cx, [dev_pos_tmp]
    add cx, ax
    mov [dev_pos_tmp], cx
    adc word [dev_pos_tmp+2], 0
    mov ax, [fd_buf_off]
    add ax, [fd_n]
    mov [fd_buf_off], ax
    mov ax, [fd_len]
    sub ax, [fd_n]
    mov [fd_len], ax
    mov ax, [fd_ret]
    add ax, [fd_n]
    mov [fd_ret], ax
    jmp .loop
.done:
    mov ax, [fd_num]
    mov cx, [dev_pos_tmp]
    mov dx, [dev_pos_tmp+2]
    call fd_dev_pos_set
    mov ax, [fd_ret]
    clc
    ret
.err:
    mov ax, [fd_num]
    mov cx, [dev_pos_tmp]
    mov dx, [dev_pos_tmp+2]
    call fd_dev_pos_set
    mov ax, 0xFFFF
    stc
    ret

; fd_blk_write: stream write to a block-device fd (RMW for partial sectors).
; in: [fd_num] 1..20, [fd_buf_off], [fd_len], [fd_caller_ds]
; out: ax = bytes written, cf=0; 0xFFFF, cf=1 on error.
fd_blk_write:
    mov word [fd_ret], 0
    call fd_blk_setup
    jc .err
    mov ax, [fd_num]
    call fd_dev_pos_get
    mov [dev_pos_tmp], ax
    mov [dev_pos_tmp+2], dx
.loop:
    mov ax, [fd_len]
    test ax, ax
    jz .done
    ; lba / off from pos (same math as fd_blk_read)
    mov ax, [dev_pos_tmp]
    mov dx, [dev_pos_tmp+2]
    mov si, ax
    mov di, dx
    mov bx, ax
    and bx, 511
    mov ax, di
    shl ax, 1
    shl ax, 1
    shl ax, 1
    shl ax, 1
    shl ax, 1
    shl ax, 1
    shl ax, 1
    mov dx, si
    mov cl, 9
    shr dx, cl
    mov si, ax              ; si = pos_high << 7
    mov ax, di
    mov cl, 9
    shr ax, cl
    mov cx, dx
    add cx, si              ; cx = LBA[15:0]
    add cx, [dev_base]
    mov dl, 0
    adc dl, 0
    mov dh, [dev_base_hi]
    add al, dl
    add al, dh              ; al = LBA[23:16]
    ; n = min(len, 512 - off)
    mov dx, 512
    sub dx, bx
    cmp dx, [fd_len]
    jbe .n1
    mov dx, [fd_len]
.n1:
    test dx, dx
    jz .done
    mov [fd_n], dx
    ; read-modify-write unless we cover a full sector at offset 0
    cmp bx, 0
    jne .rmw
    cmp word [fd_n], 512
    je .have
.rmw:
    mov dl, [dev_drive]
    call dev_read_lba
    jc .err
.have:
    ; copy caller buffer -> fat_sector_buf+off (ds=caller, es=KERNEL)
    mov ax, [fd_caller_ds]
    mov ds, ax
    mov si, [fd_buf_off]
    mov ax, KERNEL_SEG
    mov es, ax
    mov di, bx
    add di, fat_sector_buf
    mov cx, [fd_n]
    rep movsb
    mov ax, KERNEL_SEG
    mov ds, ax
    mov dl, [dev_drive]
    call dev_write_lba
    jc .err
    ; advance pos / buf / len / total
    mov ax, [fd_n]
    mov cx, [dev_pos_tmp]
    add cx, ax
    mov [dev_pos_tmp], cx
    adc word [dev_pos_tmp+2], 0
    mov ax, [fd_buf_off]
    add ax, [fd_n]
    mov [fd_buf_off], ax
    mov ax, [fd_len]
    sub ax, [fd_n]
    mov [fd_len], ax
    mov ax, [fd_ret]
    add ax, [fd_n]
    mov [fd_ret], ax
    jmp .loop
.done:
    mov ax, [fd_num]
    mov cx, [dev_pos_tmp]
    mov dx, [dev_pos_tmp+2]
    call fd_dev_pos_set
    mov ax, [fd_ret]
    clc
    ret
.err:
    mov ax, [fd_num]
    mov cx, [dev_pos_tmp]
    mov dx, [dev_pos_tmp+2]
    call fd_dev_pos_set
    mov ax, 0xFFFF
    stc
    ret

; fd_part_write: write to fd 21 - parse a decimal (or raw-byte) partition
; number from the caller buffer and select it as the current root.
fd_part_write:
    mov ax, [fd_len]
    mov [fd_ret], ax
    test ax, ax
    jz .err
    mov ax, [fd_caller_ds]
    mov es, ax
    mov si, [fd_buf_off]
    mov cx, [fd_len]
    xor dx, dx              ; value
    xor bx, bx              ; digit count
.parse:
    mov al, [es:si]
    cmp al, '0'
    jb .parsed
    cmp al, '9'
    ja .parsed
    sub al, '0'
    xor ah, ah
    push cx
    mov cx, dx
    shl cx, 1
    mov bx, cx
    shl cx, 1
    shl cx, 1
    add cx, bx
    add cx, ax
    mov dx, cx
    pop cx
    inc bx
    inc si
    loop .parse
.parsed:
    test bx, bx
    jnz .have
    ; no digits: treat the first buffer byte as a raw value
    mov al, [es:si]
    xor ah, ah
    mov dx, ax
.have:
    cmp dx, MAX_PART_N
    ja .err
    mov ax, dx
    call part_select
    jc .err
    mov ax, [fd_ret]
    clc
    ret
.err:
    mov ax, 0xFFFF
    stc
    ret

; fd_part_read: read from fd 21 - the current root partition as ASCII.
fd_part_read:
    mov ax, [fd_len]
    test ax, ax
    jz .eof
    ; build decimal of cur_part (0..16, at most 2 digits)
    mov al, [cur_part]
    xor ah, ah
    mov cx, 10
    xor dx, dx
    div cx                  ; ax = tens, dx = ones
    mov bx, ax
    mov ax, dx
    add al, '0'
    mov [dev_num_buf+1], al
    mov al, bl
    add al, '0'
    mov [dev_num_buf], al
    xor bx, bx
    cmp byte [dev_num_buf], '0'
    jne .have
    mov bx, 1               ; skip the leading zero
.have:
    mov si, bx
    add si, dev_num_buf
    mov ax, 2
    sub ax, bx              ; digit count
    cmp ax, [fd_len]
    jbe .n
    mov ax, [fd_len]
.n:
    mov [fd_n], ax
    test ax, ax
    jz .nul
    mov ax, [fd_caller_ds]
    mov es, ax
    mov di, [fd_buf_off]
    mov cx, [fd_n]
    rep movsb
.nul:
    mov ax, [fd_n]
    clc
    ret
.eof:
    xor ax, ax
    clc
    ret

; fd_close: in ax = fd, bx = bp. out ax = 0.
fd_close:
    mov [fd_bp], bx
    mov [fd_num], ax
    cmp ax, FD_BASE
    jb .ok                   ; device fds: no-op
    mov ax, [fd_num]
    call fd_ent_load
    jc .err
    call fd_owner_check
    jc .err
    mov ax, KERNEL_SEG
    mov es, ax
    mov ax, [fd_num]
    call fd_entry
    jc .err
    add si, fdtab
    mov cx, 8
    xor ax, ax
.clr:
    mov [es:si], ax
    add si, 2
    loop .clr
.ok:
    xor ax, ax
    clc
    ret
.err:
    mov ax, 0xFFFF
    stc
    ret

; fd_lseek: in ax = fd, cx = offset, bx = bp. out ax = new pos.
fd_lseek:
    mov [fd_bp], bx
    mov [fd_num], ax
    mov [fd_off], cx
    cmp ax, FD_BASE
    jae .file
    ; device block fds (1..20) are seekable; console and part-switch are not
    cmp ax, FD_DISK_0
    jb .err
    cmp ax, PART_LAST_FD
    ja .err
    mov ax, [fd_num]
    mov cx, [fd_off]
    xor dx, dx
    call fd_dev_pos_set
    mov ax, [fd_off]
    clc
    ret
.file:
    mov ax, [fd_num]
    call fd_ent_load
    jc .err
    call fd_owner_check
    jc .err
    cmp byte [fd_ent+FD_TYPE], 1
    jne .err
    mov ax, [fd_off]
    mov [fd_ent+FD_POS], ax
    mov ax, [fd_num]
    call fd_ent_store
    mov ax, [fd_off]
    clc
    ret
.err:
    mov ax, 0xFFFF
    stc
    ret

; fd_dup: in ax = fd, bx = bp. out ax = new fd.
; Copies the descriptor (independent copy, same current offset).
fd_dup:
    mov [fd_bp], bx
    mov [fd_num], ax
    cmp ax, FD_BASE
    jb .device
    mov ax, KERNEL_SEG
    mov es, ax
    mov si, fdtab
    mov cx, N_OFILES
.find:
    cmp word [es:si+FD_OWNER], 0
    je .found
    add si, 16
    loop .find
    jmp .err
.found:
    mov ax, si
    sub ax, fdtab
    shr ax, 1
    shr ax, 1
    shr ax, 1
    shr ax, 1
    add ax, FD_BASE
    mov [fd_dup_new], ax
    ; load the source entry, store into the new slot (owner copied)
    mov ax, [fd_num]
    call fd_ent_load
    jc .err
    mov ax, [fd_dup_new]
    call fd_ent_store
    jc .err
    mov ax, [fd_dup_new]
    clc
    ret
.device:
    ; device fds are global/shared: dup returns the same fd number
    clc
    ret
.err:
    mov ax, 0xFFFF
    stc
    ret

; fd_dup2: in ax = old file fd, cx = new fd (0 = console), bx = bp.
; Redirects the task's console writes (fd 0) to the given open file fd,
; stored in TCB_OUT so it survives exec. out ax = 0 (cf=0), or 0xFFFF+CF.
fd_dup2:
    cmp word [cur_task], 0xFFFF
    je .err
    test cx, cx
    jnz .err                ; only console redirect is supported for now
    mov [fd_bp], bx
    mov [fd_num], ax
    cmp ax, FD_BASE
    jb .err
    call fd_ent_load
    jc .err
    call fd_owner_check
    jc .err
    cmp byte [fd_ent+FD_TYPE], 1
    jne .err
    push bx
    mov bx, [cur_task]
    call tcb_ptr            ; es = task segment
    mov ax, [fd_num]
    mov [es:TCB_OUT], ax
    pop bx
    xor ax, ax
    clc
    ret
.err:
    mov ax, 0xFFFF
    stc
    ret

; fd_ioctl: in ax = fd, cx = data, bx = bp. out ax = 0 ok, 0xFFFF+CF err.
; Console (fd 0): data 0 = clear screen and home the cursor.
fd_ioctl:
    mov [fd_bp], bx
    mov [fd_num], ax
    mov [fd_off], cx
    cmp ax, 0
    jne .err
    mov ax, [fd_off]
    test ax, ax
    jnz .err
    call vga_console_clear
    xor ax, ax
    clc
    ret
.err:
    mov ax, 0xFFFF
    stc
    ret

; fd_close_pid_keep: like fd_close_pid but keeps the fdtab entry for the
; file fd in dx (used by exec so `cmd > file` survives the image load).
fd_close_pid_keep:
    mov [fd_keep], dx
fd_close_pid:
    ; free every fdtab entry owned by pid in ax. (used by exec/exit)
    push ax
    push bx
    push cx
    push si
    push es
    mov [fd_pid], ax
    mov ax, KERNEL_SEG
    mov es, ax
    mov si, fdtab
    mov cx, N_OFILES
.loop:
    mov ax, [es:si+FD_OWNER]
    cmp ax, [fd_pid]
    jne .next
    mov word [es:si+FD_OWNER], 0
.next:
    add si, 16
    loop .loop
    ; re-open the keep entry if requested
    mov dx, [fd_keep]
    test dx, dx
    jz .done
    sub dx, FD_BASE
    shl dx, 1
    shl dx, 1
    shl dx, 1
    shl dx, 1               ; dx = keep index * 16
    add si, dx              ; (si already = fdtab + N_OFILES*16)
    sub si, N_OFILES * 16
    mov ax, [fd_pid]
    mov [es:si+FD_OWNER], ax
.done:
    mov word [fd_keep], 0
    pop es
    pop si
    pop cx
    pop bx
    pop ax
    ret

; fd_fork_inherit: copy every fdtab entry owned by pid in ax into a free
; slot owned by pid in bx (fork: the child inherits open files).
fd_fork_inherit:
    push ax
    push bx
    push cx
    push dx
    push si
    push di
    push es
    mov [fd_pid], ax        ; parent
    mov [fd_pid2], bx       ; child
    mov ax, KERNEL_SEG
    mov es, ax
    mov si, fdtab
    mov cx, N_OFILES
.loop:
    mov ax, [es:si+FD_OWNER]
    cmp ax, [fd_pid]
    jne .next
    ; find a free slot for the copy
    push cx
    push si
    mov di, fdtab
    mov cx, N_OFILES
.find:
    cmp word [es:di+FD_OWNER], 0
    je .found
    add di, 16
    loop .find
    pop si
    pop cx
    jmp .next              ; table full: skip this fd
.found:
    ; copy 16 bytes si -> di
    mov cx, 8
.copy:
    mov ax, [es:si]
    mov [es:di], ax
    add si, 2
    add di, 2
    loop .copy
    mov ax, [fd_pid2]
    mov [es:di+FD_OWNER-16], ax
    pop si
    pop cx
.next:
    add si, 16
    loop .loop
    pop es
    pop di
    pop si
    pop dx
    pop cx
    pop bx
    pop ax
    ret

; fd_selftest: exercise the fd layer (M4e demo).
; pre-clean -> create -> write (multi-cluster) -> close -> open read ->
; verify -> lseek -> re-read -> dup/close/read -> delete. Clean volume.
fd_selftest:
    push ax
    push bx
    push cx
    push dx
    push si
    push di
    push bp
    mov bp, sp
    ; build a fake syscall frame: [bp-2]=ds=KERNEL_SEG ... (8 words below bp)
    mov ax, KERNEL_SEG
    push ax                 ; [bp-2] caller ds
    push ax                 ; [bp-4] es
    push ax                 ; [bp-6] di
    push ax                 ; [bp-8] si
    push ax                 ; [bp-10] dx
    push ax                 ; [bp-12] cx
    push ax                 ; [bp-14] bx
    push ax                 ; [bp-16] ax

    ; pre-clean NEW.DAT if a previous run left it behind
    mov si, name_newdat
    call fat_pack_name
    mov si, fat_name_buf
    call fat_find_entry
    jc .preclean_done
    mov [fd_ws_cl], ax
    mov ax, [fat_last_lba]
    mov [fd_ws_dirlba], ax
    mov ax, [fat_last_off]
    mov [fd_ws_diroff], ax
    mov ax, [fd_ws_dirlba]
    call fat_read_lba
    jc .preclean_done
    mov si, [fd_ws_diroff]
    mov byte [fat_sector_buf+si], 0xE5
    mov ax, [fd_ws_dirlba]
    call fat_write_lba
    jc .preclean_done
    mov ax, [fd_ws_cl]
    call fat_truncate
.preclean_done:

    ; header at row 9
    mov ax, 9
    mov [vga_row], ax
    mov word [vga_col], 0
    mov si, msg_fd_head
    call vga_puts

    ; fill fd_test_buf with a pattern
    mov di, fd_test_buf
    xor al, al
    mov cx, fd_test_len
.pat:
    mov [di], al
    inc di
    inc al
    loop .pat

    ; open("NEW.DAT", mode=4 create)
    mov si, name_newdat
    mov cx, 4
    mov bx, bp
    call fd_open
    jc .fail
    mov [fd_fd], ax
    cmp ax, 3
    jb .fail

    ; write(fd, hello_buf, len) -> 16
    mov ax, [fd_fd]
    mov cx, fd_hello_buf
    mov dx, fd_hello_len
    mov bx, bp
    call fd_write
    jc .fail
    cmp ax, fd_hello_len
    jne .fail

    ; write(fd, test_buf, 600) -> 600 (forces a 2nd cluster)
    mov ax, [fd_fd]
    mov cx, fd_test_buf
    mov dx, fd_test_len
    mov bx, bp
    call fd_write
    jc .fail
    cmp ax, fd_test_len
    jne .fail

    ; close(fd)
    mov ax, [fd_fd]
    mov bx, bp
    call fd_close
    jc .fail

    ; open("NEW.DAT", mode=0 read)
    mov si, name_newdat
    mov cx, 0
    mov bx, bp
    call fd_open
    jc .fail
    mov [fd_fd], ax

    ; read(fd, read_buf, 512) -> 512 ; then read(fd, read_buf+512, 512) -> 104
    mov ax, [fd_fd]
    mov cx, fd_read_buf
    mov dx, 512
    mov bx, bp
    call fd_read
    jc .fail
    cmp ax, 512
    jne .fail
    mov ax, [fd_fd]
    mov cx, fd_read_buf
    add cx, 512
    mov dx, 512
    mov bx, bp
    call fd_read
    jc .fail
    cmp ax, fd_total - 512
    jne .fail

    ; verify: read_buf[0..hello) == hello, read_buf[hello..) == pattern
    mov si, fd_hello_buf
    mov di, fd_read_buf
    mov cx, fd_hello_len
    call fd_cmp
    jc .fail
    mov si, fd_test_buf
    mov di, fd_read_buf
    add di, fd_hello_len
    mov cx, fd_test_len
    call fd_cmp
    jc .fail

    ; lseek(fd, 0) -> 0
    mov ax, [fd_fd]
    mov cx, 0
    mov bx, bp
    call fd_lseek
    jc .fail
    test ax, ax
    jnz .fail

    ; read(fd, read_buf, hello_len) -> hello again
    mov ax, [fd_fd]
    mov cx, fd_read_buf
    mov dx, fd_hello_len
    mov bx, bp
    call fd_read
    jc .fail
    cmp ax, fd_hello_len
    jne .fail
    mov si, fd_hello_buf
    mov di, fd_read_buf
    mov cx, fd_hello_len
    call fd_cmp
    jc .fail

    ; dup(fd) -> fd2 ; close(fd) ; read(fd2, 16) continues at pos 16
    mov ax, [fd_fd]
    mov bx, bp
    call fd_dup
    jc .fail
    mov [fd_fd2], ax
    mov ax, [fd_fd]
    mov bx, bp
    call fd_close
    jc .fail
    mov ax, [fd_fd2]
    mov cx, fd_read_buf
    mov dx, 16
    mov bx, bp
    call fd_read
    jc .fail
    cmp ax, 16
    jne .fail
    mov si, fd_test_buf
    mov di, fd_read_buf
    mov cx, 16
    call fd_cmp
    jc .fail
    mov ax, [fd_fd2]
    mov bx, bp
    call fd_close
    jc .fail

    ; delete NEW.DAT (volume left clean)
    mov si, name_newdat
    call fat_pack_name
    mov si, fat_name_buf
    call fat_find_entry
    jc .delete_done
    mov [fd_ws_cl], ax
    mov ax, [fat_last_lba]
    mov [fd_ws_dirlba], ax
    mov ax, [fat_last_off]
    mov [fd_ws_diroff], ax
    mov ax, [fd_ws_dirlba]
    call fat_read_lba
    jc .delete_done
    mov si, [fd_ws_diroff]
    mov byte [fat_sector_buf+si], 0xE5
    mov ax, [fd_ws_dirlba]
    call fat_write_lba
    jc .delete_done
    mov ax, [fd_ws_cl]
    call fat_truncate
.delete_done:

    mov ax, 10
    mov [vga_row], ax
    mov word [vga_col], 0
    mov si, msg_fd_ok
    call vga_puts
    jmp .done
.fail:
    mov ax, 10
    mov [vga_row], ax
    mov word [vga_col], 0
    mov si, msg_fd_fail
    call vga_puts
.done:
    add sp, 16
    pop bp
    pop di
    pop si
    pop dx
    pop cx
    pop bx
    pop ax
    ret

; fd_cmp: compare two kernel buffers (both KERNEL_SEG).
; in ds:si, es:di, cx bytes. out cf=0 equal.
fd_cmp:
    push ds
    push es
    push si
    push di
    push cx
    mov ax, KERNEL_SEG
    mov ds, ax
    mov es, ax
    repe cmpsb
    jne .diff
    pop cx
    pop di
    pop si
    pop es
    pop ds
    clc
    ret
.diff:
    pop cx
    pop di
    pop si
    pop es
    pop ds
    stc
    ret

; ---- fd data ----
fdtab       times N_OFILES*16 db 0   ; kernel-global open-file table (fd = 256+i)
fd_ent      times 16 db 0          ; scratch mirror of a table entry
fd_bp        dw 0
fd_num       dw 0
fd_mode_in   dw 0
fd_buf_off   dw 0
fd_caller_ds dw 0
fd_len       dw 0
fd_n         dw 0
fd_ret       dw 0
fd_off       dw 0
fd_dup_new   dw 0
fd_tmp       dw 0
fd_rem       dw 0
fd_sec_lba   dw 0
fd_path      times 16 db 0
fd_fd        dw 0
fd_fd2       dw 0
fd_ws_cl     dw 0
fd_ws_dirlba dw 0
fd_ws_diroff dw 0
fd_parent_cl dw 0
fd_pid       dw 0
fd_keep      dw 0            ; fd to keep open in fd_close_pid_keep
fd_pid2      dw 0

; ---- block-device fd state ----
dev_pos     times 32 dd 0     ; 32-bit stream position per device fd (0..31)
dev_pos_tmp times 4 db 0      ; 32-bit working position
dev_drive   db 0              ; resolved ATA device for the current op
dev_base    dw 0              ; partition base LBA[15:0]
dev_base_hi db 0              ; partition base LBA[23:16]
dev_num_buf times 3 db 0      ; fd 21 read: decimal string scratch

fd_hello_buf db 'Hello, mt8086!', 13, 10
fd_hello_len equ $ - fd_hello_buf
fd_test_buf  times 600 db 0
fd_test_len  equ 600
fd_read_buf  times 700 db 0
fd_total     equ fd_hello_len + fd_test_len

name_newdat  db 'NEW.DAT', 0
msg_fd_head  db 'FD: create/write/read/lseek/dup', 13, 10, 0
msg_fd_ok    db 'FD: selftest OK', 13, 10, 0
msg_fd_fail  db 'FD: selftest FAIL', 13, 10, 0