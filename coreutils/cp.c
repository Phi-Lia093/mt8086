/*
 * CP.COM - copy a file. usage: cp <src> <dst>
 * Exercies the FAT write path (open write/truncate + fd write loop).
 */
#include <mt8086.h>

#define BUFSZ 128
static char buf[BUFSZ];

int main(argc, argv)
int argc;
char **argv;
{
    int s, d, n;

    if (argc < 2) {
        puts("usage: cp <src> <dst>\r\n");
        return 1;
    }
    s = open(argv[0], 0);
    if (s < 0) {
        puts("cp: cannot open src\r\n");
        return 1;
    }
    d = open(argv[1], 1);           /* write/truncate, creates */
    if (d < 0) {
        puts("cp: cannot create dst\r\n");
        return 1;
    }
    for (;;) {
        n = read(s, buf, BUFSZ);
        if (n <= 0)
            break;
        if (write(d, buf, n) != n) {
            puts("cp: write failed\r\n");
            break;
        }
    }
    close(s);
    close(d);
    return 0;
}
