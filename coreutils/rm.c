/*
 * RM.COM - delete a file or directory (recursively). usage: rm <path>
 * Uses SYS_UNLINK (dir_unlink: resolve -> free clusters -> mark 0xE5).
 */
#include <mt8086.h>

int main(argc, argv)
int argc;
char **argv;
{
    if (argc < 1) {
        puts("usage: rm <path>\r\n");
        return 1;
    }
    if (unlink(argv[0]) != 0) {
        puts("rm: not found\r\n");
        return 1;
    }
    return 0;
}
