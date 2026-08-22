/*
 * SHELL.COM - mt8086 minimal shell (first C milestone).
 * For now it only prints "hello" - the real command loop comes next.
 */
#include "mt8086.h"

int main(argc, argv)
int argc;
char **argv;
{
    printf("hello\r\n");
    return 0;
}
