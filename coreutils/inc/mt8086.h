/*
 * mt8086.h - user-space API for mt8086
 *
 * Mirrors system/defs.inc: syscall numbers (AH to int 0x30), the
 * TCB_ARGS convention, and declarations for the runtime provided by
 * coreutils/lib/ (crt0 + syscalls.s + libc).
 *
 * NOTE: bcc is a K&R C compiler - declarations are old-style, int is
 * 16-bit and pointers are near (offsets within the task segment).
 */
#ifndef MT8086_H
#define MT8086_H

/* ---- syscall numbers (AH to int 0x30) ---- */
#define SYS_EXIT    0       /* AX = status */
#define SYS_SLEEP   4       /* CX = ticks */
#define SYS_YIELD   5
#define SYS_FORK    9       /* parent: AX = child pid; child: AX = 0 */
#define SYS_EXEC    10      /* SI = path offset (caller DS) */
#define SYS_WAITPID 11      /* BX = pid (0 = any), CX = &status */
#define SYS_GETPID  12      /* AX = pid */
#define SYS_GETPPID 13      /* AX = parent pid */
#define SYS_OPEN    14      /* SI = path, CX = mode: 0 read,1 write,2 append,4 create */
#define SYS_READ    15      /* BX = fd, CX = buf offset, DX = len */
#define SYS_FDWRITE 16      /* BX = fd, CX = buf offset, DX = len */
#define SYS_CLOSE   17      /* BX = fd */
#define SYS_LSEEK   18      /* BX = fd, CX = offset */
#define SYS_MKDIR   19      /* SI = path */
#define SYS_CHDIR   20      /* SI = path */
#define SYS_RENAME  21      /* SI = old, CX = new */
#define SYS_DUP     22      /* BX = fd */
#define SYS_TIME    23      /* AX = seconds since boot */
#define SYS_UNAME   24      /* CX = dest offset */
#define SYS_READDIR 25      /* BX = index, CX = buf offset */
#define SYS_BRK     26      /* AX = current pages */
#define SYS_ATA_MASK 27     /* AX = bitmask of present ATA drives */
#define SYS_IOCTL   28      /* BX = fd, CX = data */
#define SYS_UNLINK  29      /* SI = path */
#define SYS_DUP2    30      /* AX = fd, CX = 0: redirect console writes to fd */

/* ---- task constants ---- */
#define TCB_ARGS 0x20       /* process command-line args (NUL string) */
#define FD_CONSOLE 0        /* fd 0 = console */

/* ---- block-device / partition fds (MBR support) ---- */
#define FD_DISK_0      1    /* hda..hdd = fd 1..4  (FD_DISK_0 + device) */
#define FD_PART_0      5    /* hda1..hdd4 = fd 5..20 (FD_PART_0 + n - 1) */
#define FD_PART_SWITCH 21   /* write n (1..16) to select root partition,
                               read to query (0 = whole-disk boot volume) */

#define NULL 0

/* ---- syscall wrappers (coreutils/lib/syscalls.s) ----
 * All return AX as-is (the kernel's 0xFFFF + CF error convention maps
 * directly to C int -1). */
int exit();         /* status in low byte; never returns */
int sleep();        /* CX = ticks */
int yield();
int fork();
int exec();         /* SI = path; never returns on success */
int waitpid();      /* BX = pid, CX = &status */
int getpid();
int getppid();
int open();         /* SI = path, CX = mode */
int read();         /* BX = fd, CX = buf, DX = len */
int write();        /* BX = fd, CX = buf, DX = len */
int close();        /* BX = fd */
int lseek();        /* BX = fd, CX = offset */
int mkdir();        /* SI = path */
int chdir();        /* SI = path */
int rename();       /* SI = old, CX = new */
int dup();          /* BX = fd */
int readdir();      /* BX = index, CX = buf */
int brk();
int time();
int uname();        /* CX = dest */
int ata_mask();     /* -> bitmask of present ATA drives (bit n = drive n) */
int ioctl();        /* BX = fd, CX = data */
int unlink();       /* SI = path */
int dup2();         /* AX = fd, CX = 0 */

/* ---- libc: pull in the standard headers (string/stdlib/stdio/ctype) ---- */
#include <string.h>
#include <stdlib.h>
#include <stdio.h>
#include <ctype.h>

#endif /* MT8086_H */
