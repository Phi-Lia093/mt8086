/*
 * stdio.c - minimal stdio for mt8086 (K&R bcc).
 * Console I/O goes through fd 0.  printf supports %c %s %d %u %x %%,
 * up to 8 arguments (bcc has no real varargs).
 */
#include "mt8086.h"

int putchar(c)
int c;
{
    return write(FD_CONSOLE, &c, 1);
}

int puts(s)
char *s;
{
    return write(FD_CONSOLE, s, strlen(s));
}

int getchar()
{
    char c;

    if (read(FD_CONSOLE, &c, 1) != 1)
        return -1;
    return c;
}

/* print u as unsigned decimal; returns the digit count */
static int putnum(u)
unsigned u;
{
    char buf[6];
    int i;
    int n;

    i = 0;
    n = 0;
    do {
        buf[i++] = '0' + (u % 10);
        u = u / 10;
        n++;
    } while (u > 0 && i < 6);
    while (i > 0) {
        i--;
        putchar(buf[i]);
    }
    return n;
}

/* print u as 4 hex digits; returns the digit count */
static int puthex(u)
unsigned u;
{
    int i;
    int c;
    int n;

    n = 0;
    for (i = 12; i >= 0; i -= 4) {
        c = (u >> i) & 0xF;
        if (c < 10)
            putchar('0' + c);
        else
            putchar('A' + c - 10);
        n++;
    }
    return n;
}

int printf(fmt, a1, a2, a3, a4, a5, a6, a7, a8)
char *fmt;
int a1, a2, a3, a4, a5, a6, a7, a8;
{
    int n;

    n = 0;
    while (*fmt) {
        if (*fmt == '%') {
            fmt++;
            switch (*fmt) {
            case 'c':
                putchar(a1);
                n++;
                break;
            case 's':
                n += puts((char *) a1);
                break;
            case 'd':
                if (a1 < 0) {
                    putchar('-');
                    n++;
                    a1 = 0 - a1;
                }
                n += putnum((unsigned) a1);
                break;
            case 'u':
                n += putnum((unsigned) a1);
                break;
            case 'x':
                n += puthex((unsigned) a1);
                break;
            case '%':
                putchar('%');
                n++;
                break;
            default:
                putchar('%');
                putchar(*fmt);
                n += 2;
                break;
            }
            a1 = a2;
            a2 = a3;
            a3 = a4;
            a4 = a5;
            a5 = a6;
            a6 = a7;
            a7 = a8;
            a8 = 0;
            fmt++;
        } else {
            putchar(*fmt);
            n++;
            fmt++;
        }
    }
    return n;
}
