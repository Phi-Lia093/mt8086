; ============================================================
; Raw ATA/IDE PIO driver (LBA28, 16-bit data) - no BIOS.
; Scratch state lives in kernel BSS (single-threaded kernel).
; ============================================================

; ata_init: probe both channels, both drives; set ata_drive_mask.
ata_init:
    push ax
    push bx
    push dx
    mov byte [ata_drive_mask], 0

    mov bx, ATA_PRI
    mov dh, 0
    call ata_probe_drive
    jc .pm
    or byte [ata_drive_mask], 1
.pm:
    mov bx, ATA_PRI
    mov dh, 1
    call ata_probe_drive
    jc .ps
    or byte [ata_drive_mask], 2
.ps:
    mov bx, ATA_SEC
    mov dh, 0
    call ata_probe_drive
    jc .sm
    or byte [ata_drive_mask], 4
.sm:
    mov bx, ATA_SEC
    mov dh, 1
    call ata_probe_drive
    jc .ss
    or byte [ata_drive_mask], 8
.ss:
    pop dx
    pop bx
    pop ax
    ret

; ata_probe_drive: in bx=base port, dh=drive (0 master/1 slave)
; out: cf=0 found (ata_cap = LBA28 sectors, word 60), cf=1 absent
ata_probe_drive:
    push ax
    push cx
    push dx
    push si

    ; select drive, no LBA
    ; NOTE: capture dh FIRST - mov dx,bx clobbers dh!
    mov al, dh
    shl al, 1
    shl al, 1
    shl al, 1
    shl al, 1
    or al, 0xA0
    mov dx, bx
    add dx, 6
    out dx, al

    ; issue IDENTIFY
    mov dx, bx
    add dx, 7
    mov al, ATA_CMD_IDENT
    out dx, al

    ; small settle delay
    mov cx, 0x0100
.settle:
    loop .settle

    in al, dx
    cmp al, 0xFF            ; floating bus = no device
    je .fail
    test al, 0x01           ; ERR set = no device
    jnz .fail

    ; wait for DRQ
    mov cx, 0xFFFF
.drq:
    in al, dx
    test al, 0x80           ; still BSY
    jnz .drq
    test al, 0x08           ; DRQ ready
    jnz .have
    loop .drq
    jmp .fail
.have:
    ; read 256 words, capture word 60 (LBA28 sectors)
    mov dx, bx
    mov cx, 256
    mov si, 0               ; word index
.discard:
    in ax, dx
    cmp si, 60
    jne .next
    mov [ata_cap], ax
.next:
    inc si
    loop .discard
    ; read status register to clear INTRQ (spec: status read
    ; acknowledges the interrupt; leaving it pending makes QEMU's
    ; isapc abort the NEXT command with ERR|ABRT)
    mov dx, bx
    add dx, 7
    in al, dx
    test al, 0x01
    jnz .fail
    clc
    jmp .done
.fail:
    stc
.done:
    pop si
    pop cx
    pop dx
    pop ax
    ret

; ata_read_lba28: read sectors
; in: al=count(1-255), bx=base port, cx=LBA[15:0], dl=LBA[23:16],
;     dh=0xE0|drive<<4|LBA[27:24], es:di=dest
; out: cf=0 ok, cf=1 error (after retries)
ata_read_lba28:
    pushf
    cli
    push ax
    push bx
    push cx
    push dx
    push si
    push di

    mov [ata_port], bx
    mov [ata_lba], cx
    mov [ata_lbam], dl
    mov [ata_drvb], dh
    mov [ata_count], al
    mov [ata_buf], di

    mov si, 3               ; retries
.retry:
    mov al, [ata_count]
    mov [ata_rem], al
    mov di, [ata_buf]
    mov bx, [ata_port]
    mov cx, [ata_lba]
    mov dl, [ata_lbam]
    mov dh, [ata_drvb]

    ; 1. select drive (drive/head register first)
    ; NOTE: capture dh FIRST - mov dx,bx clobbers dh!
    mov al, dh
    mov dx, bx
    add dx, 6
    out dx, al

    ; 2. wait not busy
    mov dx, bx
    add dx, 7
    mov cx, 0xFFFF
.wb:
    in al, dx
    test al, 0x80
    jz .nb
    loop .wb
    jmp .fail
.nb:
    ; restore LBA low (wait loop used cx as timeout counter)
    mov cx, [ata_lba]
    ; 3. features = 0
    mov dx, bx
    inc dx
    xor al, al
    out dx, al
    ; 3. sector count
    inc dx
    mov al, [ata_count]
    out dx, al
    ; 4-6. LBA registers
    inc dx
    mov al, cl
    out dx, al
    inc dx
    mov al, ch
    out dx, al
    ; port+5 = LBA high (read into AL, NOT dl - dl is the low byte of port dx!)
    inc dx
    mov al, [ata_lbam]
    out dx, al
    ; 8. command: skip 0x1F6 (drive already selected above), go to 0x1F7
    inc dx
    inc dx
    mov al, ATA_CMD_READ
    out dx, al

    ; ---- data phase: rem sectors of 256 words each ----
.sector:
    mov dx, bx
    add dx, 7
    mov cx, 0xFFFF
.drq_wait:
    in al, dx
    test al, 0x80
    jnz .drq_wait
    test al, 0x01           ; ERR
    jnz .fail
    test al, 0x08           ; DRQ
    jnz .have_drq
    loop .drq_wait
    jmp .fail
.have_drq:
    mov dx, bx
    mov cx, 256
.pio:
    in ax, dx
    stosw
    loop .pio
    dec byte [ata_rem]
    jnz .sector

    ; final status read clears INTRQ; check ERR
    mov dx, bx
    add dx, 7
    in al, dx
    test al, 0x01
    jnz .fail
    clc
    jmp .done
.fail:
    ; software reset, then retry
    mov dx, bx
    add dx, 0x206
    mov al, 0x06
    out dx, al
    mov cx, 0xFFFF
.r1:
    loop .r1
    mov al, 0x0E
    out dx, al
    mov cx, 0xFFFF
.r2:
    loop .r2
    dec si
    jnz .retry
    stc
.done:
    pop di
    pop si
    pop dx
    pop cx
    pop bx
    pop ax
    popf
    ret

; ata_write_lba28: write sectors (PIO)
; in: al=count(1-255), bx=base port, cx=LBA[15:0], dl=LBA[23:16],
;     dh=0xE0|drive<<4|LBA[27:24], ds:si = src
; out: cf=0 ok, cf=1 error (after retries)
ata_write_lba28:
    pushf
    cli
    push ax
    push bx
    push cx
    push dx
    push si

    mov [ata_port], bx
    mov [ata_lba], cx
    mov [ata_lbam], dl
    mov [ata_drvb], dh
    mov [ata_count], al
    mov [ata_buf], si

    mov di, 3               ; retries (di is free here; si = src pointer)
.retry:
    mov al, [ata_count]
    mov [ata_rem], al
    mov si, [ata_buf]
    mov bx, [ata_port]
    mov cx, [ata_lba]
    mov dl, [ata_lbam]
    mov dh, [ata_drvb]

    ; 1. select drive (capture dh FIRST - mov dx,bx clobbers dh)
    mov al, dh
    mov dx, bx
    add dx, 6
    out dx, al

    ; 2. wait not busy
    mov dx, bx
    add dx, 7
    mov cx, 0xFFFF
.wb:
    in al, dx
    test al, 0x80
    jz .nb
    loop .wb
    jmp .fail
.nb:
    ; restore LBA low
    mov cx, [ata_lba]
    ; 3. features = 0
    mov dx, bx
    inc dx
    xor al, al
    out dx, al
    ; 4. sector count
    inc dx
    mov al, [ata_count]
    out dx, al
    ; 5-7. LBA registers
    inc dx
    mov al, cl
    out dx, al
    inc dx
    mov al, ch
    out dx, al
    inc dx
    mov al, [ata_lbam]
    out dx, al
    ; 8. command (skip 0x1F6 drive reg, already selected)
    inc dx
    inc dx
    mov al, ATA_CMD_WRITE
    out dx, al

    ; ---- data phase: rem sectors of 256 words each ----
.sector:
    mov dx, bx
    add dx, 7
    mov cx, 0xFFFF
.drq_wait:
    in al, dx
    test al, 0x80
    jnz .drq_wait
    test al, 0x01           ; ERR
    jnz .fail
    test al, 0x08           ; DRQ (ready to accept data)
    jnz .have_drq
    loop .drq_wait
    jmp .fail
.have_drq:
    mov dx, bx
    mov cx, 256
.pio:
    lodsw
    out dx, ax
    loop .pio
    mov ax, [ata_buf]
    add ax, 256
    mov [ata_buf], ax
    mov si, ax
    dec byte [ata_rem]
    jnz .sector

    ; all sectors written: wait for completion, then check ERR
    mov dx, bx
    add dx, 7
    mov cx, 0xFFFF
.fin:
    in al, dx
    test al, 0x80
    jnz .fin
    test al, 0x01
    jnz .fail
    clc
    jmp .done
.fail:
    ; software reset, then retry
    mov dx, bx
    add dx, 0x206
    mov al, 0x06
    out dx, al
    mov cx, 0xFFFF
.r1:
    loop .r1
    mov al, 0x0E
    out dx, al
    mov cx, 0xFFFF
.r2:
    loop .r2
    dec di
    jnz .retry
    stc
.done:
    pop si
    pop dx
    pop cx
    pop bx
    pop ax
    popf
    ret

; ---- BSS scratch ----
ata_drive_mask db 0
ata_cap        dw 0
ata_port       dw 0
ata_lba        dw 0
ata_lbam       db 0
ata_drvb       db 0
ata_count      db 0
ata_rem        db 0
ata_buf        dw 0
