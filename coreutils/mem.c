/*
 * MEM.COM - heap test: malloc blocks, fill + verify, free, re-malloc.
 * Exercises the libc allocator (alloc.c) and the kernel brk syscall.
 */
#include <mt8086.h>

#define N 8
static char *blocks[N];

int main(argc, argv)
int argc;
char **argv;
{
    int i, j, ok, sz;
    char *p;

    ok = 1;
    for (i = 0; i < N; i++) {
        sz = 16 + i * 8;
        p = malloc(sz);
        if (p == 0) {
            puts("malloc FAIL at ");
            printf("%d", i);
            puts("\r\n");
            ok = 0;
            break;
        }
        blocks[i] = p;
        for (j = 0; j < sz; j++)
            p[j] = (char) (i + j);
    }
    for (i = 0; i < N && ok; i++) {
        sz = 16 + i * 8;
        for (j = 0; j < sz; j++) {
            if (blocks[i][j] != (char) (i + j)) {
                ok = 0;
                break;
            }
        }
    }
    if (!ok) {
        puts("verify FAIL\r\n");
        return 1;
    }
    puts("malloc+verify OK\r\n");
    printf("brk=");
    printf("%x", curbrk());
    puts("\r\n");
    for (i = 0; i < N; i++)
        free(blocks[i]);
    p = malloc(100);
    if (p == 0) {
        puts("realloc FAIL\r\n");
        return 1;
    }
    for (j = 0; j < 100; j++)
        p[j] = (char) j;
    puts("free+realloc OK\r\n");
    free(p);
    return 0;
}
