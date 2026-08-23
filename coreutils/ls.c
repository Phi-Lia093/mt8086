/*
 * LS.COM - list the current directory (SYS_READDIR).
 */
#include <mt8086.h>

int main(argc, argv)
int argc;
char **argv;
{
    char name[16];
    int i;
    int r;

    i = 0;
    for (;;) {
        r = readdir(i, name);
        if (r == 1)
            break;              /* end of directory */
        if (r == -1) {
            puts("ls: error\r\n");
            return 1;
        }
        puts(name);
        putchar(' ');
        i++;
    }
    puts("\r\n");
    return 0;
}
