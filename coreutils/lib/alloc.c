/*
 * alloc.c - heap allocator for mt8086 (K&R bcc, 16-bit near pointers).
 *
 * The heap lives in the task's segment between the program break
 * (set by crt0 to the end of BSS) and the kernel's brk limit. Blocks
 * carry a 4-byte header (2-byte size + 2-byte free-list next), stored
 * as segment offsets. Free blocks form a singly-linked list sorted by
 * address; adjacent frees are coalesced.
 */
#include <mt8086.h>

#define HDR 4               /* header bytes: size + next */

static unsigned free_head;  /* offset of the first free block, 0 = none */

/* word access helpers (offsets into this segment) */
static unsigned getw(off)
unsigned off;
{
    return *(unsigned *)(off);
}

static void putw(off, v)
unsigned off, v;
{
    *(unsigned *)(off) = v;
}

/* blksize: total size (header + payload) of the free block at off */
static unsigned blksize(off)
unsigned off;
{
    return getw(off);
}

/* free_insert: link block at off into the free list, sorted by address,
 * coalescing with adjacent neighbours. */
static void free_insert(off)
unsigned off;
{
    unsigned prev, cur;

    prev = 0;
    cur = free_head;
    while (cur && cur < off) {
        prev = cur;
        cur = getw(cur + 2);
    }
    putw(off + 2, cur);
    if (prev)
        putw(prev + 2, off);
    else
        free_head = off;
    /* coalesce with the previous block if adjacent */
    if (prev && (unsigned)(prev + blksize(prev)) == off) {
        putw(prev, blksize(prev) + blksize(off));
        putw(prev + 2, getw(off + 2));
        off = prev;
    }
    /* coalesce with the next block if adjacent */
    cur = getw(off + 2);
    if (cur && (unsigned)(off + blksize(off)) == cur) {
        putw(off, blksize(off) + blksize(cur));
        putw(off + 2, getw(cur + 2));
    }
}

/* malloc: allocate n bytes. Returns a pointer (offset), or NULL. */
char *malloc(n)
int n;
{
    unsigned need;
    unsigned prev, blk, nxt;
    unsigned rem, new;

    if (n <= 0)
        n = 1;
    need = (unsigned) n + HDR;
    if (need & 1)
        need++;

    prev = 0;
    blk = free_head;
    while (blk) {
        if (blksize(blk) >= need)
            break;
        prev = blk;
        blk = getw(blk + 2);
    }
    if (blk) {
        rem = blksize(blk) - need;
        nxt = getw(blk + 2);
        if (rem >= HDR + 4) {
            /* split: the remainder stays free at blk+need */
            new = blk + need;
            putw(new, rem);
            putw(new + 2, nxt);
            if (prev)
                putw(prev + 2, new);
            else
                free_head = new;
            /* merge the remainder with an adjacent following free block */
            if (nxt && (unsigned)(new + rem) == nxt) {
                putw(new, rem + blksize(nxt));
                putw(new + 2, getw(nxt + 2));
            }
        } else {
            /* take the whole block */
            if (prev)
                putw(prev + 2, nxt);
            else
                free_head = nxt;
        }
        return (char *)(blk + HDR);
    }

    /* no usable free block: extend the heap by one block and retry */
    if (sbrk((int) need) < 0)
        return NULL;
    new = (unsigned) curbrk() - need;
    putw(new, need);
    putw(new + 2, 0);
    free_insert(new);
    return malloc(n);
}

/* free: release a block returned by malloc back to the free list. */
void free(p)
char *p;
{
    unsigned off;

    if (p == 0)
        return;
    off = (unsigned) p - HDR;
    free_insert(off);
}

/* sbrk: extend/shrink the program break by delta bytes. Returns the old
 * break, or -1 if the new break would exceed the kernel's limit. */
int sbrk(delta)
int delta;
{
    int old;

    old = curbrk();
    if (brk(old + delta) != 0)
        return -1;
    return old;
}
