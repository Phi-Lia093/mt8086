/*
 * MKDIR.COM - create a directory.
 */
#include <mt8086.h>

int main(argc, argv)
int argc;
char **argv;
{
    if (argc < 1) {
        puts("usage: mkdir <dir>\r\n");
        return 1;
    }
    if (mkdir(argv[0]) != 0) {
        puts("mkdir: failed\r\n");
        return 1;
    }
    return 0;
}
