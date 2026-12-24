/* libc.c - let an EBCDIC perl use an ASCII C library
 *
 * Porting/ebcdic/ebcdic-perl compiles perl so that its strings are EBCDIC.
 * The C library it runs on still wants ASCII.  This file, which is compiled
 * normally, goes between the two.  When perl calls foo() it gets ebcdic_foo()
 * from here, if there is one.
 *
 * What perl reads from and writes to files is not changed.  Only the names of
 * things, and text which the C library itself reads or makes, are.
 */

#define _GNU_SOURCE
#include <alloca.h>
#include <assert.h>
#include <crypt.h>
#include <ctype.h>
#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/time.h>
#include <time.h>
#include <unistd.h>

#include "charset.h"    /* a2e[] and e2a[], made by ebcdic-perl */

#define E2A(c)  e2a[(unsigned char) (c)]
#define A2E(c)  a2e[(unsigned char) (c)]

extern char **environ;

static char *
convert(char *to, const char *from, const unsigned char *table)
{
    char *d = to;

    while ((*d++ = (char) table[(unsigned char) *from]))
        from++;

    return to;
}

static char *
convert_dup(const char *s, const unsigned char *table)
{
    return convert(malloc(strlen(s) + 1), s, table);
}

/* An ASCII copy of an EBCDIC string, which lasts until the caller returns */
#define ASCII(s)  convert(alloca(strlen(s) + 1), (s), e2a)

static char **
convert_list(char *const *list, const unsigned char *table)
{
    size_t i, count = 0;
    char **out;

    while (list && list[count])
        count++;

    out = malloc((count + 1) * sizeof(*out));
    for (i = 0; i < count; i++)
        out[i] = convert_dup(list[i], table);
    out[count] = NULL;

    return out;
}

/* Character classes.  glibc's isalpha() and so on look in these tables. */

static unsigned short class_table[384];
static int lower_table[384], upper_table[384];
static const unsigned short *class_ptr;
static const int *lower_ptr, *upper_ptr;

static void
init_ctype(void)
{
    const unsigned short *ascii_class;
    int i;

    if (class_ptr)
        return;

    ascii_class = *__ctype_b_loc();
    for (i = 0; i < 256; i++) {
        int c = e2a[i];
        int is_ascii = c < 128;

        class_table[i + 128] = is_ascii ? ascii_class[c] : 0;
        lower_table[i + 128] = is_ascii ? a2e[tolower(c)] : i;
        upper_table[i + 128] = is_ascii ? a2e[toupper(c)] : i;
    }

    class_ptr = class_table + 128;
    lower_ptr = lower_table + 128;
    upper_ptr = upper_table + 128;
}

const unsigned short **ebcdic___ctype_b_loc(void)
{
    init_ctype();
    return &class_ptr;
}

const int **ebcdic___ctype_tolower_loc(void)
{
    init_ctype();
    return &lower_ptr;
}

const int **ebcdic___ctype_toupper_loc(void)
{
    init_ctype();
    return &upper_ptr;
}

/* The printf() family.  The format and any strings are EBCDIC. */

static void
put_ebcdic(FILE *out, const char *ascii)
{
    for (; *ascii; ascii++)
        fputc(A2E(*ascii), out);
}

/* Format a single value.  There may be one or two '*' widths first. */
#define FORMAT(value)                                                       \
    (  stars == 0 ? asprintf(&piece, spec, value)                           \
     : stars == 1 ? asprintf(&piece, spec, star[0], value)                  \
     :              asprintf(&piece, spec, star[0], star[1], value))

static size_t
format(char **result, const char *ebcdic_fmt, va_list args)
{
    const char *f = ASCII(ebcdic_fmt);
    size_t length = 0;
    FILE *out;
    va_list ap;

    *result = NULL;
    out = open_memstream(result, &length);
    va_copy(ap, args);

    while (*f) {
        char spec[64];
        size_t n = 0;
        int star[2], stars = 0;
        int is_long = 0, is_long_double = 0;
        char *piece = NULL;

        if (*f != '%') {
            fputc(A2E(*f++), out);
            continue;
        }

        spec[n++] = *f++;
        while (*f && strchr("-+ #0123456789.*hlqjztL", *f)) {
            if (*f == '*')
                star[stars++] = va_arg(ap, int);
            else if (strchr("lqjzt", *f))
                is_long = 1;
            else if (*f == 'L')
                is_long_double = 1;
            spec[n++] = *f++;
        }
        spec[n++] = *f;
        spec[n] = '\0';

        switch (*f++) {
          case '%':
            fputc(a2e['%'], out);
            break;
          case 'c':
            fputc(va_arg(ap, int), out);
            break;
          case 's':
            FORMAT(va_arg(ap, const char *));
            fputs(piece, out);              /* It is EBCDIC already. */
            break;
          case 'p':
            FORMAT(va_arg(ap, void *));
            put_ebcdic(out, piece);
            break;
          case 'd': case 'i': case 'o': case 'u': case 'x': case 'X':
            if (is_long)
                FORMAT(va_arg(ap, long));
            else
                FORMAT(va_arg(ap, int));
            put_ebcdic(out, piece);
            break;
          case 'a': case 'A': case 'e': case 'E':
          case 'f': case 'F': case 'g': case 'G':
            if (is_long_double)
                FORMAT(va_arg(ap, long double));
            else
                FORMAT(va_arg(ap, double));
            put_ebcdic(out, piece);
            break;
          default:
            fprintf(stderr, "Porting/ebcdic/libc.c: cannot format %s\n", spec);
            abort();
        }
        free(piece);
    }

    va_end(ap);
    fclose(out);
    return length;
}

int
ebcdic_vsnprintf(char *buf, size_t size, const char *fmt, va_list ap)
{
    char *text;
    size_t length = format(&text, fmt, ap);

    if (size) {
        size_t copy = length < size ? length : size - 1;
        memcpy(buf, text, copy);
        buf[copy] = '\0';
    }

    free(text);
    return (int) length;
}

int
ebcdic_snprintf(char *buf, size_t size, const char *fmt, ...)
{
    va_list ap;
    int ret;

    va_start(ap, fmt);
    ret = ebcdic_vsnprintf(buf, size, fmt, ap);
    va_end(ap);
    return ret;
}

int
ebcdic_vfprintf(FILE *out, const char *fmt, va_list ap)
{
    char *text;
    size_t length = format(&text, fmt, ap);

    fwrite(text, 1, length, out);
    free(text);
    return (int) length;
}

int
ebcdic_fprintf(FILE *out, const char *fmt, ...)
{
    va_list ap;
    int ret;

    va_start(ap, fmt);
    ret = ebcdic_vfprintf(out, fmt, ap);
    va_end(ap);
    return ret;
}

/* Other text */

double
ebcdic_strtod(const char *s, char **end)
{
    char *ascii = ASCII(s);
    char *ascii_end;
    double d = strtod(ascii, &ascii_end);

    if (end)
        *end = (char *) s + (ascii_end - ascii);
    return d;
}

char *
ebcdic_strerror(int error)
{
    static char *text[256];

    if (error < 0 || error > 255)
        error = 255;
    if (!text[error])
        text[error] = convert_dup(strerror(error), a2e);
    return text[error];
}

char *
ebcdic_crypt(const char *key, const char *salt)
{
    static char *copy;
    char *hash = crypt(ASCII(key), ASCII(salt));

    free(copy);
    copy = hash ? convert_dup(hash, a2e) : NULL;
    return copy;
}

size_t
ebcdic_strftime(char *buf, size_t size, const char *fmt, const struct tm *tm)
{
    size_t i, length = strftime(buf, size, ASCII(fmt), tm);

    for (i = 0; i < length; i++)
        buf[i] = (char) A2E(buf[i]);
    return length;
}

void
ebcdic___assert_fail(const char *what, const char *file, unsigned line,
                     const char *function)
{
    __assert_fail(ASCII(what), ASCII(file), line, ASCII(function));
}

/* The environment.  main() replaces it with an EBCDIC copy. */

static char **
find_env(const char *name)
{
    size_t length = strlen(name);
    char **env;

    for (env = environ; env && *env; env++) {
        if (strncmp(*env, name, length) == 0 && E2A((*env)[length]) == '=')
            return env;
    }
    return NULL;
}

char *
ebcdic_getenv(const char *name)
{
    char **env = find_env(name);
    return env ? *env + strlen(name) + 1 : NULL;
}

int
ebcdic_setenv(const char *name, const char *value, int overwrite)
{
    char **env = find_env(name);
    size_t count = 0;
    char *entry;

    if (env && !overwrite)
        return 0;

    entry = malloc(strlen(name) + strlen(value) + 2);
    strcpy(entry, name);
    entry[strlen(name)] = (char) a2e['='];
    strcpy(entry + strlen(name) + 1, value);

    if (env) {
        *env = entry;
        return 0;
    }

    while (environ && environ[count])
        count++;
    env = malloc((count + 2) * sizeof(*env));
    if (count)
        memcpy(env, environ, count * sizeof(*env));
    env[count] = entry;
    env[count + 1] = NULL;
    environ = env;
    return 0;
}

int
ebcdic_unsetenv(const char *name)
{
    char **env = find_env(name);

    if (env) {
        do {
            env[0] = env[1];
        } while (*env++);
    }
    return 0;
}

/* The C library looks for TZ in environ, where it would be EBCDIC. */

void
ebcdic_tzset(void)
{
    const char name[] = { (char) 0xE3, (char) 0xE9, 0 };    /* TZ */
    const char *value = ebcdic_getenv(name);
    char **ebcdic_environ = environ;
    char *ascii_environ[] = { NULL, NULL };

    if (value && asprintf(&ascii_environ[0], "TZ=%s", ASCII(value)) < 0)
        abort();
    environ = ascii_environ;
    tzset();
    environ = ebcdic_environ;
    free(ascii_environ[0]);
}

struct tm *
ebcdic_localtime_r(const time_t *when, struct tm *tm)
{
    ebcdic_tzset();
    return localtime_r(when, tm);
}

struct tm *
ebcdic_localtime(const time_t *when)
{
    static struct tm tm;

    /* Unlike localtime(), localtime_r() does not look for TZ again. */
    return ebcdic_localtime_r(when, &tm);
}

/* Files */

int
ebcdic_open(const char *path, int flags, ...)
{
    va_list ap;
    int mode;

    va_start(ap, flags);
    mode = va_arg(ap, int);
    va_end(ap);
    return open(ASCII(path), flags, mode);
}

FILE *
ebcdic_fopen(const char *path, const char *mode)
{
    return fopen(ASCII(path), ASCII(mode));
}

FILE *
ebcdic_fdopen(int fd, const char *mode)
{
    return fdopen(fd, ASCII(mode));
}

FILE *
ebcdic_freopen(const char *path, const char *mode, FILE *stream)
{
    return freopen(path ? ASCII(path) : NULL, ASCII(mode), stream);
}

#define ONE_PATH(name)                                                      \
    int ebcdic_##name(const char *path) { return name(ASCII(path)); }

ONE_PATH(chdir)
ONE_PATH(chroot)
ONE_PATH(rmdir)
ONE_PATH(unlink)

#define TWO_PATHS(name)                                                     \
    int ebcdic_##name(const char *from, const char *to)                     \
    { return name(ASCII(from), ASCII(to)); }

TWO_PATHS(link)
TWO_PATHS(rename)
TWO_PATHS(symlink)

int
ebcdic_renameat(int from_dir, const char *from, int to_dir, const char *to)
{
    return renameat(from_dir, ASCII(from), to_dir, ASCII(to));
}

int
ebcdic_linkat(int from_dir, const char *from, int to_dir, const char *to,
              int flags)
{
    return linkat(from_dir, ASCII(from), to_dir, ASCII(to), flags);
}

int
ebcdic_unlinkat(int dir, const char *path, int flags)
{
    return unlinkat(dir, ASCII(path), flags);
}

#define PATH_AND(name, type)                                                \
    int ebcdic_##name(const char *path, type arg)                           \
    { return name(ASCII(path), arg); }

PATH_AND(access, int)
PATH_AND(chmod, mode_t)
PATH_AND(eaccess, int)
PATH_AND(lstat, struct stat *)
PATH_AND(mkdir, mode_t)
PATH_AND(stat, struct stat *)
PATH_AND(truncate, off_t)
PATH_AND(utimes, const struct timeval *)

DIR *
ebcdic_opendir(const char *path)
{
    return opendir(ASCII(path));
}

struct dirent *
ebcdic_readdir(DIR *dir)
{
    static struct dirent copy;
    struct dirent *entry = readdir(dir);

    if (!entry)
        return NULL;
    memcpy(&copy, entry, entry->d_reclen);
    convert(copy.d_name, entry->d_name, a2e);
    return &copy;
}

char *
ebcdic_getcwd(char *buf, size_t size)
{
    char *path = getcwd(buf, size);
    return path ? convert(path, path, a2e) : NULL;
}

ssize_t
ebcdic_readlink(const char *path, char *buf, size_t size)
{
    ssize_t i, length = readlink(ASCII(path), buf, size);

    for (i = 0; i < length; i++)
        buf[i] = (char) A2E(buf[i]);
    return length;
}

static int
make_temp(char *name, int flags)
{
    char *ascii = ASCII(name);
    int fd = mkostemp(ascii, flags);

    convert(name, ascii, a2e);
    return fd;
}

int ebcdic_mkostemp(char *name, int flags) { return make_temp(name, flags); }
int ebcdic_mkstemp(char *name) { return make_temp(name, 0); }

/* Programs.  A new one gets ASCII arguments, whether or not it is this perl,
 * as main() converts them again. */

static void
free_list(char **list)
{
    char **p;

    for (p = list; *p; p++)
        free(*p);
    free(list);
}

static int
run_program(const char *path, char *const *args, int search_path)
{
    char **ebcdic_environ = environ;
    char **env = convert_list(environ, e2a);
    char **argv = convert_list(args, e2a);
    int error;

    /* execvp looks up PATH in the calling process's environment. */
    if (search_path) {
        environ = env;
        execvp(ASCII(path), argv);
        environ = ebcdic_environ;
    }
    else
        execve(ASCII(path), argv, env);

    error = errno;
    free_list(argv);
    free_list(env);
    errno = error;
    return -1;
}

int
ebcdic_execvp(const char *path, char *const *args)
{
    return run_program(path, args, 1);
}

int
ebcdic_execv(const char *path, char *const *args)
{
    return run_program(path, args, 0);
}

int
ebcdic_execl(const char *path, const char *first, ...)
{
    const char *args[32];
    size_t count = 0;
    va_list ap;

    va_start(ap, first);
    for (; first && count < 31; first = va_arg(ap, const char *))
        args[count++] = first;
    va_end(ap);
    args[count] = NULL;

    return ebcdic_execv(path, (char *const *) args);
}

int ebcdic_main(int argc, char **argv, char **env);

int
main(int argc, char **argv, char **env)
{
    environ = convert_list(env, a2e);
    return ebcdic_main(argc, convert_list(argv, a2e), environ);
}
