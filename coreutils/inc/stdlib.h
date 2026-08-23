/*
 * stdlib.h - small helpers for mt8086 (K&R bcc).
 */
#ifndef STDLIB_H
#define STDLIB_H

#ifndef NULL
#define NULL 0
#endif

int atoi();
int abs();
char *itoa();
char *utoa();

/* ---- heap (alloc.c) ---- */
int brk();
int curbrk();
int sbrk();
char *malloc();
void free();

#endif /* STDLIB_H */
