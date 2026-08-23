; ============================================================
; dir.asm - path resolution + chdir/mkdir/rename (M4f)
; ============================================================
; Provides:
;   fat_lookup_entry - find a packed name in root or a subdir
;   fat_resolve      - resolve a path string from a start dir
;   dir_chdir        - SYS_CHDIR: set the task's cwd (TCB_CWD)
;   dir_mkdir        - SYS_MKDIR: create a subdirectory
;   dir_rename       - SYS_RENAME: rename an entry in its dir
;   dir_delete_tree  - recursively delete a dir tree (selftest)
; All ATA/FAT access routes through the existing fat_* layer.
; The kernel keeps a per-task cwd in the task's TCB (TCB_CWD);
; the kernel's own cwd (selftests) is kern_cwd.
; ============================================================

; fat_lookup_entry: find a packed name in a directory.
; in: ax = dir cluster (0 = root), ds:si = 11-byte packed name
; out: cf=0, ax = first cluster, cx = size, [fat_last_lba/off],
;      [fat_lookup_attr] = attr byte. cf=1 not found.
fat_lookup_entry:
    mov [fat_dir_cl_cur], ax
    push bx
    push dx
    push si
    push di

    mov ax, [fat_dir_cl_cur]
    test ax, ax
    jnz .subdir
.root:
    mov ax, [fat_root_lba]
    mov [fat_scan_lba], ax
    mov ax, [fat_rootsecs]
    mov [fat_scan_rem], ax
    jmp .scan
.subdir:
    ; first data sector of this dir cluster
    mov ax, [fat_dir_cl_cur]
    dec ax
    dec ax
    mov cl, [fat_spc]
    xor ch, ch
    mul cx
    add ax, [fat_data_lba]
    mov [fat_scan_lba], ax
    mov cl, [fat_spc]
    xor ch, ch
    mov [fat_scan_rem], cx
.scan:
    mov ax, [fat_scan_lba]
    call fat_read_lba
    jc .fail
    mov di, 0
.entry:
    cmp di, 512
    jae .sector_done
    mov al, [fat_sector_buf+di]
    cmp al, 0x00
    je .fail                ; end of directory
    cmp al, 0xE5
    je .skip
    cmp byte [fat_sector_buf+di+11], 0x0F
    je .skip                ; LFN entry
    cmp byte [fat_sector_buf+di+11], 0x08
    je .skip                ; volume label
    ; compare 11 bytes
    push si
    push di
    mov cx, 11
.cmp:
    mov al, [fat_sector_buf+di]
    mov ah, [si]
    cmp al, ah
    jne .no_match
    inc di
    inc si
    loop .cmp
    pop di
    pop si
    mov al, [fat_sector_buf+di+11]
    mov [fat_lookup_attr], al
    mov ax, [fat_sector_buf+di+26]   ; first cluster
    mov cx, [fat_sector_buf+di+28]   ; size
    mov [fat_last_off], di
    push ax
    mov ax, [fat_scan_lba]
    mov [fat_last_lba], ax
    pop ax
    clc
    jmp .done
.no_match:
    pop di
    pop si
.skip:
    add di, 32
    jmp .entry
.sector_done:
    inc word [fat_scan_lba]
    dec word [fat_scan_rem]
    jnz .scan
    ; end of region: subdirs advance the chain, root fails
    mov ax, [fat_dir_cl_cur]
    test ax, ax
    jz .fail
    mov ax, [fat_dir_cl_cur]
    call fat_get_entry
    cmp ax, 0xFFFF
    je .fail
    mov [fat_dir_cl_cur], ax
    ; next cluster's first sector
    dec ax
    dec ax
    mov cl, [fat_spc]
    xor ch, ch
    mul cx
    add ax, [fat_data_lba]
    mov [fat_scan_lba], ax
    mov cl, [fat_spc]
    xor ch, ch
    mov [fat_scan_rem], cx
    jmp .scan
.fail:
    stc
.done:
    pop di
    pop si
    pop dx
    pop bx
    ret

; ---- dir data (part 1) ----
dir_path_buf   times 48 db 0
dir_comp_buf   times 13 db 0
fat_res_start  dw 0
fat_cur_entry_cl dw 0
fat_cur_entry_sz dw 0
fat_lookup_attr  db 0
; fat_resolve: resolve a path string from a start directory.
; in: ds:si = NUL-terminated path (caller DS), ax = start dir cluster
;     (0 = root; a leading '/' overrides to root)
; out: cf=0, ax = first cluster, cx = size, [fat_last_lba/off] of the
;      entry, [fat_lookup_attr] = attr ; cf=1 error
fat_resolve:
    push bx
    push cx
    push dx
    push si          ; caller si (path offset)
    push di
    mov dx, ax       ; save start dir cluster (register, caller-ds-safe)
    ; copy the path into kernel scratch (ds:si = caller path).
    ; NOTE: this MUST run before ds switches to KERNEL, and kernel-var
    ; writes must wait until AFTER the switch.
    mov ax, KERNEL_SEG
    mov es, ax
    mov di, dir_path_buf
    mov cx, 48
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
    mov ax, KERNEL_SEG
    mov ds, ax
    mov [fat_res_start], dx
    mov word [fat_cur_entry_cl], 0
    mov word [fat_cur_entry_sz], 0
    mov byte [dir_res_flag], 0
    ; start dir: leading '/' -> root
    cmp byte [dir_path_buf], '/'
    jne .use_start
    mov word [dir_cur], 0
    mov word [dir_scan], dir_path_buf
    jmp .comp_loop
.use_start:
    mov ax, [fat_res_start]
    mov [dir_cur], ax
    mov word [dir_scan], dir_path_buf

.comp_loop:
    mov si, [dir_scan]
.skip_slash:
    cmp byte [si], '/'
    jne .have
    inc si
    mov [dir_scan], si
    jmp .skip_slash
.have:
    cmp byte [si], 0
    je .done_all
    ; copy one component into dir_comp_buf
    mov di, dir_comp_buf
    mov cx, 12
.comp_cp:
    mov al, [si]
    cmp al, '/'
    je .comp_end
    test al, al
    jz .comp_end
    mov [di], al
    inc si
    inc di
    loop .comp_cp
.comp_end:
    mov byte [di], 0
    mov [dir_scan], si
    mov [dir_delim], si
    ; "." -> skip ; ".." -> parent
    cmp byte [dir_comp_buf], '.'
    jne .real_comp
    cmp byte [dir_comp_buf+1], '.'
    jne .next_comp              ; "." -> next component
    ; ".." -> parent
    mov ax, [dir_cur]
    test ax, ax
    jz .parent_root
    ; parent = entry 1 ("..") of this dir's first cluster
    mov ax, [dir_cur]
    dec ax
    dec ax
    mov cl, [fat_spc]
    xor ch, ch
    mul cx
    add ax, [fat_data_lba]
    call fat_read_lba
    jc .fail
    mov ax, [fat_sector_buf+58]  ; entry 1 offset 32, first_cl +26
    jmp .parent_done
.parent_root:
    xor ax, ax
.parent_done:
    mov [dir_cur], ax
    mov [fat_cur_entry_cl], ax
    mov word [fat_cur_entry_sz], 0
    mov byte [fat_lookup_attr], 0x10
    mov byte [dir_res_flag], 1
    jmp .next_comp
.real_comp:
    mov si, dir_comp_buf
    call fat_pack_name
    mov ax, [dir_cur]
    mov si, fat_name_buf
    call fat_lookup_entry
    jc .fail
    mov [fat_cur_entry_cl], ax
    mov [fat_cur_entry_sz], cx
    mov byte [dir_res_flag], 1
    mov si, [dir_delim]
    cmp byte [si], '/'
    jne .last_comp
    ; more path: the entry must be a directory, descend
    test byte [fat_lookup_attr], 0x10
    jz .fail
    mov ax, [fat_cur_entry_cl]
    mov [dir_cur], ax
.next_comp:
    jmp .comp_loop
.last_comp:
    mov ax, [fat_cur_entry_cl]
    mov cx, [fat_cur_entry_sz]
    clc
    jmp .done
.done_all:
    ; no more components: return the last resolved entry
    cmp byte [dir_res_flag], 0
    jne .ok
    cmp word [dir_cur], 0
    jne .fail
    mov byte [fat_lookup_attr], 0x10   ; resolving to root is a directory
.ok:
    mov ax, [fat_cur_entry_cl]
    mov cx, [fat_cur_entry_sz]
    clc
    jmp .done
.fail:
    stc
.done:
    pop di
    pop si
    pop dx
    pop cx
    pop bx
    ret

; ---- dir data (part 2) ----
dir_scan       dw 0
dir_delim      dw 0
dir_cur        dw 0
dir_res_flag   db 0
; dir_cwd_get: out ax = current task's cwd (0 = root); kernel uses kern_cwd
dir_cwd_get:
    cmp word [cur_task], 0xFFFF
    je .kern
    push bx
    mov bx, [cur_task]
    call tcb_ptr
    mov ax, [es:TCB_CWD]
    pop bx
    ret
.kern:
    mov ax, [kern_cwd]
    ret

; dir_cwd_set: in ax = new cwd (0 = root)
dir_cwd_set:
    cmp word [cur_task], 0xFFFF
    je .kern
    push bx
    mov bx, [cur_task]
    call tcb_ptr
    mov [es:TCB_CWD], ax
    pop bx
    ret
.kern:
    mov [kern_cwd], ax
    ret

; dir_chdir: SYS_CHDIR. in: si = path offset (caller DS), bx = bp.
; out: ax = 0 (cf=0), or 0xFFFF+CF.
dir_chdir:
    mov [dir_bp], bx
    mov [dir_path_off], si
    call dir_cwd_get
    mov [dir_cwd], ax
    ; resolve the path (fat_resolve reads ds:si = caller path).
    ; NOTE: read dir_cwd + dir_path_off BEFORE switching ds to the caller!
    mov ax, [dir_cwd]
    mov si, [dir_path_off]
    mov dx, [ss:bx-2]
    mov ds, dx
    call fat_resolve
    ; fat_resolve leaves ds = KERNEL_SEG
    jc .err
    test byte [fat_lookup_attr], 0x10
    jz .err
    mov ax, [fat_cur_entry_cl]
    call dir_cwd_set
    xor ax, ax
    clc
    ret
.err:
    mov ax, 0xFFFF
    stc
    ret

; dir_unlink: SYS_UNLINK. in: si = path offset (caller DS), bx = bp.
; Removes a file or (recursively) a directory. out: ax = 0 (cf=0),
; or 0xFFFF+CF.
dir_unlink:
    mov [dir_bp], bx
    mov [dir_path_off], si
    call dir_cwd_get
    mov [dir_cwd], ax
    ; resolve the path (fat_resolve reads ds:si = caller path)
    mov ax, [dir_cwd]
    mov si, [dir_path_off]
    mov dx, [ss:bx-2]
    mov ds, dx
    call fat_resolve
    jc .err
    ; save the entry location (dir_delete_tree clobbers its own scratch)
    mov ax, [fat_last_lba]
    mov [dir_old_lba], ax
    mov ax, [fat_last_off]
    mov [dir_old_off], ax
    ; free the cluster chain: dir -> recursive tree, file -> truncate
    test byte [fat_lookup_attr], 0x10
    jz .file
    mov ax, [fat_cur_entry_cl]
    call dir_delete_tree
    jmp .mark
.file:
    mov ax, [fat_cur_entry_cl]
    call fat_truncate
.mark:
    ; mark the directory entry deleted
    mov ax, [dir_old_lba]
    call fat_read_lba
    jc .err
    mov si, [dir_old_off]
    mov byte [fat_sector_buf+si], 0xE5
    mov ax, [dir_old_lba]
    call fat_write_lba
    jc .err
    xor ax, ax
    clc
    ret
.err:
    mov ax, 0xFFFF
    stc
    ret

; dir_mkdir: SYS_MKDIR. in: si = path offset (caller DS), bx = bp.
; out: ax = 0 (cf=0), or 0xFFFF+CF.
dir_mkdir:
    mov [dir_bp], bx
    mov [dir_path_off], si
    call dir_cwd_get
    mov [dir_cwd], ax
    ; copy the caller path into kernel scratch
    mov si, [dir_path_off]   ; read BEFORE switching ds (kernel var)
    mov ax, [ss:bx-2]
    mov ds, ax
    mov ax, KERNEL_SEG
    mov es, ax
    mov di, dir_path_buf
    mov cx, 48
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
    mov ax, KERNEL_SEG
    mov ds, ax
    ; find the last '/' -> split parent path / new name
    xor bx, bx
    mov si, dir_path_buf
    mov cx, 48
.sc:
    mov al, [si]
    test al, al
    jz .scd
    cmp al, '/'
    jne .scn
    mov bx, si
.scn:
    inc si
    loop .sc
.scd:
    test bx, bx
    jz .parent_cwd
    ; terminate the parent path and resolve it
    mov byte [bx], 0
    mov si, dir_path_buf
    mov ax, [dir_cwd]
    call fat_resolve
    jc .err
    test byte [fat_lookup_attr], 0x10
    jz .err
    mov [dir_parent], ax
    mov si, bx
    inc si
    jmp .have_name
.parent_cwd:
    ; no slash: parent = cwd (or root for a leading '/')
    cmp byte [dir_path_buf], '/'
    jne .use_cwd
    mov word [dir_parent], 0
    jmp .skip_sl
.use_cwd:
    mov ax, [dir_cwd]
    mov [dir_parent], ax
.skip_sl:
    mov si, dir_path_buf
.sl:
    cmp byte [si], '/'
    jne .have_name
    inc si
    jmp .sl
.have_name:
    ; pack the new name
    call fat_pack_name
    ; must not already exist in the parent
    mov ax, [dir_parent]
    mov si, fat_name_buf
    call fat_lookup_entry
    jnc .err
    ; allocate a cluster for the new directory
    call fat_alloc_cluster
    jc .err
    mov [dir_new_cl], ax
    ; first data sector of the new dir cluster
    mov ax, [dir_new_cl]
    dec ax
    dec ax
    mov cl, [fat_spc]
    xor ch, ch
    mul cx
    add ax, [fat_data_lba]
    mov [dir_new_lba], ax
    ; zero the sector, then write "." and ".."
    mov di, fat_sector_buf
    xor ax, ax
    mov cx, 256
.clr:
    mov [di], ax
    inc di
    inc di
    loop .clr
    ; entry 0 = "." (self)
    mov byte [fat_sector_buf+0], '.'
    mov bx, 1
    mov cx, 10
.sp1:
    mov byte [fat_sector_buf+bx], ' '
    inc bx
    loop .sp1
    mov byte [fat_sector_buf+11], 0x10
    mov ax, [dir_new_cl]
    mov [fat_sector_buf+26], ax
    ; entry 1 = ".." (parent)
    mov byte [fat_sector_buf+32], '.'
    mov byte [fat_sector_buf+33], '.'
    mov bx, 34
    mov cx, 9
.sp2:
    mov byte [fat_sector_buf+bx], ' '
    inc bx
    loop .sp2
    mov byte [fat_sector_buf+43], 0x10
    mov ax, [dir_parent]
    mov [fat_sector_buf+58], ax
    ; write the new dir's first sector
    mov ax, [dir_new_lba]
    call fat_write_lba
    jc .err
    ; commit the entry in the parent dir
    mov si, fat_name_buf
    mov ax, [dir_parent]
    mov bx, [dir_new_cl]
    xor dx, dx
    mov cl, 0x10
    call fat_dir_commit
    jc .err
    xor ax, ax
    clc
    ret
.err:
    mov ax, 0xFFFF
    stc
    ret

; dir_rename: SYS_RENAME. in: si = old path offset, cx = new name offset
; (both caller DS), bx = bp. out: ax = 0 (cf=0), or 0xFFFF+CF.
; Documented simplification: the new name is applied to the entry in
; the OLD entry's directory (no cross-directory rename).
dir_rename:
    mov [dir_bp], bx
    mov [dir_path_off], si
    mov [dir_new_off], cx
    call dir_cwd_get
    mov [dir_cwd], ax
    ; resolve the old path (read dir_cwd BEFORE switching ds)
    mov ax, [dir_cwd]
    mov si, [dir_path_off]
    mov dx, [ss:bx-2]
    mov ds, dx
    call fat_resolve
    jc .err
    mov ax, [fat_last_lba]
    mov [dir_old_lba], ax
    mov ax, [fat_last_off]
    mov [dir_old_off], ax
    ; pack the new name: copy it from the caller into kernel scratch
    ; first (fat_pack_name writes fat_name_buf via DS, so DS must be KERNEL)
    mov si, [dir_new_off]    ; read BEFORE switching ds (kernel var)
    mov ax, [ss:bx-2]
    mov ds, ax
    mov ax, KERNEL_SEG
    mov es, ax
    mov di, dir_path_buf
    mov cx, 12
.ncp:
    mov al, [si]
    mov [es:di], al
    inc si
    inc di
    test al, al
    jz .ncpd
    loop .ncp
    mov byte [es:di-1], 0
.ncpd:
    mov ax, KERNEL_SEG
    mov ds, ax
    mov si, dir_path_buf
    call fat_pack_name
    ; read the old entry's dir sector and overwrite the name
    mov ax, [dir_old_lba]
    call fat_read_lba
    jc .err
    mov si, fat_name_buf
    mov di, [dir_old_off]
    mov cx, 11
.ncp11:
    mov al, [si]
    mov [fat_sector_buf+di], al
    inc si
    inc di
    loop .ncp11
    mov ax, [dir_old_lba]
    call fat_write_lba
    jc .err
    xor ax, ax
    clc
    ret
.err:
    mov ax, 0xFFFF
    stc
    ret

; dir_readdir: SYS_READDIR. in ax = entry index, cx = buffer offset
; (caller DS), bx = bp. out ax = 0 ok / 1 end / 0xFFFF err.
; Lists the CURRENT task's cwd (or kernel cwd). Returns the 8.3
; name packed to "NAME.EXT" (no LFN). Kernel owns the scan state.
dir_readdir:
    mov [dir_bp], bx
    mov [dir_idx], ax
    mov [dir_buf_off], cx
    call dir_cwd_get
    mov [dir_cwd], ax
    mov ax, [dir_cwd]
    test ax, ax
    jnz .subdir
.root:
    mov ax, [fat_root_lba]
    mov [dir_scan_lba], ax
    mov ax, [fat_rootsecs]
    mov [dir_scan_rem], ax
    jmp .scan
.subdir:
    ; first data sector of this dir cluster
    mov ax, [dir_cwd]
    dec ax
    dec ax
    mov cl, [fat_spc]
    xor ch, ch
    mul cx
    add ax, [fat_data_lba]
    mov [dir_scan_lba], ax
    mov cl, [fat_spc]
    xor ch, ch
    mov [dir_scan_rem], cx
.scan:
    mov ax, [dir_scan_lba]
    call fat_read_lba
    jc .err
    mov di, 0
.entry:
    cmp di, 512
    jae .sector_done
    mov al, [fat_sector_buf+di]
    cmp al, 0x00
    je .end
    cmp al, 0xE5
    je .skip
    cmp al, '.'                  ; "." / ".." entries are metadata
    je .skip
    cmp byte [fat_sector_buf+di+11], 0x0F
    je .skip
    cmp byte [fat_sector_buf+di+11], 0x08   ; volume label
    je .skip
    ; found a live entry: count down
    mov ax, [dir_idx]
    test ax, ax
    jz .found
    dec word [dir_idx]
.skip:
    add di, 32
    jmp .entry
.found:
    ; copy the 8.3 name to the caller buffer (ds = caller from frame).
    ; bx holds the syscall frame base (handler's bp) -> [ss:bx-2] is the
    ; caller's DS. (using the dir_bp variable here would read SS with a
    ; kernel-data offset - a bug.)
    mov [dir_idx_save], di   ; entry offset
    push di
    push si
    mov ax, [ss:bx-2]        ; caller ds
    mov es, ax
    mov ax, KERNEL_SEG
    mov ds, ax
    mov si, fat_sector_buf
    add si, [dir_idx_save]
    mov di, [dir_buf_off]
    ; 8.3 -> "NAME.EXT": copy the 8, then '.' + 3 (trim trailing spaces)
    mov cx, 8
    call dir_copy_name_field
    mov al, '.'
    mov [es:di], al
    inc di
    mov si, fat_sector_buf
    add si, [dir_idx_save]   ; entry offset
    add si, 8                ; extension field
    mov cx, 3
    call dir_copy_name_field
    mov byte [es:di], 0
    mov ax, KERNEL_SEG
    mov ds, ax
    pop si
    pop di
    xor ax, ax
    clc
    ret
.sector_done:
    ; next sector (root) or next cluster (subdir)
    mov ax, [dir_scan_lba]
    inc ax
    mov [dir_scan_lba], ax
    dec word [dir_scan_rem]
    jnz .scan
    mov ax, [dir_cwd]
    test ax, ax
    jz .end
    ; next cluster
    mov ax, [dir_cwd]
    call fat_get_entry
    cmp ax, 0xFFFF
    je .end
    mov [dir_cwd], ax
    dec ax
    dec ax
    mov cl, [fat_spc]
    xor ch, ch
    mul cx
    add ax, [fat_data_lba]
    mov [dir_scan_lba], ax
    mov cl, [fat_spc]
    xor ch, ch
    mov [dir_scan_rem], cx
    jmp .scan
.end:
    mov ax, 1
    clc
    ret
.err:
    mov ax, 0xFFFF
    stc
    ret

; dir_copy_name_field: copy a fixed-length name field, trimming trailing
; spaces. in ds:si = source (kernel), es:di = dest (caller), cx = max len.
; out di advanced. Preserves si (caller re-reads the field offset).
dir_copy_name_field:
    push ax
    push cx
    push si
.loop:
    test cx, cx
    jz .done
    mov al, [si]
    cmp al, ' '
    je .trim_done
    mov [es:di], al
    inc si
    inc di
    loop .loop
    jmp .done
.trim_done:
    ; skip the rest of the field (don't copy spaces)
    add si, cx
.done:
    pop si
    pop cx
    pop ax
    ret

; ---- dir data (part 3) ----
dir_bp        dw 0
dir_path_off  dw 0
dir_new_off   dw 0
dir_cwd       dw 0
dir_parent    dw 0
dir_new_cl    dw 0
dir_new_lba   dw 0
dir_old_lba   dw 0
dir_old_off   dw 0
kern_cwd      dw 0

; ---- dir data (part 5) ----
dir_idx      dw 0
dir_buf_off  dw 0
dir_idx_save dw 0
dir_scan_lba dw 0
dir_scan_rem dw 0

; dir_delete_tree: recursively delete a directory's contents + its own
; cluster chain. in: ax = dir cluster (0 = no-op). out: cf=0 always.
dir_delete_tree:
    test ax, ax
    jz .done_no
    push ax
    mov [dir_del_cl], ax
    mov [dir_del_cl_orig], ax
.chain:
    ; first data sector of the current cluster
    mov ax, [dir_del_cl]
    dec ax
    dec ax
    mov cl, [fat_spc]
    xor ch, ch
    mul cx
    add ax, [fat_data_lba]
    mov [dir_del_lba], ax
    mov cl, [fat_spc]
    xor ch, ch
    mov [dir_del_rem], cx
.sec:
    mov ax, [dir_del_lba]
    call fat_read_lba
    jc .nextcl
    mov di, 0
.ent:
    cmp di, 512
    jae .sec_next
    mov al, [fat_sector_buf+di]
    cmp al, 0x00
    je .sec_next
    cmp al, 0xE5
    je .ent_next
    ; subdir entry? (attr & 0x10, name not "." or "..")
    mov al, [fat_sector_buf+di+11]
    test al, 0x10
    jz .ent_next
    cmp byte [fat_sector_buf+di], '.'
    je .ent_next
    ; recurse into the subdir, preserving our scan state
    push di
    push word [dir_del_cl]
    push word [dir_del_lba]
    push word [dir_del_rem]
    mov ax, [fat_sector_buf+di+26]
    call dir_delete_tree
    pop word [dir_del_rem]
    pop word [dir_del_lba]
    pop word [dir_del_cl]
    pop di
    ; re-read the current sector (recursion clobbered the buffer)
    mov ax, [dir_del_lba]
    call fat_read_lba
    jc .nextcl
    ; mark this entry deleted
    mov byte [fat_sector_buf+di], 0xE5
    mov ax, [dir_del_lba]
    call fat_write_lba
    jc .nextcl
.ent_next:
    add di, 32
    jmp .ent
.sec_next:
    inc word [dir_del_lba]
    dec word [dir_del_rem]
    jnz .sec
.nextcl:
    ; next cluster in the dir's chain
    mov ax, [dir_del_cl]
    call fat_get_entry
    cmp ax, 0xFFFF
    je .trunc
    mov [dir_del_cl], ax
    jmp .chain
.trunc:
    ; free the dir's own chain
    mov ax, [dir_del_cl_orig]
    call fat_truncate
    pop ax
    clc
    ret
.done_no:
    clc
    ret

; dir_selftest: exercise chdir/mkdir/rename/.. (M4f demo).
; Runs in kernel context via a fake syscall frame (like fd_selftest).
dir_selftest:
    push ax
    push bx
    push cx
    push dx
    push si
    push di
    push bp
    mov bp, sp
    mov ax, KERNEL_SEG
    push ax                 ; [bp-2] caller ds
    push ax                 ; [bp-4] es
    push ax                 ; [bp-6] di
    push ax                 ; [bp-8] si
    push ax                 ; [bp-10] dx
    push ax                 ; [bp-12] cx
    push ax                 ; [bp-14] bx
    push ax                 ; [bp-16] ax

    ; pre-clean: delete DIRX if a previous run left it behind
    mov word [kern_cwd], 0
    mov si, name_dirx
    call fat_pack_name
    mov si, fat_name_buf
    xor ax, ax
    call fat_lookup_entry
    jc .pre_dir1
    mov [dir_ws_cl], ax
    mov ax, [fat_last_lba]
    mov [dir_ws_dirlba], ax
    mov ax, [fat_last_off]
    mov [dir_ws_diroff], ax
    mov ax, [dir_ws_cl]
    call dir_delete_tree
    mov ax, [dir_ws_dirlba]
    call fat_read_lba
    jc .pre_dir1
    mov si, [dir_ws_diroff]
    mov byte [fat_sector_buf+si], 0xE5
    mov ax, [dir_ws_dirlba]
    call fat_write_lba
.pre_dir1:
    ; pre-clean: delete DIR1 too (leftover from an interrupted run)
    mov si, name_dir1
    call fat_pack_name
    mov si, fat_name_buf
    xor ax, ax
    call fat_lookup_entry
    jc .pre_done
    mov [dir_ws_cl], ax
    mov ax, [fat_last_lba]
    mov [dir_ws_dirlba], ax
    mov ax, [fat_last_off]
    mov [dir_ws_diroff], ax
    mov ax, [dir_ws_cl]
    call dir_delete_tree
    mov ax, [dir_ws_dirlba]
    call fat_read_lba
    jc .pre_done
    mov si, [dir_ws_diroff]
    mov byte [fat_sector_buf+si], 0xE5
    mov ax, [dir_ws_dirlba]
    call fat_write_lba
.pre_done:

    ; header at row 9 (overwrites the FD header once FD is done)
    mov ax, 9
    mov [vga_row], ax
    mov word [vga_col], 0
    mov si, msg_dir_head
    call vga_puts

    ; 1. mkdir DIR1 in root
    mov byte [dir_step], 1
    mov si, name_dir1
    mov bx, bp
    call dir_mkdir
    jc .fail
    ; verify: DIR1 exists as a dir in root
    mov byte [dir_step], 2
    mov si, name_dir1
    call fat_pack_name
    mov si, fat_name_buf
    xor ax, ax
    call fat_lookup_entry
    jc .fail
    test byte [fat_lookup_attr], 0x10
    jz .fail
    mov [dir_save_cl], ax

    ; 2. chdir DIR1
    mov byte [dir_step], 3
    mov si, name_dir1
    mov bx, bp
    call dir_chdir
    jc .fail
    mov ax, [kern_cwd]
    cmp ax, [dir_save_cl]
    jne .fail

    ; 3. mkdir SUB inside DIR1
    mov byte [dir_step], 4
    mov si, name_sub
    mov bx, bp
    call dir_mkdir
    jc .fail

    ; 4. chdir SUB, then .. back to DIR1, then .. back to root
    mov byte [dir_step], 5
    mov si, name_sub
    mov bx, bp
    call dir_chdir
    jc .fail
    mov si, name_dotdot
    mov bx, bp
    call dir_chdir
    jc .fail
    mov ax, [kern_cwd]
    cmp ax, [dir_save_cl]
    jne .fail
    mov si, name_dotdot
    mov bx, bp
    call dir_chdir
    jc .fail
    cmp word [kern_cwd], 0
    jne .fail

    ; 5. rename DIR1 -> DIRX
    mov byte [dir_step], 6
    mov si, name_dir1
    mov cx, name_dirx
    mov bx, bp
    call dir_rename
    jc .fail
    ; DIR1 must no longer exist, DIRX must
    mov byte [dir_step], 7
    mov si, name_dir1
    call fat_pack_name
    mov si, fat_name_buf
    xor ax, ax
    call fat_lookup_entry
    jnc .fail
    mov si, name_dirx
    call fat_pack_name
    mov si, fat_name_buf
    xor ax, ax
    call fat_lookup_entry
    jc .fail
    test byte [fat_lookup_attr], 0x10
    jz .fail

    ; 6. chdir DIRX, then SUB (still inside the renamed tree)
    mov byte [dir_step], 8
    mov si, name_dirx
    mov bx, bp
    call dir_chdir
    jc .fail
    mov si, name_sub
    mov bx, bp
    call dir_chdir
    jc .fail

    ; 7. create + read a file inside the subdir (fd layer integration)
    mov byte [dir_step], 9
    mov si, name_fdat
    mov cx, 4
    mov bx, bp
    call fd_open
    jc .fail
    mov [dir_fd], ax
    mov ax, [dir_fd]
    mov cx, fd_hello_buf
    mov dx, 16
    mov bx, bp
    call fd_write
    jc .fail
    cmp ax, 16
    jne .fail
    mov ax, [dir_fd]
    mov bx, bp
    call fd_close
    jc .fail
    ; reopen read + verify
    mov si, name_fdat
    mov cx, 0
    mov bx, bp
    call fd_open
    jc .fail
    mov [dir_fd], ax
    mov ax, [dir_fd]
    mov cx, dir_read_buf
    mov dx, 16
    mov bx, bp
    call fd_read
    jc .fail
    cmp ax, 16
    jne .fail
    mov si, fd_hello_buf
    mov di, dir_read_buf
    mov cx, 16
    call fd_cmp
    jc .fail
    mov ax, [dir_fd]
    mov bx, bp
    call fd_close
    jc .fail
    ; delete F.DAT (leave the volume clean)
    mov si, name_fdat
    call fat_pack_name
    mov ax, [kern_cwd]
    mov si, fat_name_buf
    call fat_lookup_entry
    jc .delete_done
    mov [dir_ws_cl], ax
    mov ax, [fat_last_lba]
    mov [dir_ws_dirlba], ax
    mov ax, [fat_last_off]
    mov [dir_ws_diroff], ax
    mov ax, [dir_ws_dirlba]
    call fat_read_lba
    jc .delete_done
    mov si, [dir_ws_diroff]
    mov byte [fat_sector_buf+si], 0xE5
    mov ax, [dir_ws_dirlba]
    call fat_write_lba
    jc .delete_done
    mov ax, [dir_ws_cl]
    call fat_truncate
.delete_done:

    ; result
    mov ax, 10
    mov [vga_row], ax
    mov word [vga_col], 0
    mov si, msg_dir_ok
    call vga_puts
    jmp .done
.fail:
    mov ax, 10
    mov [vga_row], ax
    mov word [vga_col], 0
    mov si, msg_dir_fail
    call vga_puts
    mov al, ' '
    call vga_putc
    mov al, [dir_step]       ; 8086-safe: byte load, zero-extend
    xor ah, ah
    add al, '0'
    call vga_putc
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

; ---- dir data (part 4) ----
dir_del_cl      dw 0
dir_del_cl_orig dw 0
dir_del_lba     dw 0
dir_del_rem     dw 0
dir_ws_cl       dw 0
dir_ws_dirlba   dw 0
dir_ws_diroff   dw 0
dir_save_cl     dw 0
dir_step        db 0
dir_fd          dw 0
dir_read_buf    times 16 db 0

name_dir1    db 'DIR1', 0
name_dirx    db 'DIRX', 0
name_sub     db 'SUB', 0
name_fdat    db 'F.DAT', 0
name_dotdot  db '..', 0
msg_dir_head db 'DIR: mkdir/chdir/rename/..', 13, 10, 0
msg_dir_ok   db 'DIR: selftest OK', 13, 10, 0
msg_dir_fail db 'DIR: selftest FAIL', 13, 10, 0

