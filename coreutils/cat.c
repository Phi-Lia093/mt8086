/*
 * CAT.COM - dump a file to the console. Args from argv (crt0 parses
 * the shell's TCB_ARGS string).
 */
#include <mt8086.h>

static char buf[64];

int main(argc, argv)
int argc;
char **argv;
{
    int fd;
    int n;

    if (argc < 1) {
        puts("usage: cat <file>\r\n");
        return 1;
    }
    fd = open(argv[0], 0);
    if (fd == -1) {
        puts("cat: open failed\r\n");
        return 1;
    }
    for (;;) {
        n = read(fd, buf, 64);
        if (n == -1) {
            puts("cat: read error\r\n");
            close(fd);
            return 1;
        }
        if (n == 0)
            break;
        write(FD_CONSOLE, buf, n);
    }
    close(fd);
    return 0;
}
