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
