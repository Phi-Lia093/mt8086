/*
 * ECHO.COM - print its arguments, space-separated, then a newline.
 * Exercises crt0's argv parsing (the shell stores args at TCB_ARGS).
 */
#include <mt8086.h>

int main(argc, argv)
int argc;
char **argv;
{
    int i;

    for (i = 0; i < argc; i++) {
        if (i)
            putchar(' ');
        puts(argv[i]);
    }
    puts("\r\n");
    return 0;
}
