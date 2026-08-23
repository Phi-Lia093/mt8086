/*
 * stdio.c - console I/O for mt8086 (K&R bcc).
 *
 * printf/sprintf support %c %s %d %u %x %o %%, up to 8 arguments after
 * the format string (bcc has no real varargs - extra args are simply
 * not pushed by the caller and never read).
 *
 * The formatter core (vfmt) writes either to the console (out == 0)
 * or into a caller buffer; *pp tracks the buffer position.
 */
#include <mt8086.h>

/* emit one byte: console, or *pp if a buffer sink is active */
static void emit(pp, c)
char **pp;
int c;
{
    if (*pp) {
        **pp = c;
        (*pp)++;
    } else {
        putchar(c);
    }
}

static void emit_str(pp, s)
char **pp;
char *s;
{
    while (*s)
        emit(pp, *s++);
}

static char dig(u, upper)
unsigned u;
int upper;
{
    u %= 16;
    if (u < 10)
        return '0' + u;
    return (upper ? 'A' : 'a') + (u - 10);
}

/* emit u in the given base; returns the number of digits */
static int emit_num(pp, u, base, upper)
char **pp;
unsigned u;
int base;
int upper;
{
    char d[8];
    int i;
    int cnt;

    i = 0;
    do {
        if (base == 16)
            d[i++] = dig(u, upper);
        else
            d[i++] = '0' + (u % base);
        u = u / base;
    } while (u > 0 && i < 8);
    cnt = i;
    while (i > 0)
        emit(pp, d[--i]);
    return cnt;
}

/* emit u as fixed 4 hex digits; returns 4 */
static int emit_hex4(pp, u)
char **pp;
unsigned u;
{
    int i;
    int c;

    for (i = 12; i >= 0; i -= 4) {
        c = (u >> i) & 0xF;
        emit(pp, c < 10 ? '0' + c : 'A' + c - 10);
    }
    return 4;
}

static int vfmt(out, fmt, a1, a2, a3, a4, a5, a6, a7, a8)
char *out;
char *fmt;
int a1, a2, a3, a4, a5, a6, a7, a8;
{
    char *p;
    int n;
    int v;

    p = out;
    n = 0;
    while (*fmt) {
        if (*fmt == '%') {
            fmt++;
            v = a1;
            switch (*fmt) {
            case 'c':
                emit(&p, v);
                n++;
                break;
            case 's':
                emit_str(&p, (char *) v);
                n += strlen((char *) v);
                break;
            case 'd':
                if (v < 0) {
                    emit(&p, '-');
                    n++;
                    v = 0 - v;
                }
                n += emit_num(&p, (unsigned) v, 10, 0);
                break;
            case 'u':
                n += emit_num(&p, (unsigned) v, 10, 0);
                break;
            case 'x':
                n += emit_hex4(&p, (unsigned) v);
                break;
            case 'o':
                n += emit_num(&p, (unsigned) v, 8, 0);
                break;
            case '%':
                emit(&p, '%');
                n++;
                break;
            default:
                emit(&p, '%');
                emit(&p, *fmt);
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
            emit(&p, *fmt);
            n++;
            fmt++;
        }
    }
    if (out)
        *p = 0;
    return n;
}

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

int printf(fmt, a1, a2, a3, a4, a5, a6, a7, a8)
char *fmt;
int a1, a2, a3, a4, a5, a6, a7, a8;
{
    return vfmt(0, fmt, a1, a2, a3, a4, a5, a6, a7, a8);
}

int sprintf(buf, fmt, a1, a2, a3, a4, a5, a6, a7, a8)
char *buf;
char *fmt;
int a1, a2, a3, a4, a5, a6, a7, a8;
{
    return vfmt(buf, fmt, a1, a2, a3, a4, a5, a6, a7, a8);
}
