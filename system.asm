; ============================================================
; mt8086 kernel - milestone 1
; Loaded by bootsect at 0x1000:0x0000.
; First word = sector count (boot protocol, read by bootsect).
; Runtime is BIOS-free: BDA is snapshotted once, then we own
; the hardware directly.
; ============================================================
org 0x0000
bits 16

sector_count dw system_size

entry:
    jmp kernel_start

%include "defs.inc"
%include "pmm.asm"
%include "pic.asm"
%include "pit.asm"
%include "vga.asm"
%include "syscall.asm"
%include "sched.asm"
%include "kbd.asm"
%include "disk.asm"
%include "floppy.asm"
%include "fat16.asm"

; ============================================================
kernel_start:
    cli
    mov ax, KERNEL_SEG
    mov ds, ax
    mov es, ax
    mov ss, ax
    mov sp, stack_top

    call bda_snapshot
    call pmm_init
    call pic_init
    call ivt_install_all
    call pit_init
    call vga_init
    call kbd_init

    ; unmask IRQ0 (PIT) and IRQ1 (keyboard); everything else stays masked
    mov al, 0xFC
    out PIC1_DATA, al
    mov al, 0xFF
    out PIC2_DATA, al

    ; boot banner
    mov si, msg_banner
    call vga_puts
    mov si, msg_mem
    call vga_puts
    mov ax, [bda_memsz]
    call vga_putdec16
    mov si, msg_equip
    call vga_puts
    mov ax, [bda_equip]
    call vga_puthex16
    mov si, msg_crlf
    call vga_puts

    ; --- pmm self-test (M4a) ---
    mov si, msg_pmm_free
    call vga_puts
    mov ax, PMM_USER_END
    sub ax, PMM_USER_START
    call vga_putdec16
    mov si, msg_crlf
    call vga_puts

    ; alloc 1 page -> seg 0x1000 (0x10000)
    mov ax, 1
    call pmm_alloc_pages
    jc .pmm_fail
    mov [pmm_tmp], ax
    mov si, msg_pmm_a1
    call vga_puts
    mov ax, [pmm_tmp]
    call vga_puthex16
    mov si, msg_crlf
    call vga_puts
    mov ax, [pmm_tmp]
    mov cx, 1
    call pmm_free_pages

    ; 16 pages fill the 0x10000-0x1FFFF window; the next 1-page
    ; allocation must skip to the next window (0x20000).
    mov ax, 16
    call pmm_alloc_pages
    jc .pmm_fail
    mov [pmm_tmp], ax
    mov si, msg_pmm_a16
    call vga_puts
    mov ax, [pmm_tmp]
    call vga_puthex16
    mov si, msg_crlf
    call vga_puts

    mov ax, 1
    call pmm_alloc_pages
    jc .pmm_fail
    push ax
    mov si, msg_pmm_a1b
    call vga_puts
    pop ax
    call vga_puthex16
    mov si, msg_crlf
    call vga_puts
    mov cx, 1
    call pmm_free_pages

    mov ax, [pmm_tmp]
    mov cx, 16
    call pmm_free_pages
    jmp .pmm_done
.pmm_fail:
    mov si, msg_pmm_fail
    call vga_puts
.pmm_done:

    ; --- disk / floppy / FAT16 bring-up ---
    ; NOTE: FDC init is deliberately deferred until AFTER all ATA/FAT
    ; work. In QEMU's isapc a DOR reset of the FDC makes the next ATA
    ; READ return ABRT (QEMU quirk); real hardware is order-independent.
    call ata_init
    call ata_print

    call fat_mount_first
    jc .no_fs
    call fat_print_info
    call fat_list_root

    ; read HELLO.TXT and print a short excerpt (full 7-cluster chain is read)
    mov si, name_hello
    call fat_pack_name
    mov si, fat_name_buf
    mov di, demo_file_buf
    call fat_read_file
    jc .no_file
    mov si, msg_hello_head
    call vga_puts
    mov si, demo_file_buf
    mov cx, 78                 ; first 3 lines of the dump
    call vga_write_cx
    mov si, msg_hello_more
    call vga_puts
    jmp .fdc_test
.no_file:
    mov si, msg_no_file
    call vga_puts
    jmp .fdc_test
.no_fs:
    mov si, msg_no_fs
    call vga_puts
.fdc_test:
    call fdc_ensure
    ; raw FDC read test of floppy LBA 0
    xor ax, ax
    mov di, floppy_buf
    call fdc_read_lba
    jc .fdc_fail
    mov si, msg_fdc_ok
    call vga_puts
    ; validate BPB signature of the floppy
    cmp word [floppy_buf+510], 0xAA55
    jne .fdc_fail
    mov si, msg_fdc_bpb
    call vga_puts
    jmp .fdc_done
.fdc_fail:
    mov si, msg_fdc_fail
    call vga_puts
.fdc_done:
    mov si, msg_crlf
    call vga_puts

    ; --- give the task rows a clean slate (tasks own rows 12, 13, 15) ---
    mov al, 12
    call vga_clear_row
    mov al, 13
    call vga_clear_row
    mov al, 15
    call vga_clear_row

    ; --- load user tasks from the FAT volume and spawn them ---
    mov si, name_task1
    call task_load_com
    jc .no_task1
    mov ax, bx
    call task_spawn
    jc .no_task1
    push ax                     ; save PID (ax holds the row number below)
    mov ax, 16                  ; PID banner lives at row 16 (task rows are 12/13/15)
    mov [vga_row], ax
    mov word [vga_col], 0
    mov si, msg_task1_ok
    call vga_puts
    pop ax
    call vga_putdec16           ; print the PID
    jmp .spawn1_done
.no_task1:
    mov si, msg_no_task1
    call vga_puts
.spawn1_done:

    mov si, name_task2
    call task_load_com
    jc .no_task2
    mov ax, bx
    call task_spawn
    jc .no_task2
    push ax                     ; save PID
    mov ax, 17                  ; PID banner for TASK2 at row 17
    mov [vga_row], ax
    mov word [vga_col], 0
    mov si, msg_task2_ok
    call vga_puts
    pop ax
    call vga_putdec16           ; print the PID
    jmp .spawn2_done
.no_task2:
    mov si, msg_no_task2
    call vga_puts
.spawn2_done:

    ; TASK3.COM - keyboard echo (rows 19/20)
    mov al, 19
    call vga_clear_row
    mov al, 20
    call vga_clear_row

    mov si, name_task3
    call task_load_com
    jc .no_task3
    mov ax, bx
    call task_spawn
    jc .no_task3
    push ax
    mov ax, 18                  ; PID banner for TASK3 at row 18
    mov [vga_row], ax
    mov word [vga_col], 0
    mov si, msg_task3_ok
    call vga_puts
    pop ax
    call vga_putdec16
    jmp .spawn3_done
.no_task3:
    mov si, msg_no_task3
    call vga_puts
.spawn3_done:

    sti

main_loop:
    ; pace the idle loop, then show the tick, then yield to tasks
    mov ah, SYS_SLEEP
    mov cx, 20
    int 0x30

    mov ah, SYS_GET_TICK
    int 0x30
    push ax
    mov ax, VGA_ROWS - 1
    mov [vga_row], ax
    mov word [vga_col], 0
    mov si, msg_tick
    call vga_puts
    pop ax
    call vga_puthex16

    mov ah, SYS_YIELD
    int 0x30
    jmp main_loop

; ------------------------------------------------------------
; bda_snapshot: read hardware info from the BIOS data area
; before we repurpose that memory.
bda_snapshot:
    push ax
    push es
    mov ax, 0x0040
    mov es, ax
    mov ax, [es:0x10]         ; equipment list
    mov [bda_equip], ax
    mov ax, [es:0x13]         ; conventional memory size in KB
    mov [bda_memsz], ax
    pop es
    pop ax
    ret

; ------------------------------------------------------------
ivt_install_all:
    push ax
    push cx
    push dx
    ; dummy handlers for the whole remapped PIC range 0x20..0x2F
    mov al, INT_PIT
.loop:
    mov dx, dummy_isr
    mov cx, KERNEL_SEG
    call ivt_set
    inc al
    cmp al, 0x30
    jb .loop
    ; real handlers
    mov al, INT_PIT
    mov dx, pit_isr
    mov cx, KERNEL_SEG
    call ivt_set
    mov al, INT_KBD
    mov dx, kbd_isr
    mov cx, KERNEL_SEG
    call ivt_set
    mov al, INT_SYSCALL
    mov dx, syscall_isr
    mov cx, KERNEL_SEG
    call ivt_set
    pop dx
    pop cx
    pop ax
    ret

; ivt_set: install al=vector, dx=offset, cx=segment
ivt_set:
    push ax
    push bx
    push es
    mov bl, al
    xor bh, bh
    shl bx, 1
    shl bx, 1
    xor ax, ax
    mov es, ax
    mov [es:bx], dx
    mov [es:bx+2], cx
    pop es
    pop bx
    pop ax
    ret

; dummy_isr: catch unexpected PIC IRQs, just EOI
dummy_isr:
    push ax
    mov al, PIC_EOI
    out PIC1_CMD, al
    pop ax
    iret

; ------------------------------------------------------------
; ata_print: "ATA: P.M S.M ..." from ata_drive_mask bits
ata_print:
    push ax
    push si
    mov si, msg_ata
    call vga_puts
    test byte [ata_drive_mask], 1
    jz .ps
    mov si, msg_pm
    call vga_puts
.ps:
    test byte [ata_drive_mask], 2
    jz .sm
    mov si, msg_ps
    call vga_puts
.sm:
    test byte [ata_drive_mask], 4
    jz .ss
    mov si, msg_sm
    call vga_puts
.ss:
    test byte [ata_drive_mask], 8
    jz .done
    mov si, msg_ss
    call vga_puts
.done:
    pop si
    pop ax
    ret

; fat_print_info: "FAT16 32768 sectors 32481 clusters"
fat_print_info:
    push ax
    push si
    cmp byte [fat_is12], 0
    je .f16
    mov si, msg_fat12
    call vga_puts
    jmp .nums
.f16:
    mov si, msg_fat16
    call vga_puts
.nums:
    mov al, ' '
    call vga_putc
    mov ax, [fat_totalsec]
    call vga_putdec16
    mov si, msg_secs
    call vga_puts
    mov ax, [fat_clusters]
    call vga_putdec16
    mov si, msg_clust
    call vga_puts
    mov si, msg_crlf
    call vga_puts
    pop si
    pop ax
    ret

; ===================== kernel data =====================
tick_count   dw 0
bda_equip    dw 0
bda_memsz    dw 0
vga_row      dw 0
vga_col      dw 0
vga_attr     db 0x07
pmm_tmp      dw 0

msg_banner   db 'mt8086 M4 raw kernel', 13, 10, 0
msg_pmm_free db 'pmm: pages free = ', 0
msg_pmm_a1   db '  alloc 1 -> ', 0
msg_pmm_a16  db '  alloc 16 -> ', 0
msg_pmm_a1b  db '  alloc 1 after 16 -> ', 0
msg_pmm_fail db '  pmm test FAILED', 13, 10, 0
msg_mem      db 'BDA mem: ', 0
msg_equip    db 'K  equip: ', 0
msg_tick     db 'Tick: ', 0
msg_crlf     db 13, 10, 0

msg_ata      db 'ATA: ', 0
msg_pm       db 'P.M ', 0
msg_ps       db 'P.S ', 0
msg_sm       db 'S.M ', 0
msg_ss       db 'S.S ', 0
msg_fat12    db 'FAT12', 0
msg_fat16    db 'FAT16', 0
msg_secs     db ' sectors, ', 0
msg_clust    db ' clusters', 13, 10, 0
msg_no_fs    db 'No FAT volume found', 13, 10, 0
msg_no_file  db 'HELLO.TXT not found', 13, 10, 0
msg_hello_head db '--- HELLO.TXT ---', 13, 10, 0
msg_hello_more db '... (3480 bytes, 7 clusters)', 13, 10, 0
msg_fdc_ok   db 'FDC: A: LBA0 read ok', 0
msg_fdc_bpb  db ' (BPB 55AA)', 0
msg_fdc_fail db 'FDC: A: read failed', 0

name_hello   db 'HELLO.TXT', 0
name_task1   db 'TASK1.COM', 0
name_task2   db 'TASK2.COM', 0
name_task3   db 'TASK3.COM', 0

msg_task1_ok db 'TASK1.COM -> PID ', 0
msg_task2_ok db 'TASK2.COM -> PID ', 0
msg_task3_ok db 'TASK3.COM -> PID ', 0
msg_no_task1 db 'TASK1.COM load failed', 13, 10, 0
msg_no_task2 db 'TASK2.COM load failed', 13, 10, 0
msg_no_task3 db 'TASK3.COM load failed', 13, 10, 0

demo_file_buf times 4096 db 0
floppy_buf   times 512 db 0

align 4
kernel_stack:
    times 1024 db 0
stack_top:

system_size equ ($-$$)/512 + 1
%if system_size > MAX_SECTORS
  %error "Kernel exceeds MAX_SECTORS - too big to load"
%endif
%if ($-$$) > (0x7C00 - (KERNEL_SEG * 16))
  %error "Kernel image collides with boot sector at 0x7C00"
%endif
