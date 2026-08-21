; ============================================================
; Raw floppy driver: FDC 82077AA at 0x3F2-0x3F7 + 8237 DMA
; channel 2. Single-sector reads via DMA_BUF_SEG (0xA000).
; Geometry: 1.44MB, 80 cyl, 2 heads, 18 spt (FAT12).
; ============================================================

; fdc_init: reset controller, drain reset sensei, SPECIFY, RECALIBRATE A
fdc_init:
    push ax
    mov dx, FDC_DOR
    mov al, 0x00            ; reset asserted
    out dx, al
    call fdc_delay
    mov al, 0x0C            ; normal, DMA/IRQ on, drive A, motor off
    out dx, al
    call fdc_delay
    ; after reset the controller holds 4 pending SENSE INTERRUPT results;
    ; drain them (see Intel 82077AA 7.4 "Drive Polling", SeaBIOS does the same)
    mov cx, 4
.si:
    call fdc_sense_int
    jc .fail
    loop .si
    call fdc_motor_on
    jc .fail
    call fdc_specify
    jc .fail
    call fdc_recal
    jc .fail
    clc
    jmp .done
.fail:
    stc
.done:
    pop ax
    ret

; fdc_read_lba: in ax=LBA, es:di=dest; reads 512B via DMA buffer
fdc_read_lba:
    push ax
    push bx
    push cx
    push dx
    push si
    push di
    push es

    ; CHS: cyl=LBA/36, head=(LBA%36)/18, sect=(LBA%18)+1
    mov cx, 36
    xor dx, dx
    div cx                  ; ax=cyl, dx=rem
    push ax                 ; save cyl
    mov ax, dx
    mov cl, 18
    xor dx, dx
    div cx                  ; ax=head, dx=sect-1
    inc dx                  ; sector 1-based
    mov bx, ax              ; bx=head
    pop cx                  ; cl = cyl
    mov ch, cl              ; ch = cyl
    mov al, dl              ; al = sector
    mov cl, bl              ; cl = head

    call fdc_read_sector
    jc .fail

    ; copy DMA buffer -> es:di
    push ds
    mov ax, DMA_BUF_SEG
    mov ds, ax
    mov si, 0
    mov cx, 256
    rep movsw
    pop ds
    clc
    jmp .done
.fail:
    stc
.done:
    pop es
    pop di
    pop si
    pop dx
    pop cx
    pop bx
    pop ax
    ret

; fdc_read_sector: in ch=cyl, cl=head, al=sector; data to DMA buffer.
; No explicit SEEK: the READ command carries the cylinder and the FDC
; performs an implicit seek (EIS config / 82077AA default).
fdc_read_sector:
    push ax
    push cx
    push dx
    push si
    mov byte [fdc_cyl], ch
    mov byte [fdc_head], cl
    mov byte [fdc_sect], al
    call fdc_motor_on
    jc .fail
    mov si, 3
.retry:
    call dma_setup_read
    jc .fail
    call fdc_read_cmd
    jnc .ok
    call fdc_recal
    dec si
    jnz .retry
.fail:
    stc
    jmp .done
.ok:
    clc
.done:
    pop si
    pop dx
    pop cx
    pop ax
    ret

; ---- low-level helpers ----

; fdc_send: out al to data reg (waits RQM=1, DIO=0); cf=1 on timeout
fdc_send:
    push ax
    push cx
    push dx
    mov ah, al
    mov cx, 0xFFFF
    mov dx, FDC_MSR
.sw:
    in al, dx
    test al, 0x80
    jz .spin
    test al, 0x40
    jnz .spin
    mov al, ah
    mov dx, FDC_DATA
    out dx, al
    clc
    jmp .done
.spin:
    dec cx
    jnz .sw
    stc
.done:
    pop dx
    pop cx
    pop ax
    ret

; fdc_recv: in al from data reg (waits RQM=1, DIO=1); cf=1 on timeout
fdc_recv:
    push cx
    push dx
    mov cx, 0xFFFF
    mov dx, FDC_MSR
.rw:
    in al, dx
    test al, 0x80
    jz .spin
    test al, 0x40
    jz .spin
    mov dx, FDC_DATA
    in al, dx
    clc
    jmp .done
.spin:
    dec cx
    jnz .rw
    stc
    mov al, 0
.done:
    pop dx
    pop cx
    ret

; dma_setup_read: program 8237 ch2 for FDC->memory transfer
dma_setup_read:
    push ax
    mov al, 0
    out DMA_CFF, al         ; clear byte pointer flip-flop
    mov al, 0x46            ; ch2 read, single, increment, no autoinit
    out DMA_MODE, al
    mov al, 0x00            ; address low = 0x00 (base 0xA000)
    out DMA_ADDR2, al
    mov al, 0xA0            ; address high = 0xA0 (base 0xA000)
    out DMA_ADDR2, al
    mov al, 0xFF            ; count = 511 (bytes - 1)
    out DMA_CNT2, al
    mov al, 0x01
    out DMA_CNT2, al
    mov al, 0x00            ; page register 0x00 (physical 0xA0000..0xAFFFF)
    out DMA_PAGE2, al
    mov al, 0x02            ; unmask ch2
    out DMA_MASK, al
    pop ax
    ret

; fdc_seek: in al=cyl. SEEK and RECALIBRATE complete by raising the IRQ;
; their ST0 is read via SENSE INTERRUPT STATUS, NOT the data register.
fdc_seek:
    push ax
    mov byte [fdc_cyl], al
    mov al, 0x0F
    call fdc_send
    jc .fail
    mov al, 0x00            ; drive 0 head 0
    call fdc_send
    jc .fail
    mov al, [fdc_cyl]
    call fdc_send
    jc .fail
    call fdc_sense_int      ; ST0
    jc .fail
    test al, 0xC0           ; abnormal termination / invalid cmd
    jnz .fail
    clc
    jmp .done
.fail:
    stc
.done:
    pop ax
    ret

; fdc_sense_int: SENSE INTERRUPT STATUS (0x08); out al = ST0
; Returns TWO result bytes (ST0, PCN); both must be consumed.
fdc_sense_int:
    push cx
    push dx
    mov al, 0x08
    call fdc_send
    jc .fail
    call fdc_recv           ; al = ST0
    jc .fail
    mov cl, al              ; save ST0
    call fdc_recv           ; PCN (discard)
    jc .fail
    mov al, cl              ; return ST0 in al
    pop dx
    pop cx
    clc
    ret
.fail:
    pop dx
    pop cx
    stc
    ret

fdc_recal:
    push ax
    mov al, 0x07
    call fdc_send
    jc .fail
    mov al, 0x00
    call fdc_send
    jc .fail
    call fdc_sense_int      ; ST0
    jc .fail
    test al, 0xC0
    jnz .fail
    clc
    jmp .done
.fail:
    stc
.done:
    pop ax
    ret

; fdc_read_cmd: MFM READ sector, 9 cmd bytes + 7 result bytes
fdc_read_cmd:
    push ax
    mov al, 0xE6
    call fdc_send
    jc .fail
    mov al, [fdc_head]
    shl al, 1
    shl al, 1
    call fdc_send
    jc .fail
    mov al, [fdc_cyl]
    call fdc_send
    jc .fail
    mov al, [fdc_head]
    call fdc_send
    jc .fail
    mov al, [fdc_sect]
    call fdc_send
    jc .fail
    mov al, 0x02            ; 512 bytes/sector
    call fdc_send
    jc .fail
    mov al, [fdc_sect]      ; EOT = target sector (single-sector read)
    call fdc_send
    jc .fail
    mov al, 0x1B            ; gap 27
    call fdc_send
    jc .fail
    mov al, 0xFF            ; DTL
    call fdc_send
    jc .fail
    ; result: ST0 ST1 ST2 cyl head sect bps
    call fdc_recv
    jc .fail
    mov ah, al              ; ST0
    call fdc_recv
    jc .fail
    mov bl, al              ; ST1
    call fdc_recv
    jc .fail
    mov bh, al              ; ST2
    call fdc_recv
    jc .fail
    call fdc_recv
    jc .fail
    call fdc_recv
    jc .fail
    call fdc_recv
    jc .fail
    mov al, ah
    and al, 0xC0
    jnz .fail
    test bl, bl
    jnz .fail
    test bh, bh
    jnz .fail
    clc
    jmp .done
.fail:
    stc
.done:
    pop ax
    ret

; fdc_delay: busy-wait (~motor spin-up settle). Outer 0x0100 x inner
; 0xFFFF = ~16M iterations (~0.5s on a real 25MHz 486; fast in QEMU).
fdc_delay:
    push cx
    push dx
    mov dx, 0x0100
.outer:
    mov cx, 0xFFFF
.inner:
    loop .inner
    dec dx
    jnz .outer
    pop dx
    pop cx
    ret

; ---- BSS ----
fdc_cyl    db 0
fdc_head   db 0
fdc_sect   db 0
fdc_motor  db 0
fdc_ready  db 0

; fdc_ensure: run fdc_init exactly once (idempotent)
fdc_ensure:
    push ax
    cmp byte [fdc_ready], 1
    je .done
    call fdc_init
    jc .done
    mov byte [fdc_ready], 1
.done:
    pop ax
    ret

; fdc_motor_on: DOR drive A motor; delays once per session
fdc_motor_on:
    push ax
    cmp byte [fdc_motor], 1
    je .on
    mov dx, FDC_DOR
    mov al, 0x1C
    out dx, al
    mov byte [fdc_motor], 1
    call fdc_delay
.on:
    pop ax
    clc
    ret

fdc_specify:
    push ax
    mov al, 0x03
    call fdc_send
    jc .fail
    mov al, 0xDF
    call fdc_send
    jc .fail
    mov al, 0x02
    call fdc_send
    jc .fail
    clc
    jmp .done
.fail:
    stc
.done:
    pop ax
    ret
