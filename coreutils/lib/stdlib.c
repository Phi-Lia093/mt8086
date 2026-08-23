/*
 * stdlib.c - small helpers for mt8086 (K&R bcc).
 */
#include <mt8086.h>

int atoi(s)
char *s;
{
    int n;
    int neg;

    n = 0;
    neg = 0;
    while (*s == ' ' || *s == '\t')
        s++;
    if (*s == '-') {
        neg = 1;
        s++;
    } else if (*s == '+') {
        s++;
    }
    while (*s >= '0' && *s <= '9') {
        n = n * 10 + (*s - '0');
        s++;
    }
    if (neg)
        n = -n;
    return n;
}

int abs(n)
int n;
{
    return n < 0 ? -n : n;
}

/* utoa: unsigned value -> decimal string at buf (NUL-terminated) */
char *utoa(u, buf)
unsigned u;
char *buf;
{
    char tmp[6];
    char *p;
    char *q;

    p = tmp;
    do {
        *p++ = '0' + (u % 10);
        u = u / 10;
    } while (u > 0);
    q = buf;
    while (p > tmp)
        *q++ = *--p;
    *q = 0;
    return buf;
}

/* itoa: signed value -> decimal string at buf (NUL-terminated) */
char *itoa(n, buf)
int n;
char *buf;
{
    char *start;

    start = buf;
    if (n < 0) {
        *buf++ = '-';
        n = 0 - n;
    }
    utoa((unsigned) n, buf);
    return start;
}
