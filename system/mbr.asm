; ============================================================
; mbr.asm - MBR partition scan + root-partition switching
;
; At boot, every present ATA drive (0-3 = hda..hdd) is scanned for
; a classic MBR (0xAA55 at sector 0, BPB-looking sectors skipped).
; Valid primary partitions are recorded in part_table[].
;
; User-visible fds:
;   fd 1..4   whole disks hda..hdd
;   fd 5..20  partitions (fd = FD_PART_0 + part_n - 1, part_n = 1..16)
;   fd 21     root-partition switch: write n (1..16) to make it the
;             current root filesystem, read to query (0 = whole-disk
;             boot volume).
;
; part_select() re-mounts the FAT layer on the selected partition via
; fat_base_lba (added inside fat_read_lba/fat_write_lba), so the whole
; filesystem stack works unchanged on partitions.
; ============================================================

; ---- sector I/O for a specific ATA device ----
; dev_read_lba: read one sector into fat_sector_buf.
; in: dl = device (0-3), cx = LBA[15:0], al = LBA[23:16]
; out: cf=0 ok
dev_read_lba:
    push bx
    push cx
    push dx
    push di
    push es
    mov bx, ATA_PRI
    test dl, 2
    jz .port_ok
    mov bx, ATA_SEC
.port_ok:
    mov dh, dl
    and dh, 1
    shl dh, 1
    shl dh, 1
    shl dh, 1
    shl dh, 1
    or dh, 0xE0             ; drive/head byte, LBA[27:24] = 0
    mov dl, al              ; LBA[23:16]
    mov di, fat_sector_buf
    mov ax, KERNEL_SEG
    mov es, ax
    mov al, 1
    call ata_read_lba28
    pop es
    pop di
    pop dx
    pop cx
    pop bx
    ret

; dev_write_lba: write fat_sector_buf to one sector.
; in: dl = device (0-3), cx = LBA[15:0], al = LBA[23:16]
; out: cf=0 ok
dev_write_lba:
    push bx
    push cx
    push dx
    push si
    push ds
    mov bx, ATA_PRI
    test dl, 2
    jz .port_ok
    mov bx, ATA_SEC
.port_ok:
    mov dh, dl
    and dh, 1
    shl dh, 1
    shl dh, 1
    shl dh, 1
    shl dh, 1
    or dh, 0xE0
    mov dl, al              ; LBA[23:16]
    mov ax, KERNEL_SEG
    mov ds, ax
    mov si, fat_sector_buf
    mov al, 1
    call ata_write_lba28
    pop ds
    pop si
    pop dx
    pop cx
    pop bx
    ret

; ---- MBR scan ----
; mbr_scan: read LBA 0 of every present ATA drive and build part_table.
mbr_scan:
    push ax
    push bx
    push cx
    push dx
    push si
    push di
    mov di, part_table
    mov cx, part_table_len / 2
    xor ax, ax
    rep stosw
    mov word [part_count], 0
    xor bx, bx              ; device 0..3
.drive:
    mov al, 1
    mov cl, bl
    shl al, cl
    test al, [ata_drive_mask]
    jz .next
    xor ax, ax
    mov cx, ax
    mov dl, bl
    call dev_read_lba
    jc .next
    ; a whole-disk FAT volume has a BPB (word 11 == 512); skip it
    cmp word [fat_sector_buf+11], 512
    je .next
    cmp word [fat_sector_buf+510], MBR_SIG
    jne .next
    ; parse the 4 partition entries
    mov ax, bx
    mov cl, 5
    shl ax, cl              ; device*32
    add ax, part_table
    mov si, ax
    mov di, MBR_PT_OFF
    mov cx, MBR_NPARTS
.entry:
    mov al, [fat_sector_buf+di+4]
    test al, al
    jz .entry_next
    mov al, [fat_sector_buf+di]
    mov [si+PART_BOOT], al
    mov ax, [fat_sector_buf+di+8]
    mov [si+PART_START], ax
    mov al, [fat_sector_buf+di+10]
    mov [si+PART_START_HI], al
    mov al, [fat_sector_buf+di+4]
    mov [si+PART_TYPE], al
    inc word [part_count]
.entry_next:
    add si, 8
    add di, 16
    loop .entry
.next:
    inc bl
    cmp bl, N_IDE
    jb .drive
    pop di
    pop si
    pop dx
    pop cx
    pop bx
    pop ax
    ret
; part_lookup: in ax = n (1..16). out dl = drive, si = part_table entry.
; cf=0 ok, cf=1 invalid / empty slot
part_lookup:
    test ax, ax
    jz .bad
    cmp ax, MAX_PART_N
    ja .bad
    dec ax
    mov cx, MBR_NPARTS
    xor dx, dx
    div cx                  ; ax = drive, dx = slot
    mov si, dx              ; save the slot before dl is overwritten
    mov dl, al              ; dl = drive (returned)
    ; entry offset = drive*32 + slot*8
    mov bx, dx              ; bx = drive
    mov cl, 5
    shl bx, cl              ; bx = drive*32
    mov ax, si
    mov cl, 3
    shl ax, cl              ; ax = slot*8
    add ax, bx
    add ax, part_table
    mov si, ax
    cmp byte [si+PART_TYPE], 0
    je .bad
    clc
    ret
.bad:
    stc
    ret

; part_select: in ax = 0 (whole-disk boot volume) or n (1..16).
; out: cf=0 ok. On success the FAT layer is re-mounted on the selected
; volume and every task cwd is reset to root.
part_select:
    mov [part_new], ax
    ; save old state so a failed mount can be rolled back
    mov al, [cur_part]
    mov [part_old], al
    mov ax, [fat_base_lba]
    mov [part_old_base], ax
    mov al, [fat_base_hi]
    mov [part_old_hi], al
    mov al, [fat_device]
    mov [part_old_dev], al

    mov ax, [part_new]
    test ax, ax
    jnz .sel
    ; deselect -> back to the whole-disk boot volume
    mov al, [fat_boot_device]
    mov [fat_device], al
    mov word [fat_base_lba], 0
    mov byte [fat_base_hi], 0
    mov al, [fat_boot_device]
    call fat_mount
    jc .restore
    mov byte [cur_part], 0
    clc
    jmp .done
.sel:
    call part_lookup
    jc .restore
    mov byte [fat_device], dl
    mov ax, [si+PART_START]
    mov [fat_base_lba], ax
    mov al, [si+PART_START_HI]
    mov [fat_base_hi], al
    mov al, [part_new]
    mov [cur_part], al
    mov al, [fat_device]
    call fat_mount
    jc .restore
    call part_reset_cwd
    clc
    jmp .done
.restore:
    mov al, [part_old_dev]
    mov [fat_device], al
    mov ax, [part_old_base]
    mov [fat_base_lba], ax
    mov al, [part_old_hi]
    mov [fat_base_hi], al
    mov al, [part_old]
    mov [cur_part], al
    stc
.done:
    ret
; part_reset_cwd: reset the kernel cwd and every task's cwd to root.
part_reset_cwd:
    push ax
    push bx
    push cx
    push es
    mov word [kern_cwd], 0
    mov cx, N_TASKS
    xor bx, bx
.loop:
    push bx
    shl bx, 1
    mov ax, [task_list+bx]
    pop bx
    cmp ax, 0xFFFF
    je .next
    mov es, ax
    mov word [es:TCB_CWD], 0
.next:
    inc bx
    loop .loop
    pop es
    pop cx
    pop bx
    pop ax
    ret

; part_putnum: print ax (0..9999) as decimal without leading zeros.
part_putnum:
    push ax
    push bx
    push cx
    push dx
    mov bx, 10
    mov cx, 0
.split:
    xor dx, dx
    div bx
    push dx                 ; digit
    inc cx
    test ax, ax
    jnz .split
.emit:
    pop dx
    mov al, dl
    add al, '0'
    call vga_putc
    loop .emit
    pop dx
    pop cx
    pop bx
    pop ax
    ret

; ---- boot banner ----
; part_print: list the partitions found (e.g. "MBR: hda1 hda2 hdc1").
part_print:
    push ax
    push bx
    push cx
    push dx
    push si
    push di
    cmp word [part_count], 0
    jne .have
    mov si, msg_mbr_none
    call vga_puts
    jmp .done
.have:
    mov si, msg_mbr
    call vga_puts
    xor bx, bx              ; drive
.drive:
    mov si, part_table
    mov ax, bx
    mov cl, 5
    shl ax, cl
    add si, ax              ; si = this drive's entries
    mov dx, 1               ; slot number 1..4
    mov cx, MBR_NPARTS
.slot:
    cmp byte [si+PART_TYPE], 0
    je .sl
    push cx
    push dx
    push si
    mov si, drive_names
    mov ax, bx
    mov cl, 2
    shl ax, cl              ; *4 (each name is 4 bytes: 'hda',0)
    add si, ax
    call vga_puts
    mov ax, dx
    call part_putnum
    mov al, ' '
    call vga_putc
    pop si
    pop dx
    pop cx
.sl:
    add si, 8
    inc dx
    loop .slot
    inc bx
    cmp bx, N_IDE
    jb .drive
    mov si, msg_crlf
    call vga_puts
.done:
    pop di
    pop si
    pop dx
    pop cx
    pop bx
    pop ax
    ret

; ---- data ----
part_table:
    times (N_IDE * MBR_NPARTS * 8) db 0
part_table_len equ $ - part_table
part_count     dw 0
cur_part       db 0            ; current root partition (0 = whole-disk boot)
fat_boot_device db 0           ; device the kernel booted its root from

part_new      dw 0
part_old      db 0
part_old_base dw 0
part_old_hi   db 0
part_old_dev  db 0

msg_mbr       db 'MBR: ', 0
msg_mbr_none  db 'MBR: none', 13, 10, 0
drive_names   db 'hda', 0
              db 'hdb', 0
              db 'hdc', 0
              db 'hdd', 0
