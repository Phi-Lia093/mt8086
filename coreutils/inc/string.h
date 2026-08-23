/*
 * string.h - string/memory functions for mt8086 (K&R bcc).
 * All pointers are near (offsets within the task segment).
 */
#ifndef STRING_H
#define STRING_H

#ifndef NULL
#define NULL 0
#endif

int strlen();
int strcmp();
int strncmp();
char *strcpy();
char *strncpy();
char *strcat();
char *strncat();
char *strchr();
char *strrchr();
char *strstr();
int strspn();
int strcspn();
char *strtok();
char *memcpy();
char *memmove();
char *memset();
int memcmp();

#endif /* STRING_H */
