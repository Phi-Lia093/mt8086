; ============================================================
; mt8086 user-space syscall wrappers - as86
;
; C call  -> int 0x30 gate.  Kernel ABI:
;   AH = syscall number, args in SI/CX/BX/DX, AX = return value.
;   Error = AX 0xFFFF + CF  (matches C int -1, wrappers ignore CF).
;
; bcc calling convention: si/di/bp are callee-saved.  The int 0x30
; handler itself preserves every register (it saves/restores a full
; frame), so wrappers only need to preserve si when they load an
; argument into it.
; ============================================================

SYS_EXIT     equ 0
SYS_SLEEP    equ 4
SYS_YIELD    equ 5
SYS_FORK     equ 9
SYS_EXEC     equ 10
SYS_WAITPID  equ 11
SYS_GETPID   equ 12
SYS_GETPPID  equ 13
SYS_OPEN     equ 14
SYS_READ     equ 15
SYS_FDWRITE  equ 16
SYS_CLOSE    equ 17
SYS_LSEEK    equ 18
SYS_MKDIR    equ 19
SYS_CHDIR    equ 20
SYS_RENAME   equ 21
SYS_DUP      equ 22
SYS_TIME     equ 23
SYS_UNAME    equ 24
SYS_READDIR  equ 25
SYS_BRK      equ 26
SYS_ATA_MASK equ 27
SYS_IOCTL    equ 28
SYS_UNLINK   equ 29
SYS_DUP2     equ 30

.text

; void exit(status)         [AH must be 0 = SYS_EXIT, status in AL]
export _exit
_exit:
    push bp
    mov bp,sp
    mov al,4[bp]
    xor ah,ah
    int 0x30
    pop bp
    ret

; void sleep(ticks)
export _sleep
_sleep:
    push bp
    mov bp,sp
    mov cx,4[bp]
    mov ah,*SYS_SLEEP
    int 0x30
    pop bp
    ret

; void yield()
export _yield
_yield:
    push bp
    mov bp,sp
    mov ah,*SYS_YIELD
    int 0x30
    pop bp
    ret

; int fork()                parent: AX = child pid; child: AX = 0
export _fork
_fork:
    push bp
    mov bp,sp
    mov ah,*SYS_FORK
    int 0x30
    pop bp
    ret

; int exec(path)            never returns on success
export _exec
_exec:
    push bp
    mov bp,sp
    push si
    mov si,4[bp]
    mov ah,*SYS_EXEC
    int 0x30
    pop si
    pop bp
    ret

; int waitpid(pid, statusp)  BX = pid (0 = any), CX = &status (0 = none)
export _waitpid
_waitpid:
    push bp
    mov bp,sp
    mov bx,4[bp]
    mov cx,6[bp]
    mov ah,*SYS_WAITPID
    int 0x30
    pop bp
    ret

; int getpid()
export _getpid
_getpid:
    push bp
    mov bp,sp
    mov ah,*SYS_GETPID
    int 0x30
    pop bp
    ret

; int getppid()
export _getppid
_getppid:
    push bp
    mov bp,sp
    mov ah,*SYS_GETPPID
    int 0x30
    pop bp
    ret

; int open(path, mode)      SI = path, CX = mode (0 read,1 write,2 append,4 create)
export _open
_open:
    push bp
    mov bp,sp
    push si
    mov si,4[bp]
    mov cx,6[bp]
    mov ah,*SYS_OPEN
    int 0x30
    pop si
    pop bp
    ret

; int read(fd, buf, len)
export _read
_read:
    push bp
    mov bp,sp
    mov bx,4[bp]
    mov cx,6[bp]
    mov dx,8[bp]
    mov ah,*SYS_READ
    int 0x30
    pop bp
    ret

; int write(fd, buf, len)
export _write
_write:
    push bp
    mov bp,sp
    mov bx,4[bp]
    mov cx,6[bp]
    mov dx,8[bp]
    mov ah,*SYS_FDWRITE
    int 0x30
    pop bp
    ret

; int close(fd)
export _close
_close:
    push bp
    mov bp,sp
    mov bx,4[bp]
    mov ah,*SYS_CLOSE
    int 0x30
    pop bp
    ret

; int lseek(fd, offset)
export _lseek
_lseek:
    push bp
    mov bp,sp
    mov bx,4[bp]
    mov cx,6[bp]
    mov ah,*SYS_LSEEK
    int 0x30
    pop bp
    ret

; int mkdir(path)
export _mkdir
_mkdir:
    push bp
    mov bp,sp
    push si
    mov si,4[bp]
    mov ah,*SYS_MKDIR
    int 0x30
    pop si
    pop bp
    ret

; int chdir(path)
export _chdir
_chdir:
    push bp
    mov bp,sp
    push si
    mov si,4[bp]
    mov ah,*SYS_CHDIR
    int 0x30
    pop si
    pop bp
    ret

; int rename(old, new)
export _rename
_rename:
    push bp
    mov bp,sp
    push si
    mov si,4[bp]
    mov cx,6[bp]
    mov ah,*SYS_RENAME
    int 0x30
    pop si
    pop bp
    ret

; int dup(fd)
export _dup
_dup:
    push bp
    mov bp,sp
    mov bx,4[bp]
    mov ah,*SYS_DUP
    int 0x30
    pop bp
    ret

; int time()                seconds since boot
export _time
_time:
    push bp
    mov bp,sp
    mov ah,*SYS_TIME
    int 0x30
    pop bp
    ret

; int uname(buf)
export _uname
_uname:
    push bp
    mov bp,sp
    mov cx,4[bp]
    mov ah,*SYS_UNAME
    int 0x30
    pop bp
    ret

; int readdir(index, buf)
export _readdir
_readdir:
    push bp
    mov bp,sp
    mov bx,4[bp]
    mov cx,6[bp]
    mov ah,*SYS_READDIR
    int 0x30
    pop bp
    ret

; int brk(new)   -> 0 ok, -1 error. new = new program break offset.
export _brk
_brk:
    push bp
    mov bp,sp
    mov bx,4[bp]
    mov ah,*SYS_BRK
    int 0x30
    jc .err
    xor ax,ax
    pop bp
    ret
.err:
    mov ax,*0xFFFF
    pop bp
    ret

; int curbrk()   -> current program break offset.
export _curbrk
_curbrk:
    mov bx,*0xFFFF
    mov ah,*SYS_BRK
    int 0x30
    ret

; int unlink(path)  SI = path offset. 0 ok, -1 error.
export _unlink
_unlink:
    push bp
    mov bp,sp
    push si
    mov si,4[bp]
    mov ah,*SYS_UNLINK
    int 0x30
    pop si
    pop bp
    ret

; int dup2(fd, 0)  redirect console writes to the open file fd.
; Returns 0 ok, -1 error. (fd in BX, target in CX.)
export _dup2
_dup2:
    push bp
    mov bp,sp
    mov bx,4[bp]
    mov cx,6[bp]
    mov ah,*SYS_DUP2
    int 0x30
    pop bp
    ret

; int ata_mask()  -> bitmask of present ATA drives (bit n = drive n)
export _ata_mask
_ata_mask:
    mov ah,*SYS_ATA_MASK
    int 0x30
    ret

; int ioctl(fd, data)
export _ioctl
_ioctl:
    push bp
    mov bp,sp
    mov bx,4[bp]
    mov cx,6[bp]
    mov ah,*SYS_IOCTL
    int 0x30
    pop bp
    ret
