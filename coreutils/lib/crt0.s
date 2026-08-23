; ============================================================
; mt8086 user-space C runtime entry (crt0) - as86
;
; Kernel entry state (task_spawn / proc_exec):
;   DS = ES = CS = SS = task segment
;   SP = top of the task's window, IF = 1
;
; Responsibilities:
;   1. cld, zero BSS (__edata .. __end; ld86 -d predefines them)
;   2. call ___mkargv() to parse TCB_ARGS into argv[]
;   3. call main(argc, argv)
;   4. on return: SYS_EXIT with the low byte of main's result
;
; bcc emits ".globl ___mkargv" in any main(argc, argv), forcing the
; linker to resolve it - so it is provided here as a real function.
; ============================================================

TCB_ARGS equ 0x20
SYS_BRK  equ 26
MAXARGS  equ 32

.text
extern _main
export start

start:
    cld
    ; ---- zero BSS: [__edata .. __end) ----
    mov ax,*__edata
    mov cx,*__end
    sub cx,ax
    jz .no_bss
    mov di,ax
    xor ax,ax
    push cx
    rep
    stosb
    pop cx
.no_bss:
    ; ---- establish the program break at the end of BSS (SYS_BRK).
    ; malloc/sbrk grow from here up to (window - stack reserve).
    mov bx,*__end
    mov ah,*SYS_BRK
    int 0x30
    ; ---- build argv, then main(argc, argv) ----
    call ___mkargv          ; ax = argc, argv_buf filled
    mov bx,ax
    mov ax,*argv_buf
    push ax                 ; argv (second param, pushed first)
    mov ax,bx
    push ax                 ; argc (first param, pushed last)
    call _main
    add sp,*4
    ; ---- exit(low byte of return): AH = SYS_EXIT = 0 ----
    xor ah,ah
    int 0x30
.exit_loop:
    jmp .exit_loop

; ---- ___mkargv: parse the NUL string at TCB_ARGS into argv_buf.
; Spaces become NULs; argv_buf is NULL-terminated. Returns argc in ax.
export ___mkargv
___mkargv:
    mov si,*TCB_ARGS
    mov di,*argv_buf
    xor bx,bx               ; bx = argc
.outer:
    lodsb
    cmp al,*0x20            ; ' '
    je .outer
    test al,al
    jz .done
    ; token starts at si-1: argv[argc] = si-1
    mov dx,si
    dec dx
    mov word ptr [di],dx
    inc di
    inc di
    inc bx
    cmp bx,*MAXARGS
    jae .done
.tok:
    lodsb
    cmp al,*0x20            ; ' '
    jne .chk
    xor al,al               ; terminate the token at si-1
    mov -1[si],al
    jmp .outer
.chk:
    test al,al
    jnz .tok
.done:
    xor ax,ax
    mov word ptr [di],ax    ; argv[argc] = NULL terminator
    mov ax,bx
    ret

.data
.bss
argv_buf: .blkw (MAXARGS + 1)
