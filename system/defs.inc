; ============================================================
; mt8086 common definitions
; ============================================================

; ---- kernel load / boot protocol ----
KERNEL_SEG   equ 0x0100          ; kernel image loaded here (physical 0x1000)
MAX_SECTORS  equ 54              ; bootloader load cap (27KB: 0x1000..0x7C00)

; ---- physical memory manager (4KB pages over 0x00000..0x9FFFF) ----
PAGE_SIZE        equ 0x1000
PMM_NPAGES       equ 160         ; 0x00000..0x9FFFF / 4KB
PMM_KERNEL_PAGES equ 0x10        ; pages 0x0..0xF reserved (kernel + low bufs)
PMM_USER_START   equ 0x10        ; first user page (physical 0x10000)
PMM_USER_END     equ 0xA0        ; one past last user page (0x9F000+0x1000)

; ---- PIC 8259 ----
PIC1_CMD     equ 0x20
PIC1_DATA    equ 0x21
PIC2_CMD     equ 0xA0
PIC2_DATA    equ 0xA1
PIC_EOI      equ 0x20

; ---- PIT 8254 ----
PIT_CH0      equ 0x40
PIT_CMD      equ 0x43
PIT_FREQ     equ 1193182
PIT_RATE_HZ  equ 100             ; scheduler/tick rate

; ---- VGA text mode 3 (80x25) ----
VGA_SEG      equ 0xB800
VGA_COLS     equ 80
VGA_ROWS     equ 25
VGA_CRTC     equ 0x3D4

; ---- IVT vectors (after PIC remap) ----
INT_PIT      equ 0x20            ; IRQ0 -> PIT tick
INT_KBD      equ 0x21            ; IRQ1 -> keyboard (milestone 3)
INT_SYSCALL  equ 0x30            ; software syscall gate

; ---- ATA/IDE (raw PIO, LBA28) ----
ATA_PRI      equ 0x1F0
ATA_SEC      equ 0x170
ATA_CMD_READ equ 0x20
ATA_CMD_WRITE equ 0x30
ATA_CMD_IDENT equ 0xEC

; ---- floppy FDC 82077AA + 8237 DMA channel 2 ----
FDC_DOR      equ 0x3F2
FDC_MSR      equ 0x3F4
FDC_DATA     equ 0x3F5
FDC_DIR      equ 0x3F7
DMA_PAGE2    equ 0x81
DMA_ADDR2    equ 0x04
DMA_CNT2     equ 0x05
DMA_MODE     equ 0x0B
DMA_CFF      equ 0x0C
DMA_MASK     equ 0x0A
DMA_BUF_SEG  equ 0x0A00        ; DMA-safe buffer at physical 0xA000 (page 0xA)

; ---- FAT ----
FAT_DEV_ATA0 equ 0            ; primary master
FAT_DEV_ATA1 equ 1            ; primary slave
FAT_DEV_ATA2 equ 2            ; secondary master
FAT_DEV_ATA3 equ 3            ; secondary slave
FAT_DEV_FDD  equ 4            ; floppy drive A:

; ---- MBR / partition support ----
; 4 IDE drives (0-3 = hda..hdd); each may carry a classic MBR with
; 4 primary partitions. Global partition number n = drive*4 + slot:
;   hda1..hda4 = 1..4   hdb1..hdb4 = 5..8
;   hdc1..hdc4 = 9..12  hdd1..hdd4 = 13..16
N_IDE        equ 4
MBR_NPARTS   equ 4
MAX_PART_N   equ 16
MBR_SIG      equ 0xAA55
MBR_PT_OFF   equ 0x1BE
; kernel partition-table entry layout (8 bytes each)
PART_START   equ 0            ; dw LBA[15:0]
PART_START_HI equ 2           ; db LBA[23:16]
PART_TYPE    equ 3            ; db partition type (0 = empty)
PART_BOOT    equ 4            ; db boot flag (0x80 = bootable)
; device fds
FD_DISK_0    equ 1            ; hda..hdd = fd 1..4 (FD_DISK_0 + device)
FD_PART_0    equ 5            ; hda1..hdd4 = fd 5..20 (FD_PART_0 + part_n - 1)
PART_LAST_FD equ 20
FD_PART_SWITCH equ 21         ; write n (1..16) to select root partition;
                              ; read to get the current root partition

; The kernel reserves all of 0x00000..0x0FFFF (16 pages) for itself
; and future kmods. User space starts at 0x10000 (PMM_USER_START).
; Each task owns a contiguous page run inside one 64KB window:
;   seg:0x000   TCB (0x100 bytes) + fd table    [kernel uses task's own memory]
;   seg:0x100   .COM entry (TASK_ENTRY)
;   seg:0x100+  code + data
;   top-24      fake context-switch frame; stack grows down from top
; The kernel keeps ONLY: task_list[] (TCB segments), cur_task, next_pid.
N_TASKS    equ 16          ; max concurrent tasks
TASK_ENTRY equ 0x0100      ; .COM entry offset (TCB occupies 0x000..0x0FF)
TCB_SIZE   equ 0x0100      ; TCB + fd table fit in the task's first 256 bytes

; TCB field offsets (task segment : +offset)
TCB_STATE  equ 0x00        ; db 0 free, 1 ready, 2 sleep, 3 zombie, 4 kbd, 5 wait
TCB_SS     equ 0x02        ; dw saved stack segment
TCB_SP     equ 0x04        ; dw saved stack pointer
TCB_WAKE   equ 0x06        ; dw wake tick
TCB_SEG    equ 0x08        ; dw task segment
TCB_PID    equ 0x0A        ; dw
TCB_PPID   equ 0x0C        ; dw parent pid
TCB_STATUS equ 0x0E        ; dw exit status
TCB_CWD    equ 0x10        ; dw current dir cluster (0 = root)
TCB_PAGES  equ 0x12        ; dw pages in this task's run
TCB_WAIT   equ 0x14        ; dw pid being waited for (0 = any child)
TCB_RDSEG  equ 0x16        ; dw pending console-read buffer segment
TCB_RDBCK  equ 0x18        ; dw pending console-read buffer offset
TCB_BRK    equ 0x1A        ; dw program break (heap end offset in task seg)
TCB_OUT    equ 0x1C        ; dw console-write redirect file fd (0 = console)
TCB_ARGS   equ 0x20        ; process command-line args (NUL string, survives exec)

; heap: brk may grow up to (window bytes - stack reserve)
BRK_STACK_RESERVE equ 0x800

; ---- open-file table (kernel-global; fds 0-255 = devices, 256+ = files) ----
; fds 0..255 are system "device files" (0 = console). No table entries.
; fds 256+ are open files: fd = 256 + index into the kernel fdtab.
; Each entry is 16 bytes:
N_OFILES   equ 32
FD_BASE    equ 256
FD_OWNER   equ 0            ; dw owner pid (0 = free / kernel context)
FD_TYPE    equ 2            ; db 0 free, 1 file
FD_MODE    equ 3            ; db
FD_FIRST   equ 4            ; dw first cluster
FD_CUR     equ 6            ; dw current cluster
FD_POS     equ 8            ; dw file offset
FD_SIZE    equ 10           ; dw file size
FD_DIRLBA  equ 12           ; dw dir sector LBA (for size updates)
FD_DIROFF  equ 14           ; dw dir entry offset

; TCB states
TCB_STATE_KBD  equ 4           ; blocked waiting for a keyboard key
TCB_STATE_WAIT equ 5           ; blocked in waitpid

; ---- keyboard (8042 / PS/2) ----
KBD_DATA     equ 0x60
KBD_STATUS   equ 0x64
KBD_BUF_LEN  equ 64           ; ring buffer size

; ---- syscall numbers (AH) ----
; fds 0-255 are system "device files" (0 = console). Custom fds start at 256.
; All text I/O goes through SYS_READ / SYS_FDWRITE / SYS_IOCTL on those fds.
; (putc/puts/goto_xy/getc/clear_row/get_tick were removed: use fd 0 + ioctl.)
SYS_EXIT       equ 0             ; AX = status
SYS_SLEEP      equ 4             ; CX = ticks (blocking)
SYS_YIELD      equ 5             ; cooperative yield

; ---- process-control syscalls (M4c) ----
SYS_FORK       equ 9             ; no args. parent: AX=child pid; child: AX=0
SYS_EXEC       equ 10            ; SI = path offset (caller DS). never returns ok
SYS_WAITPID    equ 11            ; BX=pid (0=any), CX=&status (0=none) -> AX=child pid
SYS_GETPID     equ 12            ; AX = pid
SYS_GETPPID    equ 13            ; AX = parent pid
SYS_TIME       equ 23            ; AX = seconds since boot (tick/100)
SYS_UNAME      equ 24            ; CX = dest offset (caller DS); writes "mt8086 vX.Y\0"
; ---- fd layer syscalls ----
SYS_OPEN       equ 14            ; SI=path offset (caller DS), CX=mode:
                                 ;   0 read, 1 write/truncate, 2 append, 4 create
                                 ;   -> AX = fd (256+), 0xFFFF+CF error
SYS_READ       equ 15            ; BX=fd, CX=buf offset, DX=len -> AX = bytes read (console: 1)
SYS_FDWRITE    equ 16            ; BX=fd, CX=buf offset, DX=len -> AX = bytes written
SYS_CLOSE      equ 17            ; BX=fd -> AX = 0
SYS_LSEEK      equ 18            ; BX=fd, CX=offset -> AX = new position
SYS_MKDIR      equ 19            ; SI=path offset (caller DS) -> AX=0 ok, 0xFFFF+CF
SYS_CHDIR      equ 20            ; SI=path offset (caller DS) -> AX=0 ok, 0xFFFF+CF
SYS_RENAME     equ 21            ; SI=old path, CX=new name (caller DS) -> AX=0 ok
SYS_DUP        equ 22            ; BX=fd -> AX = new fd
SYS_READDIR    equ 25            ; BX=index, CX=buf offset (caller DS) -> AX=0 ok/1 end/0xFFFF err
SYS_BRK        equ 26            ; no args -> AX = current pages (brk foundation)
SYS_ATA_MASK   equ 27            ; no args -> AX = bitmask of present ATA drives
SYS_IOCTL      equ 28            ; BX=fd, CX=data. console: 0 = clear screen
SYS_UNLINK     equ 29            ; SI=path offset (caller DS) -> AX=0 ok, 0xFFFF+CF
                                 ; removes a file or (recursively) a directory
SYS_DUP2       equ 30            ; AX=fd, CX=0 -> redirect console writes to fd
