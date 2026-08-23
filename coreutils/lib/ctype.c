/*
 * ctype.c - character classification/conversion (K&R bcc).
 */
#include <mt8086.h>

int isalpha(c) int c;
{ return (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z'); }

int isdigit(c) int c;
{ return c >= '0' && c <= '9'; }

int isalnum(c) int c;
{ return isalpha(c) || isdigit(c); }

int isupper(c) int c;
{ return c >= 'A' && c <= 'Z'; }

int islower(c) int c;
{ return c >= 'a' && c <= 'z'; }

int isspace(c) int c;
{ return c == ' ' || c == '\t' || c == '\n' || c == '\r'
      || c == '\f' || c == '\v'; }

int ispunct(c) int c;
{ return c >= 0x21 && c <= 0x7E && !isalnum(c); }

int isprint(c) int c;
{ return c >= 0x20 && c <= 0x7E; }

int isxdigit(c) int c;
{ return isdigit(c) || (c >= 'a' && c <= 'f') || (c >= 'A' && c <= 'F'); }

int toupper(c) int c;
{ return islower(c) ? c - 32 : c; }

int tolower(c) int c;
{ return isupper(c) ? c + 32 : c; }
