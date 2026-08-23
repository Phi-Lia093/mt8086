/*
 * stdio.h - console I/O for mt8086 (K&R bcc).
 * All text I/O goes through fd 0 (the console).
 */
#ifndef STDIO_H
#define STDIO_H

#ifndef NULL
#define NULL 0
#endif

#define EOF (-1)

int putchar();      /* int c -> console */
int puts();         /* NUL string -> console, no trailing newline */
int printf();       /* %c %s %d %u %x %o %% - up to 8 args after fmt */
int sprintf();      /* same, into a caller buffer */
int getchar();      /* blocking console read of one byte */

#endif /* STDIO_H */
