/*
 * SECT.COM - dump one 512-byte sector from a block-device fd.
 *   sect <fd> [lba]
 *     fd 1..4  whole disks hda..hdd
 *     fd 5..20 partitions (5=hda1 .. 20=hdd4)
 *   Example: sect 13 0   -> first sector of hdc1 (its FAT BPB)
 *            sect 3 0    -> the MBR on hdc
 */
#include <mt8086.h>

static char buf[64];

static void hexb(c)
int c;
{
    int h;

    h = (c >> 4) & 15;
    putchar(h < 10 ? '0' + h : 'A' + h - 10);
    h = c & 15;
    putchar(h < 10 ? '0' + h : 'A' + h - 10);
}

int main(argc, argv)
int argc;
char **argv;
{
    int fd;
    int lba;
    int n;
    int i;
    int j;
    char c;

    if (argc < 1) {
        puts("usage: sect <fd> [lba]\r\n");
        return 1;
    }
    fd = atoi(argv[0]);
    if (fd < 1 || fd > 20) {
        puts("sect: fd must be 1..20\r\n");
        return 1;
    }
    lba = 0;
    if (argc >= 2)
        lba = atoi(argv[1]);
    if (lseek(fd, lba * 512) == -1) {
        puts("sect: lseek failed\r\n");
        return 1;
    }
    n = read(fd, buf, 64);
    if (n < 0) {
        puts("sect: read failed\r\n");
        return 1;
    }
    printf("fd=");
    printf("%x", fd);
    printf(" lba=");
    printf("%x", lba);
    printf(" n=");
    printf("%x", n);
    puts("\r\n");
    for (i = 0; i < n; i += 16) {
        hexb(i);
        putchar(':');
        putchar(' ');
        for (j = 0; j < 16; j++) {
            if (i + j < n)
                hexb(buf[i + j] & 0xFF);
            else {
                putchar(' ');
                putchar(' ');
            }
            putchar(' ');
        }
        putchar('|');
        for (j = 0; j < 16; j++) {
            if (i + j >= n)
                break;
            c = buf[i + j];
            putchar((c >= 32 && c < 127) ? c : '.');
        }
        puts("|\r\n");
    }
    return 0;
}
