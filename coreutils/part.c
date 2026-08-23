/*
 * PART.COM - show / switch the current root partition (device fd 21).
 *   part              print the current root (hdXn) and all partitions
 *   part <n>          switch to partition n (1..16)
 *   part <hdXn>       switch by name: hda1..hda4, hdb1..hdb4,
 *                     hdc1..hdc4, hdd1..hdd4
 *   part 0            deselect (whole-disk boot volume)
 *
 * Partition numbering: hda1..hdd4 = 1..16 (fd = 4 + n).
 */
#include <mt8086.h>

static char buf[512];
static char num[4];

/* name_of: n (0..16) -> "disk" or "hdXn" printed to stdout */
static void name_of(n)
int n;
{
    int drive;
    int part;

    if (n == 0) {
        puts("disk");
        return;
    }
    part = (n - 1) % 4 + 1;
    drive = (n - 1) / 4;
    putchar('h');
    putchar('d');
    putchar('a' + drive);
    putchar('0' + part);
}

/* parse: "<n>" or "hdXn" -> partition number, or -1 */
static int parse(s)
char *s;
{
    int drive;
    int n;

    if (s[0] == 'h' && s[1] == 'd') {
        drive = s[2] - 'a';
        if (drive < 0 || drive > 3)
            return -1;
        n = s[3] - '0';
        if (n < 1 || n > 4)
            return -1;
        if (s[4] != 0)
            return -1;
        return drive * 4 + n;
    }
    n = atoi(s);
    if (n < 0 || n > 16)
        return -1;
    return n;
}

/* list: scan each present disk's MBR (block fds 1..4) for partitions */
static void list_partitions()
{
    int fd;
    int i;
    int n;
    int e;
    int mask;

    mask = ata_mask();
    for (fd = FD_DISK_0; fd <= 4; fd++) {
        if ((mask & (1 << (fd - FD_DISK_0))) == 0)
            continue;               /* drive not present */
        if (lseek(fd, 0) == -1)
            continue;
        if (read(fd, buf, 512) != 512)
            continue;
        if (buf[510] != 0x55 || buf[511] != 0xAA)
            continue;
        for (i = 0; i < 4; i++) {
            e = 0x1BE + i * 16;
            if (buf[e + 4] == 0)
                continue;           /* type 0 = empty slot */
            n = (fd - FD_DISK_0) * 4 + i + 1;
            name_of(n);
            putchar(' ');
        }
    }
}

int main(argc, argv)
int argc;
char **argv;
{
    int n;
    int r;

    if (argc < 1) {
        r = read(FD_PART_SWITCH, num, 3);
        if (r < 1)
            num[0] = '0';
        else
            num[r] = 0;
        puts("root=");
        name_of(atoi(num));
        puts("\r\npartitions: ");
        list_partitions();
        puts("\r\n");
        return 0;
    }
    n = parse(argv[0]);
    if (n < 0) {
        puts("part: bad partition\r\n");
        return 1;
    }
    utoa(n, num);
    if (write(FD_PART_SWITCH, num, strlen(num)) < 0) {
        puts("part: switch failed\r\n");
        return 1;
    }
    puts("root=");
    name_of(n);
    puts("\r\n");
    return 0;
}

