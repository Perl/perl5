/*    random.c
 *
 *    Copyright (C) 1991-2026 by Larry Wall and others
 *
 *    You may distribute under the terms of either the GNU General Public
 *    License or the Artistic License, as specified in the README file.
 *
 *    Implementation for the random number generator.
 *
 */

#include "EXTERN.h"
#define PERL_IN_RANDOM_C
#include "perl.h"

/* For get_entropy() on non-Linux systems (MacOS, Android) we need sys/random.h */
#ifdef I_SYS_RANDOM
#include <sys/random.h>
#endif

#ifdef WIN32
BOOLEAN NTAPI SystemFunction036(PVOID RandomBuffer, ULONG RandomBufferLength);
#endif

#ifdef VMS
#  include <starlet.h>
#endif

// https://prng.di.unimi.it/#remarks
static NV
uint64_to_NV(U64 num)
{
    const uint64_t mantissa = num >> 11;              // Most significant 53 bits
    const double scale      = 1.0 / 9007199254740992; // 1 / 2^53
    const NV ret            = mantissa * scale;

    //DEBUG_U(PerlIO_printf(Perl_error_log, "PRNG U642NV: %20lu => %0.15f\n", num, ret));

    return ret;
}

/* Splitmix64 is a simple PRNG and integer hashing function. It was
 * introduced in 2015: https://gee.cs.oswego.edu/dl/papers/oopsla14.pdf
 * Examples: https://rosettacode.org/wiki/Pseudo-random_numbers/Splitmix64
 */
static U64
splitmix64(U64 *state)
{
    U64 z = (*state += 0x9e3779b97f4a7c15);
    z     = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9;
    z     = (z ^ (z >> 27)) * 0x94d049bb133111eb;

    return z ^ (z >> 31);
}

/*
 * PCG generator used for rand() and for internal randomness.
 *
 * This is the PCG "RXS-M-XS 64/64" variant in its "setseq" form
 * (pcg_setseq_64_rxs_m_xs_64_random_r in pcg-c), as described by
 * Melissa E. O'Neill in "PCG: A Family of Simple Fast
 * Space-Efficient Statistically Good Algorithms for Random Number
 * Generation" (Harvey Mudd College technical report
 * HMC-CS-2014-0905, 2014).
 *
 * The underlying generator is a 64-bit linear congruential
 * generator (LCG),
 *
 *     state = state * 6364136223846793005 + inc
 *
 * whose multiplier is PCG_DEFAULT_MULTIPLIER_64 from pcg-c's
 * pcg_variants.h (as used by pcg_setseq_64_step_r).  The increment
 * inc selects the stream (hence "setseq") and is forced odd by
 * Perl_pcg64_seed_r() below, which together with a multiplier of
 * 1 mod 4 gives a full period of 2^64 for every stream.
 *
 * The raw LCG state is not returned directly; it is passed through
 * the RXS-M-XS output permutation from pcg-c's pcg_variants.h,
 * pcg_output_rxs_m_xs_64_64:
 *
 *     word   = ((state >> ((state >> 59) + 5)) ^ state)
 *              * 12605985483714917081
 *     output = (word >> 43) ^ word
 *
 * where 12605985483714917081 is the output permutation multiplier
 * used by pcg_output_rxs_m_xs_64_64.  Perl_pcg64_random_NV_r()
 * then returns the top 53 bits of that 64-bit output scaled to
 * an NV in [0, 1) (see uint64_to_NV() above).
 *
 * Note the naming: the functions here are called "pcg64" because
 * both the state and the permuted output are 64 bits wide, as in
 * the "64/64" above.  This is not the 128-bit-state generator
 * commonly called "PCG64" elsewhere (for example NumPy's PCG64,
 * the PCG XSL-RR 128/64, or the PCG64DXSM / DXSM 128/64 variant),
 * which has a 2^128 period.  Ours has a 2^64 period.
 *
 * Seeding: Perl provides a single 64-bit seed, so
 * Perl_pcg64_seed_r() expands it with splitmix64 (above) into the
 * (state, inc) pair, forcing inc odd.  This differs from pcg-c's
 * two-argument setseq seeding (initstate, initseq).
 *
 * This is a general-purpose PRNG, not a cryptographically secure
 * one: its state is recoverable from observed output (in the same
 * way drand48's was), so rand() output remains predictable to
 * anyone who observes enough of it and must not be relied on for
 * security-sensitive purposes.  See the rand/srand documentation
 * in perlfunc.pod.
 */

void
Perl_pcg64_seed_r(pcg64_random_t *state, U64 seed)
{
    PERL_ARGS_ASSERT_PCG64_SEED_R;

    U64 seed1 = splitmix64(&seed);
    U64 seed2 = splitmix64(&seed);

    state->state = seed1;
    state->inc   = seed2 | 1;

    //DEBUG_U(PerlIO_printf(Perl_error_log, "PCG64 Seed : %20lu => %20lu / %20lu\n", seed, state->state, state->inc));
}

static U64
pcg64_rand64_r(pcg64_random_t *state)
{
    const uint64_t word = ((state->state >> ((state->state >> 59) + 5)) ^ state->state) * 12605985483714917081ull;
    state->state = state->state * 6364136223846793005ull + state->inc;
    return (word >> 43) ^ word;
}

NV
Perl_pcg64_random_NV_r(pcg64_random_t *state)
{
    PERL_ARGS_ASSERT_PCG64_RANDOM_NV_R;

    U64 num = pcg64_rand64_r(state);
    NV ret  = uint64_to_NV(num);

    //DEBUG_U(PerlIO_printf(Perl_error_log, "PCG64 Doubl: %20lu => %0.15" NVff "\n", num, ret));

    return ret;
}

////////////////////////////////////////////////////////////////////////////////
////////////////////////////////////////////////////////////////////////////////

U64
Perl_seed(pTHX)
{
    PERL_ARGS_ASSERT_SEED;

   /*
	* Attempt to read from the OS CSPRNG to generate a pseudo-random number.
    * On Windows this is RtlGenRandom (SystemFunction036 from advapi32.dll);
    * on Unix-like systems we try getentropy() and then /dev/urandom. If
    * none of those are available or they fail, we fall back to gathering
    * several state variables and hashing them into a seed value.
    */

    U64 seed;

#ifdef HAS_GETENTROPY
    U8 ok = (getentropy(&seed, sizeof(seed)) == 0);
    /* PerlIO_printf(Perl_debug_log, "Entropy: OK:%i Seed:%lu\n", ok, seed); */
    if (ok) {
        return seed;
    }
#endif

#ifdef WIN32
    /* Ask the Windows OS CSPRNG (available since XP, already linked via
     * advapi32) for seed material. */
    if (SystemFunction036((PVOID)&seed, (ULONG)sizeof(seed))) {
        return seed;
    }
#endif

/* This test is an escape hatch, this symbol isn't set by Configure. */
#ifndef PERL_NO_DEV_RANDOM
#ifndef PERL_RANDOM_DEVICE
   /* /dev/random isn't used by default because reads from it will block
    * if there isn't enough entropy available.  You can compile with
    * PERL_RANDOM_DEVICE to it if you'd prefer Perl to block until there
    * is enough real entropy to fill the seed. */
#  ifdef __amigaos4__
   /* https://wiki.amigaos.net/wiki/AmigaOS_Manual%3A_AmigaDOS_Additional_Amiga_Directories#Random-Handler_(RANDOM:) */
#    define PERL_RANDOM_DEVICE "RANDOM:"
#  else
#    define PERL_RANDOM_DEVICE "/dev/urandom"
#  endif
#endif

    int fd = PerlLIO_open_cloexec(PERL_RANDOM_DEVICE, 0);
    if (fd != -1) {
        if (PerlLIO_read(fd, (void*)&seed, sizeof seed) != sizeof seed) {
            seed = 0;
        }

        PerlLIO_close(fd);

        if (seed) {
            return seed;
        }
    }
#endif

#if defined(__VMS) && __VMS_VER >= 90200000
    /* Use the native entropy if available. Can supply up to 256 bytes
     * in one call. */
    if ($VMS_STATUS_SUCCESS(sys$get_entropy(&seed, sizeof(seed)))) {
        return seed;
    }
#endif

    /* We only get this far if /dev/urandom is not available or the read fails.
     * Grab several state variables and hash those for randomness instead. */

#ifdef HAS_GETTIMEOFDAY
    struct timeval when;

    PerlProc_gettimeofday(&when,NULL);
    /* Milliseconds */
    U64 epoch = ((U64)when.tv_sec * 1000000) + when.tv_usec;
#else
    Time_t when;

    (void)time(&when);
    /* Seconds */
    U64 epoch = when;
#endif

    UV pid       = PerlProc_getpid();
    UV time_ptr  = PTR2UV(&when);
    UV stack_ptr = PTR2UV(PL_stack_sp);

    /* epoch in microseconds is ~52 bits, PIDs are ~22 bits, PTRs are ~48 bits.
     * We mix the bits for all four together to get a good spread of entropy */
    U64 tmp = ROTL64(time_ptr, 16) ^ ROTL32(pid, 8) ^ epoch ^ stack_ptr;
    U64 ret = splitmix64(&tmp);

    /* PerlIO_printf(Perl_debug_log, "XXXX: TIME:%lu PID:%lu PTR:%lu\n", epoch, pid, time_ptr); */
    /* PerlIO_printf(Perl_debug_log, "SEED: %lu\n", ret); */

    return ret;
}

