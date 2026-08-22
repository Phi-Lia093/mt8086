; ============================================================
; rt.s - bcc compiler-runtime helpers (as86)
;
; bcc's 8086 backend routes a few arithmetic operations through
; calls to these helpers instead of emitting them inline.  Only the
; ones actually emitted for int/unsigned code are provided here:
;   idiv_u  : ax = (unsigned)ax / (unsigned)bx
;   imodu   : ax = (unsigned)ax % (unsigned)bx
;   imod    : ax = ax % bx               (signed, C semantics)
;   idiv_   : ax = ax / bx               (signed)
; (int mul, shifts and signed div are emitted natively by bcc.)
;
; All only clobber ax/bx/cx/dx, which are caller-saved in bcc.
; ============================================================

.text

; unsigned divide: ax = ax / bx
export idiv_u
idiv_u:
    xor dx,dx
    div bx
    ret

; unsigned modulo: ax = ax % bx
export imodu
imodu:
    xor dx,dx
    div bx
    mov ax,dx
    ret

; signed modulo: ax = ax % bx (remainder takes the dividend's sign)
export imod
imod:
    cwd
    idiv bx
    mov ax,dx
    ret

; signed divide: ax = ax / bx
export idiv_
idiv_:
    cwd
    idiv bx
    ret
