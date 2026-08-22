; ============================================================
; pmm.asm - physical memory manager: 4KB-page bitmap allocator.
; Covers all 160 pages of 0x00000..0x9FFFF (page i = i*0x1000).
; Bitmap = 20 bytes in kernel BSS (pmm_bitmap). Bit set = used.
;   reserved : pages 0x0 .. PMM_KERNEL_PAGES-1 (kernel + low bufs)
;   user     : pages PMM_USER_START .. PMM_USER_END-1 (0x10000..0x9FFFF)
; A run must not cross a 64KB boundary (real-mode segment limit).
; ============================================================

; pmm_init: clear the bitmap, mark kernel/low pages used.
pmm_init:
    push ax
    push cx
    push di
    mov di, pmm_bitmap
    mov cx, PMM_NPAGES / 8
    xor ax, ax
.zero:
    mov [di], al
    inc di
    loop .zero
    mov cx, PMM_KERNEL_PAGES
    xor bx, bx
.mark:
    call pmm_mark_page
    inc bx
    loop .mark
    pop di
    pop cx
    pop ax
    ret

; pmm_mark_page: in bx = page index (set used bit)
pmm_mark_page:
    push ax
    push cx
    push di
    mov ax, bx
    mov cl, 3
    shr ax, cl
    add ax, pmm_bitmap
    mov di, ax
    mov cx, bx
    and cx, 7
    mov al, 1
    shl al, cl
    or [di], al
    pop di
    pop cx
    pop ax
    ret

; pmm_clear_page: in bx = page index (clear used bit)
pmm_clear_page:
    push ax
    push cx
    push di
    mov ax, bx
    mov cl, 3
    shr ax, cl
    add ax, pmm_bitmap
    mov di, ax
    mov cx, bx
    and cx, 7
    mov al, 1
    shl al, cl
    not al
    and [di], al
    pop di
    pop cx
    pop ax
    ret

; pmm_test_page: in bx = page index; out ZF=1 if free
pmm_test_page:
    push ax
    push cx
    push di
    mov ax, bx
    mov cl, 3
    shr ax, cl
    add ax, pmm_bitmap
    mov di, ax
    mov cx, bx
    and cx, 7
    mov al, 1
    shl al, cl
    test [di], al
    pop di
    pop cx
    pop ax
    ret

; pmm_alloc_pages: in ax = n pages (contiguous run)
; out: cf=0, ax = base physical address; cf=1 fail
pmm_alloc_pages:
    push bx
    push cx
    push dx
    push si
    test ax, ax
    jz .fail
    mov si, ax                ; si = n
    mov bx, PMM_USER_START
.outer:
    ; window check: (page & 0xF) + n <= 16
    mov cx, bx
    and cx, 0x0F
    add cx, si
    cmp cx, 0x10
    ja .next_outer
    ; try the run
    mov dx, si
    mov ax, bx
.check:
    mov bx, ax
    call pmm_test_page
    jnz .next_outer           ; busy page -> try next base
    inc ax
    dec dx
    jnz .check
    ; run found: base = (ax - n); save it in cx
    sub ax, si
    mov cx, ax
    mov dx, si
.mark:
    mov bx, ax
    call pmm_mark_page
    inc ax
    dec dx
    jnz .mark
    mov ax, cx
    mov cl, 8
    shl ax, cl                ; return segment = page << 8 (page 0x10 -> seg 0x1000 = 0x10000)
    clc
    jmp .done
.next_outer:
    inc bx
    cmp bx, PMM_USER_END
    jb .outer
.fail:
    stc
.done:
    pop si
    pop dx
    pop cx
    pop bx
    ret

; pmm_free_pages: in ax = segment, cx = n pages
pmm_free_pages:
    push ax
    push bx
    push cx
    push dx
    mov bx, ax
    mov dx, cx
    mov cl, 8
    shr bx, cl                ; page = segment >> 8
.clear:
    call pmm_clear_page
    inc bx
    dec dx
    jnz .clear
    pop dx
    pop cx
    pop bx
    pop ax
    ret

; ---- pmm data ----
pmm_bitmap times PMM_NPAGES/8 db 0
