/*
 * MV.COM - rename a file/dir. usage: mv <old> <new>
 * The kernel's rename applies the new NAME to the entry in the OLD
 * entry's directory (no cross-directory moves yet).
 */
#include <mt8086.h>

int main(argc, argv)
int argc;
char **argv;
{
    if (argc < 2) {
        puts("usage: mv <old> <newname>\r\n");
        return 1;
    }
    if (rename(argv[0], argv[1]) != 0) {
        puts("mv: failed\r\n");
        return 1;
    }
    return 0;
}
