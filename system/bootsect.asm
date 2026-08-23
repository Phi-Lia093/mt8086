; mt8086 boot sector
; Loads the kernel image from sector 2.. into 0x0100:0x0000 (physical 0x1000).
; The kernel image's first word holds its sector count.
org 0x7C00
bits 16

%include "defs.inc"

start:
    xor ax, ax
    mov ds, ax
    mov es, ax
    mov ss, ax
    mov sp, 0x7C00

    mov ax, 0x0003
    int 0x10

    mov si, msg_loading
    call print_string

    mov ax, KERNEL_SEG
    mov es, ax
    xor bx, bx

    ; read sector count (first word of the system image)
    mov ah, 0x02
    mov al, 0x01
    mov ch, 0x00
    mov cl, 0x02
    mov dh, 0x00
    mov dl, 0x80
    int 0x13
    jc read_error

    mov ax, [es:bx]
    mov [sector_count], ax
    cmp ax, 0
    jle invalid_count
    cmp ax, MAX_SECTORS
    jg too_big

    mov si, msg_sectors
    call print_string
    mov ax, [sector_count]
    call print_hex
    mov si, msg_success
    call print_string

    ; load the whole kernel image
    mov ax, KERNEL_SEG
    mov es, ax
    xor bx, bx
    mov ah, 0x02
    mov al, [sector_count]
    mov ch, 0x00
    mov cl, 0x02
    mov dh, 0x00
    mov dl, 0x80
    int 0x13
    jc read_error

    mov ax, [sector_count]
    mov [es:bx], ax

    ; far jump to kernel entry (offset 2, past the count word)
    mov ax, KERNEL_SEG
    push ax
    mov ax, 0x0002
    push ax
    retf

read_error:
    mov si, msg_read_error
    call print_string
    jmp $

invalid_count:
    mov si, msg_invalid_count
    call print_string
    jmp $

too_big:
    mov si, msg_too_big
    call print_string
    jmp $

print_string:
    push ax
    push bx
    mov ah, 0x0E
.print_loop:
    lodsb
    test al, al
    jz .print_done
    int 0x10
    jmp .print_loop
.print_done:
    pop bx
    pop ax
    ret

print_hex:
    push ax
    push bx
    push cx
    push dx
    mov cx, 4
    mov bx, ax
.hex_loop:
    rol bx, 1
    rol bx, 1
    rol bx, 1
    rol bx, 1
    mov ax, bx
    and ax, 0x000F
    cmp al, 10
    jl .hex_digit
    add al, 'A' - 10
    jmp .hex_char
.hex_digit:
    add al, '0'
.hex_char:
    mov ah, 0x0E
    int 0x10
    loop .hex_loop
    pop dx
    pop cx
    pop bx
    pop ax
    ret

sector_count dw 0
msg_loading db 'Loading system...', 13, 10, 0
msg_sectors db 'Sector count: ', 0
msg_success db ' - jumping to 0x0100:0x0002', 13, 10, 0
msg_too_big db 'ERROR: kernel exceeds load cap!', 13, 10, 0
msg_read_error db 'ERROR: Read error!', 13, 10, 0
msg_invalid_count db 'ERROR: Invalid sector count!', 13, 10, 0

; ---- MBR partition table ----
; This boot sector doubles as the MBR. The partition table is hardcoded
; to match build_disk.sh / the 16 MB disk layout:
;   part1: FAT16 (0x06), bootable, starts at LBA 64 (32 KB of boot area
;   before it) and fills the rest of the disk (32768 - 64 = 32704 sectors).
; CHS fields are informational only - the kernel uses the LBA fields.
times 446 - ($ - $$) db 0
db 0x80                 ; boot flag
db 0x01, 0x08, 0x00     ; CHS start: LBA 64 -> head 1, sector 2, cyl 0
db 0x06                 ; partition type: FAT16 (< 32 MB)
db 0x08, 0x20, 0x20     ; CHS end: LBA 32767 -> head 8, sector 8, cyl 32
dd 64                   ; LBA start (little-endian)
dd 32704                ; size in sectors (32768 - 64)
times 510 - ($ - $$) db 0
dw 0xAA55

