/*
 * string.c - string/memory functions for mt8086 (K&R bcc).
 * All pointers are near (offsets within the task segment).
 */
#include <mt8086.h>

int strlen(s)
char *s;
{
    int n;

    n = 0;
    while (s[n])
        n++;
    return n;
}

int strcmp(a, b)
char *a, *b;
{
    while (*a && *a == *b) {
        a++;
        b++;
    }
    return *a - *b;
}

int strncmp(a, b, n)
char *a, *b;
int n;
{
    while (n > 0 && *a && *a == *b) {
        a++;
        b++;
        n--;
    }
    if (n == 0)
        return 0;
    return *a - *b;
}

char *strcpy(d, s)
char *d, *s;
{
    char *p;

    p = d;
    while (*s) {
        *d++ = *s++;
    }
    *d = 0;
    return p;
}

char *strncpy(d, s, n)
char *d, *s;
int n;
{
    char *p;

    p = d;
    while (n > 0 && *s) {
        *d++ = *s++;
        n--;
    }
    while (n > 0) {
        *d++ = 0;
        n--;
    }
    return p;
}

char *strcat(d, s)
char *d, *s;
{
    char *p;

    p = d;
    while (*d)
        d++;
    while (*s) {
        *d++ = *s++;
    }
    *d = 0;
    return p;
}

char *strncat(d, s, n)
char *d, *s;
int n;
{
    char *p;

    p = d;
    while (*d)
        d++;
    while (n > 0 && *s) {
        *d++ = *s++;
        n--;
    }
    *d = 0;
    return p;
}

char *strchr(s, c)
char *s;
int c;
{
    while (*s && *s != c)
        s++;
    if (*s == c)
        return s;
    return NULL;
}

char *strrchr(s, c)
char *s;
int c;
{
    char *last;

    last = NULL;
    while (*s) {
        if (*s == c)
            last = s;
        s++;
    }
    return last;
}

char *strstr(hay, needle)
char *hay, *needle;
{
    int n;

    n = strlen(needle);
    if (n == 0)
        return hay;
    while (*hay) {
        if (strncmp(hay, needle, n) == 0)
            return hay;
        hay++;
    }
    return NULL;
}

int strspn(s, accept)
char *s, *accept;
{
    int n;

    n = 0;
    while (s[n] && strchr(accept, s[n]))
        n++;
    return n;
}

int strcspn(s, reject)
char *s, *reject;
{
    int n;

    n = 0;
    while (s[n] && !strchr(reject, s[n]))
        n++;
    return n;
}

char *strtok(s, delim)
char *s, *delim;
{
    static char *next;
    char *p;

    if (s)
        next = s;
    while (*next && strchr(delim, *next))
        next++;
    if (!*next)
        return NULL;
    p = next;
    while (*next && !strchr(delim, *next))
        next++;
    if (*next) {
        *next = 0;
        next++;
    }
    return p;
}

char *memcpy(d, s, n)
char *d, *s;
int n;
{
    char *p;

    p = d;
    while (n > 0) {
        *d++ = *s++;
        n--;
    }
    return p;
}

char *memmove(d, s, n)
char *d, *s;
int n;
{
    char *p;

    p = d;
    if (d <= s) {
        while (n > 0) {
            *d++ = *s++;
            n--;
        }
    } else {
        d += n;
        s += n;
        while (n > 0) {
            *--d = *--s;
            n--;
        }
    }
    return p;
}

char *memset(d, c, n)
char *d;
int c;
int n;
{
    char *p;

    p = d;
    while (n > 0) {
        *d++ = c;
        n--;
    }
    return p;
}

int memcmp(a, b, n)
char *a, *b;
int n;
{
    while (n > 0 && *a == *b) {
        a++;
        b++;
        n--;
    }
    if (n == 0)
        return 0;
    return *a - *b;
}
