/*
 * REDIR.COM - debug/validation: open a file, dup2 it onto fd 0, write
 * through the console. Tests the kernel redirect path without exec.
 */
#include <mt8086.h>

int main(argc, argv)
int argc;
char **argv;
{
    int f;

    f = open("out.txt", 1);
    if (f < 0) {
        puts("redir: open fail\r\n");
        return 1;
    }
    if (dup2(f, 0) != 0) {
        puts("redir: dup2 fail\r\n");
        return 1;
    }
    puts("HELLO-REDIR\r\n");
    return 0;
}
