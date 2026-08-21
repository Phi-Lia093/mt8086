org 0x7C00
bits 16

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

    mov ax, 0x9000
    mov es, ax
    xor bx, bx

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
    mov si, msg_sectors
    call print_string
    mov ax, [sector_count]
    call print_hex
    mov ax, [sector_count]
    cmp ax, 128
    jle .no_truncate
    mov word [sector_count], 128
    mov si, msg_truncated
    call print_string
.no_truncate:
    mov ax, 0x9000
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

    mov si, msg_success
    call print_string
    mov ax, 0x9000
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
    mov ax, bx
    shr ax, 12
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
    shl bx, 4
    loop .hex_loop
    pop dx
    pop cx
    pop bx
    pop ax
    ret

sector_count dw 0
msg_loading db 'Loading system...', 13, 10, 0
msg_sectors db 'Sector count: ', 0
msg_truncated db ' (truncated to 128)', 13, 10, 0
msg_success db 'Loaded successfully!', 13, 10, 'Jumping to 0x90002...', 13, 10, 0
msg_read_error db 'ERROR: Read error!', 13, 10, 0
msg_invalid_count db 'ERROR: Invalid sector count!', 13, 10, 0

times 510 - ($ - $$) db 0
dw 0xAA55
