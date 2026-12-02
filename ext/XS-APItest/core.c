#define PERL_CORE
#define PERL_IN_REGEX_ENGINE
#include "core_or_not.inc"
#include "regcomp.h"

SV *
regnode_ltrie_accessors(pTHX)
{
    AV *checks = newAV();
    const bool is_long = IS_LONG_TRIE(LTRIE);

    av_push(checks, newSViv(is_long));
    if (is_long) {
        U32 far_next = 65536;
        regnode *program;

        /* Keep both targets inside the array so regnext() can follow the links. */
        Newxz(program, far_next + 2, regnode);
        OP(program) = LTRIE;

        TRIE_NEXT_set(program, far_next);
        TRIE_DATA_SLOT_set(program, 17);
        av_push(checks, newSViv(TRIE_NEXT(program) == far_next));
        av_push(checks, newSViv(TRIE_DATA_SLOT(program) == 17));
        av_push(checks, newSViv(regnext(program) == program + far_next));

        TRIE_DATA_SLOT_set(program, 23);
        av_push(checks, newSViv(TRIE_NEXT(program) == far_next));
        TRIE_NEXT_set(program, far_next + 1);
        av_push(checks, newSViv(TRIE_DATA_SLOT(program) == 23
                           && regnext(program) == program + far_next + 1));

        Safefree(program);
    }
    return newRV_noinc((SV *)checks);
}
