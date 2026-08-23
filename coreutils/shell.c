/*
 * SHELL.COM - mt8086 mini-shell (C port of the original asm shell).
 * Builtins: cd <path> / exit / help.
 * Any other command runs an external <CMD>.COM via fork+exec+waitpid.
 * The argument string is stored at TCB_ARGS (0x20) before forking; the
 * child inherits it and exec preserves it, so the utility's crt0
 * parses it into argv[].
 *
 * The prompt shows the current root partition and cwd:  hdXn:/cwd$
 */
#include <mt8086.h>

#define LINE_MAX 64
#define CMD_MAX  9
#define NAME_MAX 13

static char line_buf[LINE_MAX];
static char cmd_buf[CMD_MAX];
static char name_buf[NAME_MAX];
static char cwd_buf[64];
static char ch;

/* streq: 0 if a == b */
static int streq(a, b)
char *a, *b;
{
    while (*a && *a == *b) {
        a++;
        b++;
    }
    return *a == *b;
}

/* readline: echo-ed line editor into buf. Returns len, or -1 on ESC. */
static int readline(buf, max)
char *buf;
int max;
{
    int n;

    n = 0;
    for (;;) {
        if (read(FD_CONSOLE, &ch, 1) != 1)
            return -1;
        if (ch == 13 || ch == 10) {
            buf[n] = 0;
            return n;
        }
        if (ch == 27)
            return -1;
        if (ch == 8) {
            if (n > 0) {
                n--;
                puts("\b \b");
            }
            continue;
        }
        if (ch >= 32 && n < max - 1) {
            putchar(ch);
            buf[n++] = ch;
        }
    }
}

/* first_token: split "cmd args..." -> cmd_buf and args (at TCB_ARGS). */
static char *first_token(line, args)
char *line;
char *args;
{
    char *p;
    char *q;

    p = line;
    while (*p == ' ')
        p++;
    if (*p == 0)
        return NULL;
    q = cmd_buf;
    while (*p && *p != ' ') {
        if (q < cmd_buf + CMD_MAX - 1)
            *q++ = *p;
        p++;
    }
    *q = 0;
    q = args;
    while (*p == ' ')
        p++;
    while (*p) {
        *q++ = *p++;
    }
    *q = 0;
    return cmd_buf;
}

/* build_name: cmd + ".COM" -> buf */
static void build_name(cmd, buf)
char *cmd, *buf;
{
    while (*cmd)
        *buf++ = *cmd++;
    *buf++ = '.';
    *buf++ = 'C';
    *buf++ = 'O';
    *buf++ = 'M';
    *buf = 0;
}

/* ---- output redirection:  cmd args > file   /   >> file ----
 * parse_redir scans the line for '>'; if found it NUL-terminates the
 * command part at the '>' and stores the filename in redir_buf.
 * Returns 0 = none, 1 = truncate, 2 = append. */
static char redir_buf[NAME_MAX];

static int parse_redir(line)
char *line;
{
    char *p;
    char *q;
    int mode;

    p = line;
    while (*p && *p != '>')
        p++;
    if (*p != '>')
        return 0;
    *p = 0;
    mode = 1;
    if (p[1] == '>') {
        mode = 2;
        p++;
    }
    p++;
    while (*p == ' ')
        p++;
    q = redir_buf;
    while (*p && *p != ' ' && q < redir_buf + NAME_MAX - 1)
        *q++ = *p++;
    *q = 0;
    if (redir_buf[0] == 0)
        return 0;
    return mode;
}

/* ---- cwd tracking (mirrors the kernel's chdir semantics) ---- */
static void cwd_init()
{
    cwd_buf[0] = '/';
    cwd_buf[1] = 0;
}

/* apply a (successful) chdir argument to the tracked cwd */
static void cwd_apply(path)
char *path;
{
    char comp[16];
    char tmp[64];
    int i, j;
    int len;

    if (path[0] == '/') {
        tmp[0] = '/';
        tmp[1] = 0;
        path++;
    } else {
        strcpy(tmp, cwd_buf);
    }
    i = strlen(tmp);
    if (i == 0 || tmp[i - 1] != '/') {
        tmp[i] = '/';
        tmp[i + 1] = 0;
    }
    while (*path) {
        while (*path == '/')
            path++;
        if (*path == 0)
            break;
        j = 0;
        while (*path && *path != '/' && j < 15) {
            comp[j++] = *path++;
        }
        comp[j] = 0;
        if (comp[0] == '.' && comp[1] == 0)
            continue;               /* "." */
        if (comp[0] == '.' && comp[1] == '.' && comp[2] == 0) {
            len = strlen(tmp);      /* "..": pop the last component */
            if (len > 1) {
                tmp[len - 1] = 0;
                len--;
                while (len > 0 && tmp[len - 1] != '/')
                    len--;
                tmp[len] = 0;
                if (len == 0) {
                    tmp[0] = '/';
                    tmp[1] = 0;
                }
            }
            continue;
        }
        strcat(tmp, comp);
        strcat(tmp, "/");
    }
    i = strlen(tmp);
    if (i > 1 && tmp[i - 1] == '/')
        tmp[i - 1] = 0;
    strcpy(cwd_buf, tmp);
}

/* ---- prompt: hdXn:/cwd$ ---- */
static int last_root = -1;

static void show_prompt()
{
    char num[4];
    char *letters = "abcd";
    int n;
    int drive;
    int part;
    int r;

    r = read(FD_PART_SWITCH, num, 3);
    if (r < 1)
        num[0] = '0';
    else
        num[r] = 0;
    n = atoi(num);
    if (n != last_root) {
        last_root = n;
        cwd_init();         /* a root switch resets every task's cwd */
    }
    if (n == 0) {
        puts("disk:");
    } else {
        part = (n - 1) % 4 + 1;
        drive = (n - 1) / 4;
        putchar('h');
        putchar('d');
        putchar(letters[drive]);
        putchar('0' + part);
        putchar(':');
    }
    puts(cwd_buf);
    puts("$ ");
}

int main(argc, argv)
int argc;
char **argv;
{
    int status;
    int redir;
    char *cmd;

    ioctl(FD_CONSOLE, 0);       /* clear the screen */
    cwd_init();

    for (;;) {
        show_prompt();
        if (readline(line_buf, LINE_MAX) < 0)
            return 0;           /* ESC: exit */
        puts("\r\n");

        /* strip any "> file" / ">> file" BEFORE tokenizing so the
         * redirect tokens never leak into the child's argv */
        redir = parse_redir(line_buf);
        cmd = first_token(line_buf, (char *) TCB_ARGS);
        if (cmd == NULL)
            continue;

        if (streq(cmd, "cd")) {
            if (*(char *) TCB_ARGS == 0)
                puts("usage\r\n");
            else if (chdir((char *) TCB_ARGS) != 0)
                puts("cd: no such dir\r\n");
            else
                cwd_apply((char *) TCB_ARGS);
            continue;
        }
        if (streq(cmd, "exit"))
            return 0;

        /* external command: <CMD>.COM via fork + exec + waitpid */
        build_name(cmd, name_buf);
        if (fork() == 0) {
            if (redir) {
                int f;
                f = open(redir_buf, redir); /* 1 trunc / 2 append, creates */
                if (f < 0) {
                    puts("sh: cannot create ");
                    puts(redir_buf);
                    puts("\r\n");
                    exit(1);
                }
                if (dup2(f, 0) != 0) {
                    puts("sh: redirect failed\r\n");
                    exit(1);
                }
            }
            exec(name_buf);
            puts("exec: not found\r\n");
            exit(1);
        }
        waitpid(0, &status);
    }
}

