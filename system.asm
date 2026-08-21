org 0x0000
bits 16

sector_count dw system_size

entry:
    jmp start

; put all inc here

start:
    mov ax, cs
    mov ds, ax
    mov es, ax
    mov ss, ax
    mov sp, 0xFFFE
    jmp $

system_size equ ($ - $$)/512 +1
