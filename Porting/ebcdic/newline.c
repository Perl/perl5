/* newline.c - make the compiler's EBCDIC newline the one that Perl expects
 *
 * EBCDIC has two characters which can end a line, NL (0x15) and LF (0x25).
 * The z/OS C compiler and Perl use NL for '\n'.  The table in glibc which gcc
 * uses for -fexec-charset=IBM1047 goes by name instead, and so gives LF.
 *
 * Porting/ebcdic/ebcdic-perl loads this library into gcc with LD_PRELOAD.  It
 * swaps the two bytes in whatever gcc converts to IBM1047.
 */

#define _GNU_SOURCE
#include <dlfcn.h>
#include <iconv.h>
#include <string.h>

static iconv_t to_1047 = (iconv_t) -1;

iconv_t
iconv_open(const char *to, const char *from)
{
    iconv_t (*real)(const char *, const char *) = dlsym(RTLD_NEXT, "iconv_open");
    iconv_t cd = real(to, from);

    if (strstr(to, "1047"))
        to_1047 = cd;

    return cd;
}

size_t
iconv(iconv_t cd, char **in, size_t *in_left, char **out, size_t *out_left)
{
    size_t (*real)(iconv_t, char **, size_t *, char **, size_t *)
                                                = dlsym(RTLD_NEXT, "iconv");
    char *s = out ? *out : NULL;
    size_t ret = real(cd, in, in_left, out, out_left);

    if (cd == to_1047 && s) {
        for (; s < *out; s++) {
            if (*s == 0x15)
                *s = 0x25;
            else if (*s == 0x25)
                *s = 0x15;
        }
    }

    return ret;
}
