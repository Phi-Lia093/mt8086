; ============================================================
; FAT12/FAT16 filesystem driver (read-only).
; Mounted volume info in fat_* vars; one 512B scratch buffer.
; Reads route through the ATA driver (dev 0-3) or FDC (dev 4).
; ============================================================

; fat_read_lba: read one sector of mounted device into fat_sector_buf
; in: ax = LBA ; out: cf=0 ok
fat_read_lba:
    push ax
    push bx
    push cx
    push dx
    push es
    push di

    cmp byte [fat_device], FAT_DEV_FDD
    jae .floppy

    ; ATA path: port from device&2, drive from device&1
    mov bx, ATA_PRI
    test byte [fat_device], 2
    jz .port_ok
    mov bx, ATA_SEC
.port_ok:
    mov dh, [fat_device]
    and dh, 1
    shl dh, 1
    shl dh, 1
    shl dh, 1
    shl dh, 1
    or dh, 0xE0             ; drive/head byte, LBA[27:24]=0
    mov cx, ax              ; LBA low word
    xor dl, dl              ; LBA[23:16] = 0
    mov di, fat_sector_buf
    mov ax, KERNEL_SEG
    mov es, ax
    mov al, 1               ; one sector (AFTER es setup - don't clobber!)
    call ata_read_lba28
    jmp .done

.floppy:
    mov cx, ax              ; save LBA
    mov di, fat_sector_buf
    mov ax, KERNEL_SEG
    mov es, ax
    mov ax, cx              ; restore LBA
    call fdc_read_lba
.done:
    pop di
    pop es
    pop dx
    pop cx
    pop bx
    pop ax
    ret

; fat_mount: try to mount a FAT volume
; in: al = device (0-3 ATA, 4 floppy) ; out: cf=0 mounted
fat_mount:
    push ax
    push bx
    push cx
    push dx
    push si
    push di

    mov [fat_device], al

    xor ax, ax              ; read BPB at LBA 0
    call fat_read_lba
    jc .fail

    cmp word [fat_sector_buf+510], 0xAA55
    jne .fail
    cmp word [fat_sector_buf+11], 512
    jne .fail

    mov al, [fat_sector_buf+13]
    test al, al
    jz .fail
    cmp al, 128
    ja .fail
    mov [fat_spc], al

    mov ax, [fat_sector_buf+14]
    mov [fat_resvd], ax
    mov al, [fat_sector_buf+16]
    test al, al
    jz .fail
    mov [fat_nfats], al
    mov ax, [fat_sector_buf+17]
    test ax, ax
    jz .fail
    mov [fat_rootent], ax

    mov ax, [fat_sector_buf+19]
    test ax, ax
    jnz .t16
    mov ax, [fat_sector_buf+32]
.t16:
    mov [fat_totalsec], ax

    mov ax, [fat_sector_buf+22]
    test ax, ax
    jnz .f16
    mov ax, [fat_sector_buf+36]
.f16:
    mov [fat_fatsize], ax

    ; root dir sectors = rootent*32/512 (rounded up)
    mov ax, [fat_rootent]
    mov cx, 32
    mul cx
    add ax, 511
    adc dx, 0
    ; dx:ax >> 9 = (dx<<7) | (ax>>9)
    mov bx, ax
    mov ax, dx
    mov cl, 7
    shl ax, cl
    mov cx, 9
    shr bx, cl
    add ax, bx
    mov [fat_rootsecs], ax

    ; fat_start = reserved
    mov ax, [fat_resvd]
    mov [fat_fat_lba], ax
    ; root_start = reserved + nfats*fatsize
    mov ax, [fat_fatsize]
    xor bx, bx
    mov bl, [fat_nfats]
    mul bx
    add ax, [fat_resvd]
    mov [fat_root_lba], ax
    ; data_start = root_start + rootsecs
    add ax, [fat_rootsecs]
    mov [fat_data_lba], ax

    ; total clusters = (totalsec - data_start) / spc
    mov ax, [fat_totalsec]
    sub ax, [fat_data_lba]
    mov cl, [fat_spc]
    xor ch, ch
    xor dx, dx
    div cx
    mov [fat_clusters], ax
    test ax, ax
    jz .fail

    mov byte [fat_is12], 0
    cmp ax, 4085
    jae .mounted
    mov byte [fat_is12], 1
.mounted:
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
    pop ax
    ret

; fat_get_entry: next cluster in chain
; in: ax = cluster ; out: ax = next (0xFFFF = EOF)
fat_get_entry:
    push bx
    push cx
    push dx
    push si
    push di

    cmp byte [fat_is12], 0
    je .fat16

.fat12:
    mov bx, ax              ; cluster
    mov cx, 2
    xor dx, dx
    div cx                  ; ax=cluster/2, dx=parity
    add ax, bx              ; byte offset = cluster*1.5
    push dx                 ; parity
    mov cx, ax
    push cx                 ; byte offset
    mov cl, 9
    shr ax, cl              ; sector within FAT
    add ax, [fat_fat_lba]
    mov bx, ax              ; bx = FAT sector LBA
    call fat_read_lba
    pop cx
    pop dx
    jc .err
    mov ax, cx
    and ax, 511
    mov si, ax
    test dl, dl
    jnz .odd
    ; even cluster: value = low 12 bits of the word at si
    cmp si, 511
    je .even_straddle
    mov ax, [fat_sector_buf+si]
    and ax, 0x0FFF
    jmp .check12
.odd:
    ; odd cluster: entry = high 12 bits of the word at si, i.e. >>4
    mov ax, [fat_sector_buf+si]
    mov cl, 4
    shr ax, cl
    and ax, 0x0FFF
    jmp .check12
.even_straddle:
    ; si == 511: the 12-bit value's low byte is the last byte of this
    ; sector; its high nibble is the low nibble of the next sector's
    ; first byte. Fetch that byte separately.
    mov al, [fat_sector_buf+511]
    xor ah, ah
    mov si, ax              ; low byte saved in si
    inc bx
    mov ax, bx
    call fat_read_lba
    jc .err
    mov al, [fat_sector_buf]
    and al, 0x0F            ; high nibble of the entry
    xor ah, ah
    mov cl, 8
    shl ax, cl              ; -> bits 11..8
    add ax, si
    jmp .check12

.check12:
    cmp ax, 0x0FF7
    jae .eof
    jmp .done

.fat16:
    mov bx, ax
    mov cx, 256
    xor dx, dx
    div cx                  ; ax=cluster/256, dx=cluster%256
    add ax, [fat_fat_lba]
    push dx
    call fat_read_lba
    pop dx
    jc .err
    shl dx, 1
    mov si, dx
    mov ax, [fat_sector_buf+si]
    cmp ax, 0xFFF8
    jae .eof
    jmp .done
.err:
    xor ax, ax
    jmp .done
.eof:
    mov ax, 0xFFFF
.done:
    pop di
    pop si
    pop dx
    pop cx
    pop bx
    ret



; fat_find_entry: locate a file in the root directory
; in: ds:si = 11-byte packed name ; out: cf=0, ax=first cluster, cx=size
fat_find_entry:
    push bx
    push dx
    push si
    push di

    mov ax, [fat_root_lba]
    mov [fat_scan_lba], ax
    mov ax, [fat_rootsecs]
    mov [fat_scan_rem], ax
.scan_sector:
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
    mov ax, [fat_sector_buf+di+26]   ; first cluster
    mov cx, [fat_sector_buf+di+28]   ; file size (low)
    mov [fat_last_off], di           ; dir entry offset (for write/delete)
    push ax
    mov ax, [fat_scan_lba]           ; dir sector LBA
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
    jnz .scan_sector
.fail:
    stc
.done:
    pop di
    pop si
    pop dx
    pop bx
    ret

; fat_read_file: load a file into memory
; in: ds:si = packed name, es:di = dest
; out: cf=0 ok, cx = bytes read
fat_read_file:
    push ax
    push bx
    push dx
    push si
    push di

    call fat_find_entry
    jc .fail
    mov bx, ax              ; current cluster
    mov [fat_rem], cx
    mov [fat_size], cx
.read_loop:
    ; lba = data_lba + (cluster-2)*spc
    mov ax, bx
    dec ax
    dec ax
    mov cl, [fat_spc]
    xor ch, ch
    mul cx
    add ax, [fat_data_lba]
    mov [fat_cl_lba], ax
    mov cl, [fat_spc]
    xor ch, ch
    mov [fat_cl_rem], cx
.cl_sector:
    mov ax, [fat_cl_lba]
    call fat_read_lba
    jc .fail
    mov cx, [fat_rem]
    cmp cx, 512
    jb .partial
    push si
    mov si, fat_sector_buf
    mov cx, 512
    rep movsb
    pop si
    sub word [fat_rem], 512
    inc word [fat_cl_lba]
    dec word [fat_cl_rem]
    jnz .cl_sector
    jmp .next_cluster
.partial:
    push si
    mov si, fat_sector_buf
    rep movsb
    pop si
    mov word [fat_rem], 0
.next_cluster:
    mov ax, [fat_rem]
    test ax, ax
    jz .ok
    mov ax, bx
    call fat_get_entry
    cmp ax, 0xFFFF
    je .fail
    mov bx, ax
    jmp .read_loop
.ok:
    mov cx, [fat_size]
    clc
    jmp .done
.fail:
    stc
.done:
    pop di
    pop si
    pop dx
    pop bx
    pop ax
    ret

; fat_pack_name: "NAME.EXT" (DS:SI) -> 11 bytes at fat_name_buf
fat_pack_name:
    push ax
    push cx
    push dx
    push si
    push di

    mov di, fat_name_buf
    mov cx, 11
    mov al, ' '
.fill:
    mov [di], al
    inc di
    loop .fill

    mov di, fat_name_buf
    mov cx, 8
.name:
    lodsb
    cmp al, '.'
    je .ext
    test al, al
    jz .done
    cmp al, 13
    je .done
    cmp al, 10
    je .done
    call .upcase
    mov [di], al
    inc di
    loop .name
.skip8:
    lodsb
    cmp al, '.'
    je .ext
    test al, al
    jz .done
    cmp al, 13
    je .done
    cmp al, 10
    je .done
    jmp .skip8
.ext:
    mov di, fat_name_buf+8
    mov cx, 3
.ext_l:
    lodsb
    test al, al
    jz .done
    cmp al, 13
    je .done
    cmp al, 10
    je .done
    cmp al, '.'
    je .done
    call .upcase
    mov [di], al
    inc di
    loop .ext_l
.done:
    pop di
    pop si
    pop dx
    pop cx
    pop ax
    ret
.upcase:
    cmp al, 'a'
    jb .u
    cmp al, 'z'
    ja .u
    sub al, 32
.u:
    ret

; fat_list_root: print every root entry (name + size)
fat_list_root:
    push ax
    push bx
    push cx
    push dx
    push si
    push di

    mov ax, [fat_root_lba]
    mov [fat_scan_lba], ax
    mov ax, [fat_rootsecs]
    mov [fat_scan_rem], ax
.sector:
    mov ax, [fat_scan_lba]
    call fat_read_lba
    jc .done
    mov di, 0
.entry:
    cmp di, 512
    jae .sector_done
    mov al, [fat_sector_buf+di]
    cmp al, 0x00
    je .done
    cmp al, 0xE5
    je .skip
    cmp byte [fat_sector_buf+di+11], 0x0F
    je .skip
    ; print 8.3 name
    push di
    mov bx, di
    mov cx, 8
.name8:
    mov al, [fat_sector_buf+bx]
    cmp al, ' '
    je .ext8
    call vga_putc
    inc bx
    loop .name8
.ext8:
    mov al, [fat_sector_buf+di+8]
    cmp al, ' '
    je .noext
    mov al, '.'
    call vga_putc
    mov bx, di
    add bx, 8
    mov cx, 3
.ext3:
    mov al, [fat_sector_buf+bx]
    cmp al, ' '
    je .noext
    call vga_putc
    inc bx
    loop .ext3
.noext:
    mov al, ' '
    call vga_putc
    mov al, ' '
    call vga_putc
    mov ax, [fat_sector_buf+di+28]
    call vga_putdec16
    mov al, 13
    call vga_putc
    mov al, 10
    call vga_putc
    pop di
.skip:
    add di, 32
    jmp .entry
.sector_done:
    inc word [fat_scan_lba]
    dec word [fat_scan_rem]
    jnz .sector
.done:
    pop di
    pop si
    pop dx
    pop cx
    pop bx
    pop ax
    ret

; fat_mount_first: try each ATA drive, then the floppy
; out: cf=0 mounted
fat_mount_first:
    push ax
    mov al, FAT_DEV_ATA1    ; primary slave = FAT16 volume first
    call fat_mount
    jnc .done
    mov al, FAT_DEV_ATA0
    call fat_mount
    jnc .done
    mov al, FAT_DEV_ATA2
    call fat_mount
    jnc .done
    mov al, FAT_DEV_ATA3
    call fat_mount
    jnc .done
    mov al, FAT_DEV_FDD
    call fdc_ensure
    call fat_mount
.done:
    pop ax
    ret

; ============================================================
; FAT write core (M4d)
; ============================================================

; fat_write_lba: write one sector to the mounted device from fat_sector_buf
; in: ax = LBA ; out: cf=0 ok
fat_write_lba:
    push ax
    push bx
    push cx
    push dx
    push ds
    push si

    cmp byte [fat_device], FAT_DEV_FDD
    jae .floppy

    mov bx, ATA_PRI
    test byte [fat_device], 2
    jz .port_ok
    mov bx, ATA_SEC
.port_ok:
    mov dh, [fat_device]
    and dh, 1
    shl dh, 1
    shl dh, 1
    shl dh, 1
    shl dh, 1
    or dh, 0xE0             ; drive/head byte
    mov cx, ax
    xor dl, dl
    mov ax, KERNEL_SEG
    mov ds, ax
    mov si, fat_sector_buf
    mov al, 1
    call ata_write_lba28
    jmp .done
.floppy:
    stc                     ; FDC write not implemented
.done:
    pop si
    pop ds
    pop dx
    pop cx
    pop bx
    pop ax
    ret

; fat_set_entry: write the FAT entry for a cluster
; in: ax = cluster, cx = value ; out: cf=0 ok
; NOTE: FAT12 entries straddling a sector boundary are not supported.
fat_set_entry:
    mov [fat_set_val], cx
    push ax
    push bx
    push cx
    push dx
    push si
    push di

    cmp byte [fat_is12], 0
    je .fat16

.fat12:
    mov bx, ax              ; cluster
    mov cx, 2
    xor dx, dx
    div cx                  ; ax = cluster/2, dx = parity
    add ax, bx              ; byte offset = cluster*1.5
    push dx                 ; parity
    push ax                 ; byte offset
    mov cl, 9
    shr ax, cl              ; sector within FAT
    add ax, [fat_fat_lba]
    mov [fat_ent_lba], ax
    mov bx, ax
    call fat_read_lba
    pop cx                  ; byte offset
    pop dx                  ; parity
    jc .err
    mov ax, cx
    and ax, 511
    cmp ax, 511
    je .err                 ; straddle: unsupported
    mov si, ax
    mov ax, [fat_set_val]
    test dl, dl
    jnz .odd
.even:
    ; value -> bits 11..0 of the word at si
    and ax, 0x0FFF
    mov bx, [fat_sector_buf+si]
    and bx, 0xF000
    or bx, ax
    mov [fat_sector_buf+si], bx
    jmp .write
.odd:
    ; value -> bits 15..4 of the word at si
    shl ax, 1
    shl ax, 1
    shl ax, 1
    shl ax, 1
    and ax, 0xFFF0
    mov bx, [fat_sector_buf+si]
    and bx, 0x000F
    or bx, ax
    mov [fat_sector_buf+si], bx
.write:
    mov ax, [fat_ent_lba]
    call fat_write_lba
    jc .err
    clc
    jmp .done
.err:
    stc
    jmp .done

.fat16:
    mov bx, ax              ; cluster
    mov cx, 256
    xor dx, dx
    div cx                  ; ax = sector within FAT, dx = entry index
    add ax, [fat_fat_lba]
    mov [fat_ent_lba], ax
    call fat_read_lba
    jc .err
    shl dx, 1
    mov si, dx
    mov ax, [fat_set_val]
    mov [fat_sector_buf+si], ax
    mov ax, [fat_ent_lba]
    call fat_write_lba
    jc .err
    clc
    jmp .done
.done:
    pop di
    pop si
    pop dx
    pop cx
    pop bx
    pop ax
    ret

; fat_alloc_cluster: find the first free cluster and mark it EOF.
; out: cf=0, ax = new cluster ; cf=1 no space
fat_alloc_cluster:
    push bx
    push cx
    push dx
    push si

    cmp byte [fat_is12], 0
    jne .fat12_slow

.fat16:
    ; scan each FAT sector once
    mov ax, [fat_fat_lba]
    mov [fat_scan_lba], ax
    mov ax, [fat_fatsize]
    mov [fat_scan_rem], ax
.s16:
    mov ax, [fat_scan_lba]
    call fat_read_lba
    jc .fail
    mov si, 0
.e16:
    cmp si, 512
    jae .s16_next
    mov ax, [fat_sector_buf+si]
    test ax, ax
    jnz .e16_next
    ; candidate: cluster = sector*256 + si/2
    push si
    mov ax, [fat_scan_lba]
    sub ax, [fat_fat_lba]
    mov cl, 8
    shl ax, cl
    mov cx, si
    shr cx, 1
    add ax, cx
    pop si
    ; bounds: valid clusters are 2 .. fat_clusters+1
    mov dx, [fat_clusters]
    inc dx
    cmp ax, dx
    ja .e16_next
    ; mark EOF
    mov cx, 0xFFFF
    call fat_set_entry
    jc .fail
    clc
    jmp .done
.e16_next:
    add si, 2
    jmp .e16
.s16_next:
    inc word [fat_scan_lba]
    dec word [fat_scan_rem]
    jnz .s16
    jmp .fail

.fat12_slow:
    ; per-entry scan (floppy); 2 .. fat_clusters+1
    mov bx, 2
.s12:
    cmp bx, [fat_clusters]
    ja .fail
    mov ax, bx
    call fat_get_entry
    test ax, ax
    jz .found12
    inc bx
    jmp .s12
.found12:
    mov ax, bx
    mov cx, 0xFFF
    call fat_set_entry
    jc .fail
    clc
    jmp .done
.fail:
    stc
.done:
    pop si
    pop dx
    pop cx
    pop bx
    ret

; fat_append_cluster: extend a cluster chain by one.
; in: ax = current tail cluster ; out: cf=0, ax = new tail cluster
fat_append_cluster:
    push bx
    mov bx, ax              ; old tail
    call fat_alloc_cluster
    jc .fail
    mov cx, ax              ; new cluster
    mov ax, bx              ; old tail
    call fat_set_entry      ; old tail -> new cluster
    jc .fail
    mov ax, cx
    clc
    jmp .done
.fail:
    stc
.done:
    pop bx
    ret

; fat_truncate: free a whole cluster chain.
; in: ax = first cluster ; out: cf=0
fat_truncate:
    push ax
    push bx
    push cx
.loop:
    cmp ax, 2
    jb .done
    cmp ax, 0xFFFF
    jae .done
    mov bx, ax
    call fat_get_entry      ; ax = next (0xFFFF = EOF)
    push ax
    mov ax, bx              ; current
    xor cx, cx
    call fat_set_entry      ; current -> 0
    pop ax                  ; next
    jc .done
    jmp .loop
.done:
    pop cx
    pop bx
    pop ax
    clc
    ret

; fat_dir_commit: add a directory entry.
; in: ax = dir cluster (0 = root), ds:si = 11-byte packed name,
;     bx = first cluster, dx = size, cl = attr ; out: cf=0 ok
fat_dir_commit:
    mov [fat_dir_cl], ax
    mov [fat_ent_name], si
    mov [fat_ent_cl], bx
    mov [fat_ent_size], dx
    mov [fat_ent_attr], cl
    push ax
    push bx
    push cx
    push dx
    push si
    push di

    mov ax, [fat_dir_cl]
    test ax, ax
    jnz .subdir
.root:
    mov ax, [fat_root_lba]
    mov [fat_scan_lba], ax
    mov ax, [fat_rootsecs]
    mov [fat_scan_rem], ax
    jmp .sector
.subdir:
    mov [fat_dir_cl_cur], ax
.dir_cl:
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
.sector:
    mov ax, [fat_scan_lba]
    call fat_read_lba
    jc .fail
    mov di, 0
.entry:
    cmp di, 512
    jae .sector_done
    mov al, [fat_sector_buf+di]
    cmp al, 0x00
    je .found
    cmp al, 0xE5
    je .found
    add di, 32
    jmp .entry
.sector_done:
    inc word [fat_scan_lba]
    dec word [fat_scan_rem]
    jnz .sector
    ; end of this cluster's sectors: next cluster (subdir only)
    mov ax, [fat_dir_cl]
    test ax, ax
    jz .fail
    mov ax, [fat_dir_cl_cur]
    call fat_get_entry
    cmp ax, 0xFFFF
    je .fail
    mov [fat_dir_cl_cur], ax
    jmp .dir_cl
.found:
    mov [fat_ent_off], di
    mov ax, [fat_scan_lba]
    mov [fat_ent_lba], ax
    ; 11-byte name
    mov si, [fat_ent_name]
    mov bx, di
    mov cx, 11
.ncp:
    mov al, [si]
    mov [fat_sector_buf+bx], al
    inc si
    inc bx
    loop .ncp
    ; attr
    mov al, [fat_ent_attr]
    mov [fat_sector_buf+di+11], al
    ; reserved bytes 12..25 = 0
    mov bx, di
    add bx, 12
    mov cx, 14
.zres:
    mov byte [fat_sector_buf+bx], 0
    inc bx
    loop .zres
    ; first cluster + size
    mov ax, [fat_ent_cl]
    mov [fat_sector_buf+di+26], ax
    mov ax, [fat_ent_size]
    mov [fat_sector_buf+di+28], ax
    mov word [fat_sector_buf+di+30], 0
    ; write the dir sector back
    mov ax, [fat_ent_lba]
    call fat_write_lba
    jc .fail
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
    pop ax
    ret

; fat_update_size: update a file's size in its directory entry.
; in: ax = dir sector LBA, di = entry offset, cx = new size ; out: cf=0 ok
fat_update_size:
    mov [fat_ent_lba], ax
    mov [fat_ent_off], di
    mov [fat_ent_size], cx
    push ax
    push di
    push cx
    call fat_read_lba
    jc .fail
    mov di, [fat_ent_off]
    mov ax, [fat_ent_size]
    mov [fat_sector_buf+di+28], ax
    mov word [fat_sector_buf+di+30], 0
    mov ax, [fat_ent_lba]
    call fat_write_lba
    jc .fail
    clc
    jmp .done
.fail:
    stc
.done:
    pop cx
    pop di
    pop ax
    ret

; fat_write_selftest: exercise the write core (M4d demo).
; alloc -> write pattern -> commit root entry -> read back + verify ->
; delete (mark 0xE5) + truncate. Leaves the volume clean.
fat_write_selftest:
    push ax
    push bx
    push cx
    push dx
    push si
    push di

    ; print at a fixed row (7) that no task/banner ever touches
    mov ax, 7
    mov [vga_row], ax
    mov word [vga_col], 0
    mov si, msg_fatw_head
    call vga_puts

    ; pre-clean: if TMP.DAT already exists (previous failed run), delete it
    mov si, name_tmpdat
    call fat_pack_name
    mov si, fat_name_buf
    call fat_find_entry
    jc .alloc
    mov [fat_ws_cl], ax
    mov ax, [fat_last_lba]
    mov [fat_ws_dirlba], ax
    mov ax, [fat_last_off]
    mov [fat_ws_diroff], ax
    mov ax, [fat_ws_dirlba]
    call fat_read_lba
    jc .alloc
    mov si, [fat_ws_diroff]
    mov byte [fat_sector_buf+si], 0xE5
    mov ax, [fat_ws_dirlba]
    call fat_write_lba
    jc .alloc
    mov ax, [fat_ws_cl]
    call fat_truncate

.alloc:
    ; 1. allocate a cluster
    call fat_alloc_cluster
    jc .fail
    mov [fat_ws_cl], ax

    ; 2. write a pattern to its first data sector
    mov ax, [fat_ws_cl]
    dec ax
    dec ax
    mov cl, [fat_spc]
    xor ch, ch
    mul cx
    add ax, [fat_data_lba]
    mov [fat_ws_lba], ax
    mov di, fat_sector_buf
    mov cx, 256
    mov ax, 0x4141
.pat:
    mov [di], ax
    inc di
    inc di
    add ax, 0x0101
    loop .pat
    mov ax, [fat_ws_lba]
    call fat_write_lba
    jc .fail

    ; 3. commit root entry TMP.DAT -> cluster, size 16
    mov si, name_tmpdat
    call fat_pack_name
    mov si, fat_name_buf
    xor ax, ax              ; root dir
    mov bx, [fat_ws_cl]
    mov dx, 16
    mov cl, 0x20            ; archive attr
    call fat_dir_commit
    jc .fail

    ; 4. find + read back + verify
    mov si, name_tmpdat
    call fat_pack_name
    mov si, fat_name_buf
    call fat_find_entry
    jc .fail
    cmp ax, [fat_ws_cl]
    jne .fail
    cmp cx, 16
    jne .fail
    mov ax, [fat_last_lba]
    mov [fat_ws_dirlba], ax
    mov ax, [fat_last_off]
    mov [fat_ws_diroff], ax
    mov ax, [fat_ws_lba]
    call fat_read_lba
    jc .fail
    cmp word [fat_sector_buf], 0x4141
    jne .fail
    cmp word [fat_sector_buf+2], 0x4242
    jne .fail

    ; 5. delete: mark 0xE5 + truncate (volume left clean)
    mov ax, [fat_ws_dirlba]
    call fat_read_lba
    jc .fail
    mov si, [fat_ws_diroff]
    mov byte [fat_sector_buf+si], 0xE5
    mov ax, [fat_ws_dirlba]
    call fat_write_lba
    jc .fail
    mov ax, [fat_ws_cl]
    call fat_truncate
    jc .fail

    mov si, msg_fatw_ok
    call vga_puts
    jmp .done
.fail:
    mov si, msg_fatw_fail
    call vga_puts
.done:
    pop di
    pop si
    pop dx
    pop cx
    pop bx
    pop ax
    ret

; ---- BSS ----
fat_device    db 0
fat_spc       db 0
fat_resvd     dw 0
fat_nfats     db 0
fat_rootent   dw 0
fat_totalsec  dw 0
fat_fatsize   dw 0
fat_fat_lba   dw 0
fat_root_lba  dw 0
fat_data_lba  dw 0
fat_rootsecs  dw 0
fat_clusters  dw 0
fat_is12      db 0
fat_scan_lba  dw 0
fat_scan_rem  dw 0
fat_rem       dw 0
fat_size      dw 0
fat_cl_lba    dw 0
fat_cl_rem    dw 0
fat_name_buf  times 11 db 0
fat_sector_buf times 512 db 0

; ---- FAT write core scratch (M4d) ----
fat_set_val    dw 0
fat_dir_cl     dw 0
fat_dir_cl_cur dw 0
fat_ent_cl     dw 0
fat_ent_size   dw 0
fat_ent_attr   db 0
fat_ent_name   dw 0
fat_ent_lba    dw 0
fat_ent_off    dw 0
fat_last_lba   dw 0
fat_last_off   dw 0
fat_ws_cl      dw 0
fat_ws_lba     dw 0
fat_ws_dirlba  dw 0
fat_ws_diroff  dw 0

name_tmpdat    db 'TMP.DAT', 0
msg_fatw_head  db 'FATW: alloc/write/commit/verify/delete', 13, 10, 0
msg_fatw_ok    db 'FATW: selftest OK', 13, 10, 0
msg_fatw_fail  db 'FATW: selftest FAIL', 13, 10, 0
