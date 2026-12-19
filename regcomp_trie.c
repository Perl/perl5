/*
 *      ...for the Ents loved the great trees;
 *      and the wild woods, and the slopes of the high hills...
 *              --Treebeard
 *
 *     [p.480 of _The Lord of the Rings_, III/iv: "Treebeard"]
 */

#ifdef PERL_EXT_RE_BUILD
#include "re_top.h"
#endif

#include "EXTERN.h"
#define PERL_IN_REGEX_ENGINE
#define PERL_IN_REGCOMP_ANY
#define PERL_IN_REGCOMP_TRIE_C
#include "perl.h"

#ifdef PERL_IN_XSUB_RE
#  include "re_comp.h"
#else
#  include "regcomp.h"
#endif

#include "invlist_inline.h"
#include "unicode_constants.h"
#include "regcomp_internal.h"

/* During construction each state's transitions are kept in a sorted list.
 * Element zero is a header, not a transition.  The header's octet field is
 * the next insertion position, so transitions occupy elements 1 through
 * octet - 1; its newstate field is the allocated capacity. */
#define TRIE_LIST_HEAD(state)      (trie->states[state].trans.list[0])
#define TRIE_LIST_ITEM(state, transition_index) \
    (trie->states[state].trans.list[transition_index])
#define TRIE_LIST_CUR(state)       (TRIE_LIST_HEAD(state).octet)
#define TRIE_LIST_LEN(state)       (TRIE_LIST_HEAD(state).newstate)
#define TRIE_LIST_USED(state)      (trie->states[state].trans.list       \
                                    ? TRIE_LIST_CUR(state) - 1           \
                                    : 0)

#ifndef RE_PREFER_LONG_TRIE
#  define RE_PREFER_LONG_TRIE 0
#endif


static U8
S_select_trie_op(pTHX_ const Size_t trie_room, const U32 needed_next)
{
    assert(needed_next <= U32_MAX);

    if (RE_PREFER_LONG_TRIE || needed_next > U16_MAX) {
        if (trie_room >= sizeof(tregnode_LTRIE)) {
            return LTRIE;
        }
        if (needed_next <= U16_MAX && trie_room >= sizeof(tregnode_TRIE)) {
            return TRIE;
        }
    }
    else {
        if (trie_room >= sizeof(tregnode_TRIE)) {
            return TRIE;
        }
        if (trie_room >= sizeof(tregnode_LTRIE)) {
            return LTRIE;
        }
    }

    return 0;
}


#ifdef DEBUGGING

static void
S_dump_trie_char(pTHX_ const reg_trie_data *trie, U32 octet,
                 const int colwidth)
{
    octet = (U8)octet;

    PERL_UNUSED_VAR(trie);
    if (isPRINT_A(octet) && octet != ' ' && octet != '\\')
        re_printf("%*c", colwidth, (int)octet);
    else {
        re_printf("%*.*X", colwidth, 2, (unsigned)octet);
    }
}

/*
   dump_trie(trie)
   dump_trie_interim_list(trie,next_alloc)

   These routines dump out a trie in a somewhat readable format.
   The _interim_ variants are used for debugging the interim
   tables that are used to generate the final compressed
   representation which is what dump_trie expects.

   Part of the reason for their existence is to provide a form
   of documentation as to how the different representations function.

*/

/*
  Dumps the final compressed table form of the trie to Perl_debug_log.
  Used for debugging make_trie().
*/

static void
S_dump_trie(pTHX_ const struct reg_trie_data_ *trie, U32 depth)
{
    PERL_ARGS_ASSERT_DUMP_TRIE;

    U32 state;
    const int colwidth = 4;
    U32 word;
    U8 debug_bitmap[ANYOF_BITMAP_SIZE];
    DECLARE_AND_GET_RE_DEBUG_FLAGS;

    /* Reconstruct the set of octets used by the executable trie for the
     * diagnostic layout.  This is debug output only; the trie has no stored
     * start bitmap. */
    Zero(debug_bitmap, sizeof(debug_bitmap), U8);
    for (state = trie->startstate; state < trie->statecount; state++) {
        const U32 base = trie->states[state].trans.base;
        U32 octet;

        if (!base)
            continue;
        for (octet = 0; octet < TRIE_ALPHABET_SIZE; octet++) {
            const U32 slot = base + octet;
            if (slot < trie->lasttrans
                    && trie->trans[slot].check == state)
                BITMAP_BYTE(debug_bitmap, octet) |= ANYOF_BIT((U8)octet);
        }
    }

    re_indentf("Char : %-6s%-6s%-4s ",
        depth+1, "Match","Base","Ofs" );

    for( state = 0 ; state < TRIE_ALPHABET_SIZE ; state++ ) {
        if (!BITMAP_TEST(debug_bitmap, state))
            continue;
        S_dump_trie_char(aTHX_ trie, state, colwidth);
    }
    re_printf("\n");
    re_indentf("State|-----------------------", depth+1);

    for( state = 0 ; state < TRIE_ALPHABET_SIZE ; state++ )
        if (BITMAP_TEST(debug_bitmap, state))
            re_printf("%.*s", colwidth, "--------");
    re_printf("\n");

    /* Prefix extraction leaves the old prefix states in the table, but the
     * executable trie begins at startstate.  Dump only the executable part. */
    for( state = trie->startstate ; state < trie->statecount ; state++ ) {
        const U32 base = trie->states[ state ].trans.base;

        re_indentf("#%4" U32Xf "|", depth+1, state);

        if ( trie->states[ state ].wordnum ) {
            re_printf(" W%4" U32Xf, trie->states[ state ].wordnum );
        } else {
            re_printf("%6s", "" );
        }

        re_printf(" @%4" U32Xf " ", base );

        if ( base ) {
            U32 ofs = 0;

            while (base + ofs < trie->lasttrans
                   && trie->trans[base + ofs].check != state)
                    ofs++;

            re_printf("+%2" U32Xf "[ ", ofs);

            for ( ofs = 0 ; ofs < TRIE_ALPHABET_SIZE ; ofs++ ) {
                if (!BITMAP_TEST(debug_bitmap, ofs))
                    continue;
                if (base + ofs < trie->lasttrans
                        && trie->trans[base + ofs].check == state)
                {
                   re_printf("%*" U32Xf, colwidth,
                    trie->trans[base + ofs].next
                   );
                } else {
                    re_printf("%*s", colwidth,"   ." );
                }
            }

            re_printf("]");

        }
        re_printf("\n" );
    }
    re_indentf("word_info N:(prev,len)=",
                                depth);
    for (word = 1; word <= trie->wordcount; word++) {
        re_printf(" %" U32uf ":(%" U32uf ",%" U32uf ")",
            word, trie->wordinfo[word].prev,
            trie->wordinfo[word].len);
    }
    re_printf("\n" );
}
/*
  Dumps a fully constructed but uncompressed trie in list form.
  List tries are used for construction with the fixed 256-octet alphabet.
  Used for debugging make_trie().
*/
static void
S_dump_trie_interim_list(pTHX_ const struct reg_trie_data_ *trie,
                         U32 next_alloc, U32 depth)
{
    PERL_ARGS_ASSERT_DUMP_TRIE_INTERIM_LIST;

    U32 state;
    const int colwidth = 4;
    DECLARE_AND_GET_RE_DEBUG_FLAGS;

    /* print out the table precompression.  */
    re_indentf("State :Word | Transition Data\n",
            depth+1 );
    re_indentf("%s",
            depth+1, "------:-----+-----------------\n" );

    for( state = 1; state < next_alloc; state++ ) {
        /* The first list element is the header; transition_index addresses
         * the transitions. */
        U32 transition_index;

        re_indentf(" %4" U32Xf " :",
            depth+1, state  );
        if ( ! trie->states[ state ].wordnum ) {
            re_printf("%5s| ","");
        } else {
            re_printf("W%4" U32xf "| ",
                trie->states[ state ].wordnum
            );
        }
        for (transition_index = 1;
             transition_index <= TRIE_LIST_USED(state);
             transition_index++) {
            const U32 octet = TRIE_LIST_ITEM(state, transition_index).octet;
            if (octet <= U8_MAX && isPRINT_A((U8)octet)
                    && octet != ' ' && octet != '\\' && octet != '\'') {
                re_printf(" '%c'", (int)octet);
            } else {
                re_printf("%*.*X", colwidth, 2, (unsigned)octet);
            }
            re_printf("=%4" U32Xf " | ",
                      TRIE_LIST_ITEM(state, transition_index).newstate);
            if (!(transition_index % 10))
                re_printf("\n%*s| ",
                    (int)((depth * 2) + 14), "");
        }
        re_printf("\n");
    }
}

static void
S_dump_trie_physical_char(pTHX_ U32 octet)
{
    octet = (U8)octet;

    if (isPRINT_A(octet) && octet != ' ' && octet != '\\' && octet != '\'')
        re_printf(" '%c'", (int)octet);
    else
        re_printf("  %02X", (unsigned)octet);
}

static void
S_dump_trie_physical(pTHX_ const struct reg_trie_data_ *trie,
                     U32 physical, U32 depth)
{
    U32 slot;
    PERL_ARGS_ASSERT_DUMP_TRIE_PHYSICAL;

    re_indentf("Physical transitions:\n", depth+1);
    re_indentf("Physical| State | Word  | Base  | Ofs | Char | Next\n", depth+1);
    re_indentf("--------+-------+-------+-------+-----+------+-----\n", depth+1);
    for (slot = 0; slot < physical; slot++) {
        const reg_trie_trans * const trans = trie->trans + slot;
        if (!trans->next)
            continue;
        {
            const U32 state = trans->check;
            const U32 octet = slot - trie->states[state].trans.base;
            re_indentf("%8" U32Xf "| #%4" U32Xf " |",
                       depth+1,
                       slot,
                       state);
            if (trie->states[state].wordnum)
                re_printf(" W%4" U32uf " |", trie->states[state].wordnum);
            else
                re_printf("       |");
            re_printf(" @%4" U32Xf " | +%02" U32Xf " |",
                      trie->states[state].trans.base,
                      octet);
            re_printf(" ");
            S_dump_trie_physical_char(aTHX_ octet);
            re_printf(" | %4" U32Xf, trans->next);
            if (!trie->states[trans->next].trans.base
                    && trie->states[trans->next].wordnum)
                re_printf(" (W%" U32uf ")",
                          trie->states[trans->next].wordnum);
            re_printf("\n");
        }
    }
}

#endif


/* make_trie(startbranch,first,last,tail,word_count,octet_count,flags,depth)
  startbranch: the first branch in the whole branch sequence
  first      : start branch of sequence of branch-exact nodes.
               May be the same as startbranch
  last       : Thing following the last branch.
               May be the same as tail.
  tail       : item following the branch sequence
  word_count : words in the sequence
  flags      : currently the OP() type we will be building one of /EXACT(|F|FA|FU|FU_SS|L|FLU8)/
  depth      : indent depth

Inplace optimizes a sequence of 2 or more Branch-Exact nodes into a TRIE node.

A trie is an N'ary tree where the branches are determined by digital
decomposition of the key. IE, at the root node you look up the 1st character and
follow that branch.  Repeat until you find the end of the branches. Nodes can
be marked as "accepting" meaning they represent a complete word. Eg:

  /he|she|his|hers/

would convert into the following structure. Numbers represent states; letters
following numbers represent valid transitions on the letter from that state.
If the number is in square brackets it represents an accepting state,
otherwise it will be in parenthesis.

      +-h->+-e->[3]-+-r->(8)-+-s->[9]
      |    |
      |   (2)
      |    |
     (1)   +-i->(6)-+-s->[7]
      |
      +-s->(3)-+-h->(4)-+-e->[5]

      Accept Word Mapping: 3 => 1 (he), 5 => 2 (she), 7 => 3 (his), 9 => 4 (hers)

This shows that when matching against the string 'hers' we will begin at state 1
read 'h' and move to state 2, read 'e' and move to state 3 which is accepting,
then read 'r' and go to state 8 followed by 's' which takes us to state 9 which
is also accepting. Thus we know that we can match both 'he' and 'hers' with a
single traverse. We store a mapping from accepting to state to which word was
matched, and then when we have multiple possibilities we try to complete the
rest of the regex in the order in which they occurred in the alternation.

The only prior NFA like behaviour that would be changed by the TRIE support is
the silent ignoring of duplicate alternations which are of the form:

 / (DUPE|DUPE) X? (?{ ... }) Y /x

Thus EVAL blocks following a trie may be called a different number of times with
and without the optimisation. With the optimisations dupes will be silently
ignored. This inconsistent behaviour of EVAL type nodes is well established as
the following demonstrates:

 'words'=~/(word|word|word)(?{ print $1 })[xyz]/

which prints out 'word' three times, but

 'words'=~/(word|word|word)(?{ print $1 })S/

which doesnt print it out at all. This is due to other optimisations kicking in.

Example of what happens on a structural level:

The regexp /(ac|ad|ab)+/ will produce the following debug output:

   1: CURLYM[1] {1,32767}(18)
   5:   BRANCH(8)
   6:     EXACT <ac>(16)
   8:   BRANCH(11)
   9:     EXACT <ad>(16)
  11:   BRANCH(14)
  12:     EXACT <ab>(16)
  16:   SUCCEED(0)
  17:   NOTHING(18)
  18: END(0)

This would be optimizable with startbranch = 5, first = 5, last = 16, tail = 16
and should turn into:

   1: CURLYM[1] {1,32767}(18)
   5:   TRIE(16)
        [Words:3 Chars Stored:6 Unique Chars:4 States:5 NCP:1]
          <ac>
          <ad>
          <ab>
  16:   SUCCEED(0)
  17:   NOTHING(18)
  18: END(0)

Cases where tail != last would be like /(?foo|bar)baz/:

   1: BRANCH(4)
   2:   EXACT <foo>(8)
   4: BRANCH(7)
   5:   EXACT <bar>(8)
   7: TAIL(8)
   8: EXACT <baz>(10)
  10: END(0)

which would be optimizable with startbranch = 1, first = 1, last = 7, tail = 8
and would end up looking like:

    1: TRIE(8)
      [Words:2 Chars Stored:6 Unique Chars:5 States:7 NCP:1]
        <foo>
        <bar>
   7: TAIL(8)
   8: EXACT <baz>(10)
  10: END(0)

    d = uv_to_utf8(d, uv);

is the recommended Unicode-aware way of saying

    *(d++) = uv;
*/

/* These node types contain UTF-8 source octets even when the pattern itself
 * is not marked UTF-8.  Ordinary non-UTF-8 nodes contain native octets; they
 * must not be identified as UTF-8 merely because their octets happen to form
 * a valid UTF-8 sequence. */
#define TRIE_SOURCE_UTF8(noper)                                             \
    (UTF || OP(noper) == EXACT_REQ8 || OP(noper) == EXACT_NF_REQ8          \
        || OP(noper) == EXACTFU_REQ8 || OP(noper) == EXACTL                 \
        || OP(noper) == EXACTFLU8)

PERL_STATIC_INLINE void
S_trie_list_push(reg_trie_data *trie, const U32 state, const U32 octet,
                 const U32 newstate, const U32 position)
{
    /* Element zero is the list header, not a transition.  Its octet field
     * stores the next insertion position (one past the last transition),
     * while newstate stores the allocated capacity.  Transition records
     * occupy elements 1 through octet - 1 and remain sorted by octet. */
    reg_trie_trans_le *list = trie->states[state].trans.list;
    const U32 used = list[0].octet;

    if (used >= list[0].newstate) {
        const U32 new_len = list[0].newstate * 2;
        Renew(list, new_len, reg_trie_trans_le);
        trie->states[state].trans.list = list;
        list[0].newstate = new_len;
    }

    /* Appending is the common fast path; an insertion before the end also
     * has to move the later transition records out of the way. */
    if (position < used)
        Move(&list[position], &list[position + 1], used - position,
             reg_trie_trans_le);
    list[position].octet = octet;
    list[position].newstate = newstate;
    list[0].octet++;
}

PERL_STATIC_INLINE void
S_trie_list_new(reg_trie_data *trie, const U32 state)
{
    /* These lists exist only while the trie is being constructed.  They use
     * the ordinary allocator and are released after the lists are packed
     * into trie->trans; the persistent trie arrays use the shared allocator. */
    /* Allocate initial storage for this state's transition list.  The
     * length is measured in transitions, not octets: it is the number of
     * transition records we can add before the list must be resized.  Most
     * states in a trie have only one transition, and only a few states have
     * several; when there is a branching state it is very often the first
     * state.  Give that state more room up front, while keeping later sparse
     * states cheap to create. */
    const U32 initial_len = (state == 1) ? 16 : 4;
    Newx(trie->states[state].trans.list, initial_len, reg_trie_trans_le);
    trie->states[state].trans.list[0].octet = 1;
    trie->states[state].trans.list[0].newstate = initial_len;
}

PERL_STATIC_INLINE void
S_trie_list_transition(pTHX_ reg_trie_data *trie, U32 *state, const U32 octet,
                       U32 *next_alloc, U32 *state_capacity,
                       U32 **prev_states, STRLEN *transition_count)
{
    U32 check;
    U32 newstate = 0;
    reg_trie_trans_le *list;
    const U32 current_state = *state;

    if (!trie->states[current_state].trans.list)
        S_trie_list_new(trie, current_state);
    list = trie->states[current_state].trans.list;

    for (check = 1; check <= list[0].octet - 1; check++) {
        if (list[check].octet == octet) {
            newstate = list[check].newstate;
            break;
        }
        if (list[check].octet > octet)
            break;
    }
    if (!newstate) {
        if (*next_alloc >= *state_capacity) {
            const U32 old_capacity = *state_capacity;
            *state_capacity *= 2;
            trie->states = (reg_trie_state *)
                PerlMemShared_realloc(trie->states,
                                      *state_capacity * sizeof(reg_trie_state));
            Renew(*prev_states, *state_capacity, U32);
            Zero(trie->states + old_capacity,
                 *state_capacity - old_capacity, reg_trie_state);
            Zero(*prev_states + old_capacity,
                 *state_capacity - old_capacity, U32);
        }
        newstate = (*next_alloc)++;
        (*prev_states)[newstate] = current_state;
        if (!TRIE_LIST_USED(current_state)) {
            trie->states[current_state].min_octet = (U8)octet;
            trie->states[current_state].max_octet = (U8)octet;
        }
        else {
            if (octet < trie->states[current_state].min_octet)
                trie->states[current_state].min_octet = (U8)octet;
            if (octet > trie->states[current_state].max_octet)
                trie->states[current_state].max_octet = (U8)octet;
        }
        S_trie_list_push(trie, current_state, octet, newstate, check);
        (*transition_count)++;
    }
    *state = newstate;
}

PERL_STATIC_INLINE U32
S_trie_trans_state(const reg_trie_data *trie, const U32 state,
                   const U32 base, const U32 octet, const U32 special)
{
    /* The packed table stores a transition at base + octet.
     * The check field confirms that the physical slot belongs to this state.
     * During Aho-Corasick construction, special is the fallback transition
     * used when the lookup is performed from the root state. */
    if (!base)
        return state == 1 ? special : 0;

    const U32 index = base + octet;
    return state == trie->trans[index].check
        ? trie->trans[index].next
        : state == 1 ? special : 0;
}


I32
Perl_make_trie(pTHX_ RExC_state_t *pRExC_state, regnode *startbranch,
                  regnode *first, regnode *last, regnode *tail,
                  U32 word_count, STRLEN octet_count, U32 flags, U32 depth)
{
    PERL_ARGS_ASSERT_MAKE_TRIE;

    /* Scan the source words and construct the trie in one pass. */
    reg_trie_data *trie;
    regnode *cur;
    STRLEN len = 0;
    UV uvc = 0;
    U32 curword = 0;
    U32 last_jump_word = 0;
    U32 latin1_word_count = 0;
    U32 next_alloc = 0;
    U32 state_capacity = 0;
    regnode *jumper = NULL;
    regnode *nextbranch = NULL;
    regnode *lastbranch = NULL;
    regnode *convert = NULL;
    /* Temporary predecessor links.  Once the list representation has been
     * compressed, these links are used to reconstruct the wordinfo[].prev
     * chains for words which end at the same or an earlier state. */
    U32 *prev_states;
    /* A non-NULL folder identifies a folded trie and also means that its
     * transitions must use the processed UTF-8 representation. */
    const U8 * folder = NULL;
    /* Every trie transition is an octet.  In raw mode, native source octets
     * are used directly.  In processed mode, source codepoints are encoded
     * as UTF-8 octets before entering the trie.  Invariant codepoints have
     * the same representation in both modes; awkward and high codepoints
     * require processed mode. */
    bool trie_needs_codepoint_processing;
    bool unsafe_prefix[256] = { FALSE };

    /* Store the trie and, in debugging builds, its word list. */
#ifdef DEBUGGING
    const U32 data_slot = reg_add_data( pRExC_state, STR_WITH_LEN("ta"));
    AV *trie_words = NULL;
#else
    const U32 data_slot = reg_add_data( pRExC_state, STR_WITH_LEN("t"));
    STRLEN trie_charcount = 0;
#endif
    DECLARE_AND_GET_RE_DEBUG_FLAGS;

#ifndef DEBUGGING
    PERL_UNUSED_ARG(depth);
#endif
    switch (flags) {
        case EXACT: case EXACT_REQ8: case EXACT_NF: case EXACT_NF_REQ8:
        case EXACTL: break;
        case EXACTFAA:
        case EXACTFUP:
        case EXACTFU:
        case EXACTFLU8:
            folder = PL_fold_latin1;
            break;
        case EXACTF:  folder = PL_fold; break;
        default: croak("panic! In trie construction, unknown node type %u %s", (unsigned) flags, REGNODE_NAME(flags) );
    }

    /* Trie data is immutable after compilation and is shared by cloned
     * regexes through refcounting.  Allocate the trie and its persistent
     * storage from the shared allocator, and use PerlMemShared_realloc() and
     * PerlMemShared_free() for it; pregfree() releases it only when the last
     * regex reference disappears. */
    trie = (reg_trie_data *) PerlMemShared_calloc( 1, sizeof(reg_trie_data) );
    trie->refcount = 1;
    trie->startstate = 1;
    trie->wordcount = word_count;
    trie->prop_flags = folder == NULL
        ? 0
        : folder == PL_fold
            ? TRIE_FOLD_NATIVE
            : TRIE_FOLD_UNICODE;
    RExC_rxi->data->data[ data_slot ] = (void*)trie;
#ifdef DEBUGGING
    /* The compiler can return early if no replacement node fits.  Install
     * the optional word-list slot before that can happen, so regex cleanup
     * never sees an uninitialised data pointer. */
    RExC_rxi->data->data[ data_slot + TRIE_WORDS_OFFSET ] = NULL;
#endif
    trie->wordinfo = (reg_trie_wordinfo *) PerlMemShared_calloc(
                       trie->wordcount+1, sizeof(reg_trie_wordinfo));

#ifdef DEBUGGING
    /* Allocate the optional word list only while regex debugging is enabled. */
    DEBUG_r({
        trie_words = newAV();
    });

    DEBUG_TRIE_COMPILE_r({
        re_indentf(
          "make_trie start == %d, first == %d, last == %d, tail == %d depth = %d\n",
        depth+1,
          REG_NODE_NUM(startbranch), REG_NODE_NUM(first),
          REG_NODE_NUM(last), REG_NODE_NUM(tail), (int)depth);
    });
#endif

   /* Find the node we are going to overwrite */
    if ( first == startbranch && OP( last ) != BRANCH ) {
        /* whole branch chain */
        convert = first;
    } else {
        /* branch sub-chain */
        convert = REGNODE_AFTER( first );
    }
    /* Jump offsets are recorded relative to this location.  Prefix
     * extraction may move the trie, in which case jump_correction rebases
     * them. */
    regnode * const jump_base = convert;

    /* State zero is reserved as the sentinel; state one is the root, and
     * next_alloc always names the next state to allocate. */
    /* The list compiler performs source analysis and transition-list
     * construction in one pass.  The larger of the word and octet counts is
     * a useful initial estimate: common prefixes reduce the number of states,
     * while UTF-8 expansion and folding can increase it.  State storage
     * therefore grows on demand when the estimate is low. */
    state_capacity = MAX(word_count, octet_count) + 2;
    if (state_capacity < 16)
        state_capacity = 16;
    trie_needs_codepoint_processing = folder != NULL;

    /*
        We construct every trie using an array of transition lists.  Once
        construction is complete, the list representation is converted into
        the compressed transition form used by regexec.c.

    */


    Newx(prev_states, state_capacity, U32);
    prev_states[1] = 0;

    {
        /*
            Array Of Lists Representation

            Each state will be represented by a list of octet:state records
            (reg_trie_trans_le) the first such element holds the CUR and LEN
            points of the allocated array. (See defines above).

            We build the initial structure using the lists, and then convert
            it into the compressed table form which allows faster lookups
            (but cant be modified once converted).
        */

        /* TRIE_CHARCOUNT counts source characters for diagnostics.  This
         * count is different from transition_count, which counts distinct
         * list transitions and provides the initial packed-table estimate. */
        STRLEN transition_count = 1;

        DEBUG_TRIE_COMPILE_MORE_r( re_indentf("Compiling trie using list compiler\n",
            depth+1));

        trie->states = (reg_trie_state *)
            PerlMemShared_calloc( state_capacity,
                                  sizeof(reg_trie_state) );
        S_trie_list_new(trie, 1);
        next_alloc = 2;

        for ( cur = first ; cur < last ; cur = regnext( cur ) ) {

            regnode *noper   = REGNODE_AFTER( cur );
            U32 state        = 1;         /* required init */
            U32 wordlen      = 0;         /* required init */
            int foldlen      = 0;
            bool word_is_latin1 = TRUE;
            STRLEN minchars  = 0;
            STRLEN maxchars  = 0;
            lastbranch = cur;

            if (OP(noper) == NOTHING) {
                regnode *noper_next= regnext(noper);
                if (noper_next < tail)
                    noper = noper_next;
                /* we will undo this assignment if noper does not
                 * point at a trieable type in the else clause of
                 * the following statement. */
            }

            if (    noper < tail
                && TRIE_TYPE(flags)
                && TRIE_COMPATIBLE_TYPE(TRIE_TYPE(flags),
                                        TRIE_TYPE(OP(noper)))
                   == TRIE_TYPE(flags))
            {
                const U8 *uc= (U8*)STRING(noper);
                const U8 *e= uc + STR_LEN(noper);

                bool is_utf8 = TRIE_SOURCE_UTF8(noper);

                for ( ; uc < e ; uc += len ) {
                    if (is_utf8 && folder == NULL) {
                        const U8 *bp;
                        const U8 * const ep = uc + UTF8SKIP(uc);

                        /* An un-folded UTF-8 source word is already in the
                         * representation used by the trie.  Avoid decoding
                         * and re-encoding it; UTF8SKIP is sufficient here
                         * because compiled pattern strings are well formed. */
                        len = (STRLEN)(ep - uc);
                        wordlen++;
                        minchars++;
                        maxchars++;
                        TRIE_CHARCOUNT(trie)++;

                        if (len == 1) {
                            trie->prop_flags |= TRIE_CP_INVARIANT;
                        }
                        else if (UTF8_IS_ABOVE_LATIN1(*uc)) {
                            trie->prop_flags |= TRIE_CP_HIGH;
                            trie_needs_codepoint_processing = true;
                            word_is_latin1 = FALSE;
                        }
                        else {
                            trie->prop_flags |= TRIE_CP_AWKWARD;
                            trie_needs_codepoint_processing = true;
                        }

                        for (bp = uc; bp < ep; bp++)
                            S_trie_list_transition(aTHX_ trie, &state, *bp,
                                                    &next_alloc, &state_capacity,
                                                    &prev_states, &transition_count);
                        continue;
                    }

                    wordlen++;
                    if (is_utf8) {
                        /* If it is UTF then it is either already folded, or
                         * does not need folding. */
                        uvc = valid_utf8_to_uv((const U8 *)uc, &len);
                    }
                    else if (folder == PL_fold_latin1) {
                        /* This folder implies Unicode rules, which in the
                         * range expressible by not UTF is the lower case,
                         * with the two exceptions, one of which should have
                         * been taken care of before calling this. */
                        assert(*uc != LATIN_SMALL_LETTER_SHARP_S);
                        uvc = toLOWER_L1(*uc);
                        if (UNLIKELY(uvc == MICRO_SIGN))
                            uvc = GREEK_SMALL_LETTER_MU;
                        len = 1;
                    }
                    else {
                        /* Raw data, will be folded later if needed. */
                        uvc = (U32)*uc;
                        len = 1;
                    }
                    /* An input character can fold to several source
                     * characters. Do not extract a prefix ending inside
                     * that fold, including overlapping folds in "sss". */
                    if (folder && UTF && wordlen < 256) {
                        const STRLEN folded_octets
                            = is_MULTI_CHAR_FOLD_utf8_safe(uc, e);
                        if (folded_octets) {
                            const U32 folded_chars
                                = is_THREE_CHAR_FOLD_HEAD_utf8_safe(
                                    uc, uc + folded_octets)
                                ? 3 : 2;
                            for (U32 i = 1; i < folded_chars
                                    && wordlen - 1 + i < 256; i++)
                                unsafe_prefix[wordlen - 1 + i] = TRUE;
                        }
                    }
                    TRIE_CHARCOUNT(trie)++;

                    /* YJO: KHW says that we dont need a NATIVE_TO_UNI() on uvc here */
                    if (UVCHR_IS_INVARIANT(uvc))
                        trie->prop_flags |= TRIE_CP_INVARIANT;
                    else if (uvc < 256) {
                        trie->prop_flags |= TRIE_CP_AWKWARD;
                        trie_needs_codepoint_processing = true;
                    }
                    else {
                        trie->prop_flags |= TRIE_CP_HIGH;
                        trie_needs_codepoint_processing = true;
                        word_is_latin1 = FALSE;
                    }

                    /* The trie contains every character in the folded
                     * representation, so maxchars counts each character
                     * visited here.  A multi-character fold can make the
                     * actual match longer than the source word. */
                    maxchars++;
                    if (folder == NULL) {
                        minchars++;
                    }
                    else if (foldlen > 0) {
                        /* The remaining characters of a multi-character
                         * fold are represented in the trie, but they do not
                         * consume additional source characters. */
                        foldlen -= (UTF) ? UTF8SKIP(uc) : 1;
                    }
                    else {
                        minchars++;
                        /* Count the first character of a fold normally, then
                         * suppress the additional folded characters from the
                         * minimum.  foldlen is measured in source octets. */
                        if (UTF) {
                            if ((foldlen = is_MULTI_CHAR_FOLD_utf8_safe(uc, e)))
                                foldlen -= UTF8SKIP(uc);
                        }
                        else if ((foldlen = is_MULTI_CHAR_FOLD_latin1_safe(uc, e)))
                            foldlen--;
                    }

                    if ( trie_needs_codepoint_processing ) {
                        const U8 *bp;
                        const U8 *ep;
                        /* Extended codepoints may require more than the
                         * four octets needed for Unicode scalar values, so
                         * this must use UTF8_MAXBYTES rather than
                         * MAX_UNICODE_UTF8_BYTES.  The extra octet is for
                         * the terminating NUL expected by the encoder. */
                        U8 encoded[UTF8_MAXBYTES + 1];

                        if (!is_utf8 && FITS_IN_8_BITS(uvc)) {
                            const native_octet_utf8_t octet
                                = PL_native_octet_utf8[(U8)uvc];
                            encoded[0] = (U8)octet;
                            encoded[1] = (U8)(octet >> 8);
                            bp = encoded;
                            ep = bp + (octet > 0xFF ? 2 : 1);
                        }
                        else {
                            /* YJO: KHW says this should not be NATIVE_TO_UNI(uvc) */
                            ep = uv_to_utf8_flags(encoded, uvc, 0);
                            bp = encoded;
                        }

                        for ( ; bp < ep; bp++)
                            S_trie_list_transition(aTHX_ trie, &state, *bp,
                                                    &next_alloc, &state_capacity,
                                                    &prev_states, &transition_count);
                    } else {
                        S_trie_list_transition(aTHX_ trie, &state, uvc,
                                                &next_alloc, &state_capacity,
                                                &prev_states, &transition_count);
                    }
                }
            } else {
                /* If we end up here it is because we skipped past a NOTHING, but did not end up
                 * on a trieable type. So we need to reset noper back to point at the first regop
                 * in the branch before we record the word
                */
                noper = REGNODE_AFTER(cur);
            }
            if (cur == first) {
                trie->minlen = minchars;
                trie->maxlen = maxchars;
            }
            else {
                /* The same piece of a pattern could alter both minlen and maxlen.
                 * For example, in /(?iu)(?:AASAS|SSASSA.../
                 *     AASAS first gives us minlen == maxlen == 5
                 *     SSASSA could be 4, 5, or 6 characters, so minlen drops to
                 *         4 and maxlen increases to 6. */
                if (minchars < trie->minlen)
                    trie->minlen = minchars;
                if (maxchars > trie->maxlen)
                    trie->maxlen = maxchars;
            }
            {
                U32 dupe = trie->states[state].wordnum;
                regnode * const noper_next = regnext(noper);

                DEBUG_r({
                    /* Store the word for dumping. */
                    SV *tmp;
                    if (OP(noper) != NOTHING)
                        tmp = newSVpvn_utf8(STRING(noper), STR_LEN(noper), UTF);
                    else
                        tmp = newSVpvn_utf8("", 0, UTF);
                    av_push_simple(trie_words, tmp);
                });

                curword++;
                assert(curword <= word_count);
                if (word_is_latin1)
                    latin1_word_count++;
                trie->wordinfo[curword].prev = 0;
                trie->wordinfo[curword].len = wordlen;
                trie->wordinfo[curword].u.accept = state;

                /* If this branch continues past its exact node, preserve the
                 * continuation and the capture-state values associated with
                 * the branch.  Replacing the branch chain with one trie node
                 * would otherwise discard that control-flow information. */
                if (noper_next < tail) {
                    if (!trie->jump) {
                        trie->jump = (TRIE_JUMP_TYPE *)
                            PerlMemShared_calloc(word_count + 1,
                                                 sizeof(TRIE_JUMP_TYPE));
                        trie->j_before_paren = (U16 *)
                            PerlMemShared_calloc(word_count + 1, sizeof(U16));
                        trie->j_after_paren = (U16 *)
                            PerlMemShared_calloc(word_count + 1, sizeof(U16));
                    }
                    assert(noper_next > convert);
                    assert(curword <= word_count);
                    assert(!trie->jump[curword]);
                    assert((noper_next - convert) >= 0);
                    assert((noper_next - convert) <= TRIE_JUMP_TYPE_MAX);
                    trie->jump[curword] = noper_next - convert;
                    trie->j_before_paren[curword] = BRANCH_CAPTURE_FLOOR(cur);
                    trie->j_after_paren[curword] = BRANCH_LAST_CAPTURE(cur);

                    /* Link the preceding plain words to this continuation.
                     * Study limits each trie to U16_MAX words. */
                    assert(curword <= U16_MAX);
                    for (U32 w = last_jump_word + 1; w < curword; w++)
                        trie->j_after_paren[w] = (U16)curword;
                    last_jump_word = curword;
                    if (!jumper)
                        jumper = noper_next;
                    if (!nextbranch)
                        nextbranch = regnext(cur);
                }
                else if (trie->jump) {
                    trie->j_before_paren[curword] = (U16)last_jump_word;
                }

                if (dupe) {
                    /* It's a duplicate.  Pre-insert it into the
                     * wordinfo[].prev chain so duplicate words appear in
                     * the chain when it is linked below. */
                    trie->wordinfo[curword].prev = trie->wordinfo[dupe].prev;
                    trie->wordinfo[dupe].prev = curword;
                }
                else {
                    trie->states[state].wordnum = curword;
                }
            }

        } /* end list construction */

        /* If every stored literal needs a codepoint unavailable in a
         * non-UTF-8 target, the AC node cannot match that target at all. */
        if ((flags == EXACT || flags == EXACT_REQ8)
            && curword == word_count && !latin1_word_count)
            trie->prop_flags |= TRIE_CP_NO_LATIN1_WORDS;

        /* The list pass has also completed the source analysis. */
        trie->before_paren = BRANCH_CAPTURE_FLOOR(first);

        trie->after_paren = BRANCH_LAST_CAPTURE(lastbranch);
        DEBUG_TRIE_COMPILE_r(
            re_indentf(
                    "TRIE(%s): W:%d C:%d Uq:%d Min:%d Max:%d\n",
                    depth+1,
                    ( trie_needs_codepoint_processing ? "PROCESSED" : "RAW" ), (int)word_count,
                    (int)TRIE_CHARCOUNT(trie), TRIE_ALPHABET_SIZE,
                    (int)trie->minlen, (int)trie->maxlen )
        );

        /* next alloc is the NEXT state to be allocated */
        trie->statecount = next_alloc;
        trie->states = (reg_trie_state *)
            PerlMemShared_realloc( trie->states,
                                   next_alloc
                                   * sizeof(reg_trie_state) );

        /* and now dump it out before we compress it */
        DEBUG_TRIE_COMPILE_MORE_r(dump_trie_interim_list(trie, next_alloc,
                                                         depth+1)
        );

        /* The list compiler has counted each distinct transition.  The flat
         * table has an unused slot zero, so this is the ideal number of
         * occupied entries.  The table itself may need more physical slots
         * because a state's octet range can contain holes.
         *
         * This is the base/check trie/DFA table described in Aho, Sethi,
         * and Ullman's Compilers: Principles, Techniques, and Tools,
         * commonly called the Red Dragon Book.  That presentation permits
         * negative offsets.  We reserve slot zero and require p >= 1 instead.
         *
         * Each state has offset data in trans.base.  If p is the physical
         * table slot representing octet zero for that state, base is p.  The
         * transition for input octet c is at trans[base + c].
         *
         * Each reg_trie_trans entry has next and check data.  next is the
         * destination state.  check is the state which owns the physical
         * slot.  A lookup is a transition only when check matches the current
         * state.  The compiler can therefore overlap state frames.  It only
         * assigns actual transitions to unoccupied slots, while a lookup into
         * another state's slot fails its check.
         *
         * Slot zero is reserved.  The root state has p == 1, so it has a
         * complete octet frame at slots 1 through 256.  Other states have
         * p >= 1 and can use empty slots from that frame.  Their unpopulated
         * frame slots can overlap transitions owned by earlier states.
         *
         * table_highwater records the packed portion of the table.
         * safe_highwater records one past every possible octet lookup.  It
         * reaches at least base + TRIE_ALPHABET_SIZE for every state, so the
         * matching loops do not need minimum, maximum, or bounds checks.
         * Newly allocated slots are zeroed, making every unowned lookup a
         * failed transition.
         */
#ifdef DEBUGGING
        const STRLEN ideal_transition_count = transition_count - 1;
#endif
        /* Allow roughly 20% slack.  The root state needs one complete octet
         * frame, and sparse frames can still expand the table. */
        STRLEN transition_capacity = transition_count + transition_count / 5;
        if (transition_capacity < TRIE_ALPHABET_SIZE + 1)
            transition_capacity = TRIE_ALPHABET_SIZE + 1;
        trie->trans = (reg_trie_trans *)
            PerlMemShared_calloc( transition_capacity,
                                  sizeof(reg_trie_trans) );
        {
            U32 state;
            /* Slot zero is reserved.  The root state starts at slot one, so
             * its complete octet frame occupies slots 1 through 256.  Other
             * states can reuse its empty slots. */
            U32 table_highwater = TRIE_ALPHABET_SIZE + 1;
            U32 safe_highwater = TRIE_ALPHABET_SIZE + 1;
            U32 next_hole = 1;

            if (trie->states[1].trans.list) {
                const U32 used = TRIE_LIST_USED(1);
                const U32 base = 1;
                U32 transition_index;

                for (transition_index = 1;
                     transition_index <= used;
                     transition_index++) {
                    const U32 tid = base
                                   + TRIE_LIST_ITEM(1,
                                                    transition_index).octet;
                    trie->trans[tid].next = TRIE_LIST_ITEM(1,
                                                    transition_index).newstate;
                    trie->trans[tid].check = 1;
                }
                Safefree(trie->states[1].trans.list);
                trie->states[1].trans.base = base;
            }

            for( state = 2; state < next_alloc; state ++ ) {
                U32 base = 0;

                /*
                DEBUG_TRIE_COMPILE_MORE_r(
                    re_printf("table_highwater: %d next_hole: %d ",
                              table_highwater, next_hole)
                );
                */

                if (trie->states[state].trans.list) {
                    const U32 used = TRIE_LIST_USED( state );
                    const U32 min_octet = TRIE_LIST_ITEM( state, 1).octet;
                    const U32 max_octet = TRIE_LIST_ITEM( state, used).octet;
                    const U32 frame_span = max_octet - min_octet;
                    const U32 frame_width = frame_span + 1;
                    bool placed = false;
                    U32 transition_index;

                    /* next_hole is the physical slot for min_octet.  Its
                     * octet-zero slot is next_hole - min_octet, which must
                     * not be slot zero.  Sparse frames may fit into holes
                     * left by earlier frames when their occupied slots do
                     * not clash. */
                    while (next_hole < table_highwater
                            && (next_hole <= min_octet
                                || trie->trans[next_hole].next))
                        next_hole++;
                    /* Only sparse frames benefit from hole searching.  Small
                     * frames are cheap to try, while larger frames are tried
                     * only when their span is much wider than their payload. */
                    if (used > 1 && (used <= 4 || used * 8 < frame_span)
                            && next_hole < table_highwater
                            && next_hole + frame_width >= next_hole) {
                        const U32 candidate_end = next_hole + frame_width;
                        const U32 candidate_base = next_hole - min_octet;
                        const U32 needed = MAX(candidate_end,
                                               candidate_base
                                                 + TRIE_ALPHABET_SIZE);
                        if (transition_capacity < needed) {
                            const U32 old_capacity = transition_capacity;

                            while (transition_capacity < needed)
                                transition_capacity *= 2;
                            trie->trans = (reg_trie_trans *)
                                PerlMemShared_realloc(
                                    trie->trans,
                                    transition_capacity
                                      * sizeof(reg_trie_trans) );
                            Zero( trie->trans + old_capacity,
                                  transition_capacity - old_capacity,
                                  reg_trie_trans );
                        }
                        for (transition_index = 1;
                             transition_index <= used;
                             transition_index++) {
                            const U32 tid = next_hole
                                           + TRIE_LIST_ITEM(state,
                                                            transition_index).octet
                                           - min_octet;
                            if (trie->trans[ tid ].next)
                                break;
                        }
                        if (transition_index > used) {
                            base = candidate_base;
                            for (transition_index = 1;
                                 transition_index <= used;
                                 transition_index++) {
                                const U32 tid = base
                                               + TRIE_LIST_ITEM(state,
                                                                transition_index).octet;
                                trie->trans[ tid ].next = TRIE_LIST_ITEM( state,
                                                                    transition_index ).newstate;
                                trie->trans[ tid ].check = state;
                            }
                            if (candidate_end > table_highwater)
                                table_highwater = candidate_end;
                            if (candidate_base + TRIE_ALPHABET_SIZE
                                    > safe_highwater)
                                safe_highwater = candidate_base
                                               + TRIE_ALPHABET_SIZE;
                            while (next_hole < table_highwater
                                    && (next_hole <= min_octet
                                        || trie->trans[next_hole].next))
                                next_hole++;
                            placed = true;
                        }
                    }

                    /* Grow the physical table when the frame cannot fit at
                     * the current high-water mark. */
                    if (!placed) {
                        const U32 base_at_highwater = table_highwater
                                                    - min_octet;
                        const U32 needed = MAX(table_highwater + frame_width,
                                               base_at_highwater
                                                 + TRIE_ALPHABET_SIZE);
                        if (transition_capacity < needed) {
                            const U32 old_capacity = transition_capacity;

                            while (transition_capacity < needed)
                                transition_capacity *= 2;
                            trie->trans = (reg_trie_trans *)
                                PerlMemShared_realloc( trie->trans,
                                                     transition_capacity
                                                     * sizeof(reg_trie_trans) );
                            Zero( trie->trans + old_capacity,
                                  transition_capacity - old_capacity,
                                  reg_trie_trans );
                        }
                    }
                    if (!placed) {
                        base = table_highwater - min_octet;
                    }
                    /* A one-transition frame can occupy one existing hole;
                     * it does not need its full frame width to be reserved. */
                    if ( !placed && max_octet == min_octet ) {
                        U32 set = 0;
                        for ( ; next_hole < table_highwater ; next_hole++ ) {
                            if (next_hole > min_octet
                                && !trie->trans[next_hole].next) {
                                base = next_hole - min_octet;
                                trie->trans[ next_hole ].next = TRIE_LIST_ITEM( state,
                                                                   1).newstate;
                                trie->trans[ next_hole ].check = state;
                                set = 1;
                                break;
                            }
                        }
                        if ( !set ) {
                            trie->trans[ table_highwater ].next = TRIE_LIST_ITEM( state,
                                                                   1).newstate;
                            trie->trans[ table_highwater ].check = state;
                            table_highwater++;
                            next_hole = table_highwater;
                        } else {
                            while (next_hole < table_highwater
                                    && (next_hole <= min_octet
                                        || trie->trans[next_hole].next))
                                next_hole++;
                        }
                    } else if (!placed) {
                        for (transition_index = 1;
                             transition_index <= TRIE_LIST_USED(state);
                             transition_index++) {
                            const U32 tid = base
                                           + TRIE_LIST_ITEM(state,
                                                            transition_index).octet;
                            trie->trans[ tid ].next = TRIE_LIST_ITEM( state,
                                                                transition_index ).newstate;
                            trie->trans[ tid ].check = state;
                        }
                        table_highwater += frame_width;
                        while (next_hole < table_highwater
                                && (next_hole <= min_octet
                                    || trie->trans[next_hole].next))
                            next_hole++;
                    }
                    if (base + TRIE_ALPHABET_SIZE > safe_highwater)
                        safe_highwater = base + TRIE_ALPHABET_SIZE;
                    Safefree(trie->states[ state ].trans.list);
                }
                /*
                DEBUG_TRIE_COMPILE_MORE_r(
                    re_printf(" base: %d\n",base);
                );
                */
                trie->states[ state ].trans.base = base;
            }
            /* Every state needs a complete octet frame in the zeroed table. */
            trie->lasttrans = safe_highwater;
            if (transition_capacity < trie->lasttrans) {
                const U32 old_capacity = transition_capacity;

                trie->trans = (reg_trie_trans *)
                    PerlMemShared_realloc(trie->trans,
                                          trie->lasttrans
                                            * sizeof(reg_trie_trans));
                Zero(trie->trans + old_capacity,
                     trie->lasttrans - old_capacity, reg_trie_trans);
                transition_capacity = trie->lasttrans;
            }
            assert(next_hole <= table_highwater);
            assert(table_highwater <= transition_capacity);
            DEBUG_TRIE_COMPILE_MORE_r(
                re_indentf("Compressed table: physical=%" U32uf
                           " ideal=%" UVuf " overhead=%" UVuf "\n",
                    depth+1,
                    table_highwater,
                    (UV)ideal_transition_count,
                    (UV)(table_highwater - ideal_transition_count))
            );
            DEBUG_TRIE_COMPILE_MORE_r(
                dump_trie_physical(trie, table_highwater, depth+1)
            );
        }
    }
    DEBUG_TRIE_COMPILE_MORE_r(
            re_indentf("Statecount:%" U32xf " Lasttrans:%" U32xf "\n",
                depth+1,
                trie->statecount,
                trie->lasttrans)
    );
    /* resize the trans array to remove unused space */
    trie->trans = (reg_trie_trans *)
        PerlMemShared_realloc( trie->trans, trie->lasttrans
                               * sizeof(reg_trie_trans) );

#ifdef DEBUGGING
    /* Validate the packed trie indexes while regex debugging is enabled.
     * Move this outside DEBUG_r() to validate every full DEBUGGING build. */
    DEBUG_r({
    for (U32 state = 1; state < trie->statecount; state++) {
        assert(!trie->states[state].trans.base
               || trie->states[state].trans.base
                    <= trie->lasttrans - TRIE_ALPHABET_SIZE);
    }
    for (U32 transition = 1; transition < trie->lasttrans; transition++) {
        assert(!trie->trans[transition].check
               || (trie->trans[transition].next
                   && trie->trans[transition].check < trie->statecount
                   && trie->trans[transition].next < trie->statecount));
    }
    });
#endif

    {   /* Modify the program and insert the new TRIE node */
        U8 nodetype =(U8) flags;
        U8 trie_op = TRIE;
        char *str = NULL;
        U8 original_len = 0;
        U8 original_string[256];
        U32 original_next = 0;
        const U32 original_minlen = trie->minlen;
        const U32 original_maxlen = trie->maxlen;

#ifdef DEBUGGING
        regnode *optimize = NULL;
#endif /* DEBUGGING */
        if (trie->jump) {
            original_len = STR_LEN(convert);
            Copy(STRING(convert), original_string, original_len, U8);
            original_next = TRIE_NEXT(convert);
        }
        /* make sure we have enough room to inject the TRIE op */
        assert((!trie->jump) || !trie->jump[1] ||
                (trie->jump[1] >= (sizeof(tregnode_TRIE)/sizeof(struct regnode))));
        /*
           This means we convert either the first branch or the first Exact,
           depending on whether the thing following (in 'last') is a branch
           or not and whther first is the startbranch (ie is it a sub part of
           the alternation or is it the whole thing.)
           Assuming its a sub part we convert the EXACT otherwise we convert
           the whole branch sequence, including the first.
         */
        /* Find the node we are going to overwrite */
        if ( first != startbranch || OP( last ) == BRANCH ) {
            /* branch sub-chain */
            TRIE_NEXT_set(first, last - first);
            /* whole branch chain */
        }
        /* But first we check to see if there is a common prefix we can
           split out as an EXACT and put in front of the TRIE node.  */
        trie->startstate = 1;
        DEBUG_TRIE_COMPILE_MORE_r({
            re_printf("Trie prefix probe: mode=%u ranges=%#x\n",
                      (unsigned)(trie->prop_flags & TRIE_FOLD_MASK),
                      (unsigned)(trie->prop_flags & (TRIE_CP_INVARIANT
                                                     | TRIE_CP_AWKWARD
                                                     | TRIE_CP_HIGH)));
            if (trie_needs_codepoint_processing) {
                U32 debug_state = 1;
                U32 debug_octets = 0;
                U32 debug_complete_octets = 0;
                U32 debug_chars = 0;
                U32 debug_need = 0;
                U8 debug_prefix[256];

                re_printf("Octet trie prefix probe:\n");
                while (debug_state < trie->statecount - 1
                       && debug_octets < sizeof(debug_prefix)) {
                    U32 ofs;
                    U32 count = trie->states[debug_state].wordnum ? 1 : 0;
                    U32 transition = 0;
                    const U32 min_octet =
                        trie->states[debug_state].min_octet;
                    const U32 max_octet =
                        trie->states[debug_state].max_octet;

                    for (ofs = min_octet; ofs <= max_octet; ofs++) {
                        const U32 index = trie->states[debug_state].trans.base
                                        + ofs;
                        if (index < trie->lasttrans
                            && trie->trans[index].check == debug_state) {
                            count++;
                            transition = ofs;
                        }
                    }
                    if (count != 1)
                        break;

                    debug_prefix[debug_octets++] = (U8)transition;
                    if (!debug_need) {
                        /* The trie contains valid UTF-8 sequences, so use
                         * Perl's encoding table rather than duplicating the
                         * lead-octet length rules here. */
                        debug_need = UTF8SKIP(
                            &debug_prefix[debug_octets - 1]) - 1;
                    }
                    else
                        debug_need--;
                    if (!debug_need) {
                        debug_complete_octets = debug_octets;
                        debug_chars++;
                    }
                    debug_state++;
                }
                re_printf("  states=%u octets=%u complete_octets=%u chars=%u "
                          "tail_octets=%u\n", (unsigned)debug_state,
                          (unsigned)debug_octets, (unsigned)debug_complete_octets,
                          (unsigned)debug_chars, (unsigned)debug_need);
                re_printf("  raw prefix:");
                for (debug_octets = 0; debug_octets < debug_complete_octets;
                     debug_octets++)
                    re_printf(" %02x", (unsigned)debug_prefix[debug_octets]);
                re_printf("\n");
            }
        });
        /* Extract a common prefix only when it is safe to remove complete
         * characters from the trie.  Raw invariant tries consume one octet
         * per character.  Processed tries must stop at UTF-8 codepoint
         * boundaries; native processed tries also reject an awkward encoded
         * transition (TRIE-PREFIX-XX) rather than treating its first octet as
         * a complete character. */
        if ( (!trie_needs_codepoint_processing || UTF) ) {
            /* we want to find the first state that has more than
             * one transition, if that state is not the first state
             * then we have a common prefix which we can remove.
             */
            U32 state;
            U32 complete_state = 1;
            /* prefixlen_octets and prefixlen_chars have different units in
             * the processed path.  complete_state is the first trie state
             * left after the complete prefix has been extracted. */
            U32 complete_octets = 0;
            U32 complete_chars = 0;
            U8 utf8_prefix[256];

            if (trie_needs_codepoint_processing) {
                U32 octets = 0;
                U32 chars = 0;
                U32 need = 0;

                state = 1;
                /* The final state has no outgoing transition and is not a
                 * prefix state, so stop before statecount - 1. */
                while (state < trie->statecount - 1
                       && octets < sizeof(utf8_prefix)) {
                    U32 ofs;
                    U32 count = trie->states[state].wordnum ? 1 : 0;
                    U32 next_state = 0;
                    const U32 base = trie->states[state].trans.base;
                    const U32 min_octet = trie->states[state].min_octet;
                    const U32 max_octet = trie->states[state].max_octet;

                    for (ofs = min_octet; ofs <= max_octet; ofs++) {
                        if (base + ofs < trie->lasttrans
                            && trie->trans[base + ofs].check == state) {
                            if (++count > 1)
                                break;
                            next_state = trie->trans[base + ofs].next;
                            utf8_prefix[octets] = (U8)ofs;
                        }
                    }
                    if (count != 1)
                        break;

                    if (!need) {
                        /* The trie contains only valid UTF-8 sequences, so
                         * UTF8SKIP() gives the number of octets remaining in
                         * this codepoint. */
                        need = UTF8SKIP(&utf8_prefix[octets]) - 1;
                    }
                    else if (!UTF8_IS_CONTINUATION(utf8_prefix[octets]))
                        break;
                    else
                        need--;

                    octets++;
                    state = next_state;
                    if (!need) {
                        chars++;
                        if (!unsafe_prefix[chars]) {
                            complete_state = state;
                            complete_octets = octets;
                            complete_chars = chars;
                        }
                    }
                }
                state = complete_state;
                if (complete_octets) {
                    OP(convert) = nodetype;
                    str = STRING(convert);
                    setSTR_LEN(convert, 0);
                    /* The replacement EXACT node stores its string length in
                     * an octet, so the extracted prefix must fit in 255. */
                    assert(STR_LEN(convert) + complete_octets < 256);
                    Copy(utf8_prefix, str, complete_octets, U8);
                    str += complete_octets;
                    setSTR_LEN(convert, (U8)complete_octets);
                }
            }
            else {
            /* The final state has no outgoing transition and is not a prefix
             * state, so stop before statecount - 1. */
            for ( state = 1 ; state < trie->statecount-1 ; state++ ) {
                U32 ofs = 0;
                I32 first_ofs = -1; /* keeps track of the ofs of the first
                                       transition, -1 means none */
                U32 count = 0;
                const U32 base = trie->states[ state ].trans.base;
                const U32 min_octet = trie->states[state].min_octet;
                const U32 max_octet = trie->states[state].max_octet;

                /* does this state terminate an alternation? */
                if ( trie->states[state].wordnum )
                        count = 1;

                for ( ofs = min_octet ; ofs <= max_octet ; ofs++ ) {
                    if (base + ofs < trie->lasttrans
                         && trie->trans[base + ofs].check == state)
                    {
                        if ( ++count > 1 ) {
                            /* more than one transition here, so we can exit the loop */
                            break;
                        }
                        first_ofs = ofs;
                    }
                }
                if ( count == 1 ) {
                    /* This state has only one transition, its transition is part
                     * of a common prefix - we need to concatenate the char it
                     * represents to what we have so far. */
                    STRLEN len;
                    char *ch;
                    U8 octet;
                    octet = (U8)first_ofs;
                    ch = (char *)&octet;
                    len = 1;
                    DEBUG_OPTIMISE_r({
                        SV *sv = sv_newmortal();
                        re_indentf("Prefix State: %" U32uf " Ofs: %" I32df " Char: '%s'\n",
                            depth+1,
                            state, first_ofs,
                            pv_pretty(sv, ch, len, 6,
                                PL_colors[0], PL_colors[1],
                                PERL_PV_ESCAPE_FIRSTCHAR
                            )
                        );
                    });
                    if ( state == 1 ) {
                        OP( convert ) = nodetype;
                        str = STRING(convert);
                        setSTR_LEN(convert, 0);
                    }
                    /* The replacement EXACT node stores its string length in
                     * an octet, so the extracted prefix must fit in 255. */
                    assert( ( STR_LEN(convert) + len ) < 256 );
                    setSTR_LEN(convert, (U8)(STR_LEN(convert) + len));
                    while (len--)
                        *str++ = *ch++;
                } else {
#ifdef DEBUGGING
                    if (state > 1)
                        DEBUG_OPTIMISE_r(re_printf("]\n"));
#endif
                    break;
                }
            }
            trie->prefixlen_octets = (state-1);
            trie->prefixlen_chars = (state-1);
            }
            if (trie_needs_codepoint_processing) {
                trie->prefixlen_octets = complete_octets;
                trie->prefixlen_chars = complete_chars;
            }
            if (str) {
                /* A non-NULL str means that at least one common prefix
                 * character was copied out of the trie and into convert. */
                regnode *n = REGNODE_AFTER(convert);
                if (trie->jump && trie->jump[1]
                    && (SSize_t)trie->jump[1] - (n - jump_base)
                         < (SSize_t)(sizeof(tregnode_TRIE)
                                     / sizeof(struct regnode))) {
                    /* The extracted prefix left too little room for a
                     * jump-capable trie.  Restore the source node and leave
                     * the trie at its original location. */
                    Copy(original_string, STRING(convert), original_len, U8);
                    setSTR_LEN(convert, original_len);
                    TRIE_NEXT_set(convert, original_next);
                    trie->startstate = 1;
                    trie->minlen = original_minlen;
                    trie->maxlen = original_maxlen;
                    trie->prefixlen_octets = 0;
                    trie->prefixlen_chars = 0;
                    trie->jump_correction = 0;
                    str = NULL;
                }
                if (str) {
                    TRIE_NEXT_set(convert, n - convert);
                    trie->startstate = state;
                    /* The extracted prefix is now matched by convert, so remove
                     * its character count from the length bounds that describe
                     * the remaining trie.  In the processed path state - 1 counts
                     * octet states, so use prefixlen_chars rather than state - 1. */
                    trie->minlen -= trie->prefixlen_chars;
                    trie->maxlen -= trie->prefixlen_chars;
#ifdef DEBUGGING
                    /* At least the UNICOS C compiler choked on this
                     * being argument to DEBUG_r(), so let's just have
                     * it right here. */
                    if (
#ifdef PERL_EXT_RE_BUILD
                        1
#else
                        DEBUG_r_TEST
#endif
                    ) {
                        U32 word = trie->wordcount;
                        while (word--) {
                            SV ** const tmp = av_fetch_simple( trie_words, word, 0 );
                            if (tmp) {
                                if ( STR_LEN(convert) <= SvCUR(*tmp) )
                                    sv_chop(*tmp, SvPV_nolen(*tmp) + STR_LEN(convert));
                                else
                                    sv_chop(*tmp, SvPV_nolen(*tmp) + SvCUR(*tmp));
                            }
                        }
                    }
#endif
                    if (trie->maxlen || (trie->jump && str)) {
                        if (trie->jump)
                            trie->jump_correction = n - jump_base;
                        convert = n;
                    } else {
                        trie->jump_correction = 0;
                        TRIE_NEXT_set(convert, tail - convert);
                        DEBUG_r(optimize= n);
                    }
                }
            }
        }
        if (!jumper)
            jumper = last;
        if ( trie->maxlen || (trie->jump && str) ) {
            const U32 needed_next = tail - convert;
            /* The replacement trie must fit in the program space being
             * overwritten.  Jump tries reserve their first jump distance;
             * otherwise jumper marks the end of the replaceable region. */
            const SSize_t jump_room = trie->jump ? TRIE_JUMP_ROOM(trie) : 0;
            const Size_t trie_room = trie->jump && trie->jump[1]
                ? (Size_t)jump_room * sizeof(struct regnode)
                : (Size_t)((char *)jumper - (char *)convert);
            assert(!trie->jump || !trie->jump[1] || jump_room >= 0);
            trie_op = S_select_trie_op(aTHX_ trie_room, needed_next);

            if (!trie_op) {
                DEBUG_TRIE_COMPILE_r(
                    re_indentf("No trie node type fits at %d (need next=%" U32uf ", room=%zu)\n",
                        depth+1,
                        REG_NODE_NUM(convert),
                        needed_next,
                        trie_room)
                );
                return 0;
            }

            OP( convert ) = trie_op;
            TRIE_NEXT_set(convert, tail - convert);
            TRIE_DATA_SLOT_set(convert, data_slot);
            if (jump_base != first) {
                /* The first branch stays in front of the trie, and now stands
                 * for every branch the trie replaced. When it fails it must
                 * clear the captures of all of them. */
                BRANCH_LAST_CAPTURE_SET(first, trie->after_paren);
            }
            /* Store the offset to the first unabsorbed branch in
               jump[0], which is otherwise unused by the jump logic.
               We use this when dumping a trie and during optimisation. */
            if (trie->jump) {
                assert(nextbranch > convert);
                assert((nextbranch - convert) <= TRIE_JUMP_TYPE_MAX);
                assert(trie->jump[0] == 0);
                assert(nextbranch <= tail);

                trie->jump[0] = nextbranch - jump_base;
            }

            /* store the type in the flags */
            TRIE_LITERAL_TYPE_SET(convert, nodetype);
            DEBUG_r({
            optimize = convert
                      + NODE_STEP_REGNODE
                      + REGNODE_ARG_LEN( OP( convert ) );
            });
            /* XXX We really should free up the resource in trie now,
                   as we won't use them - (which resources?) dmq */
        }
        /* needed for dumping*/
        DEBUG_r(if (optimize) {
            /*
                Try to clean up some of the debris left after the
                optimisation.
             */
            while( optimize < jumper ) {
                OP( optimize ) = OPTIMIZED;
                optimize++;
            }
        });
    } /* end node insert */

    /*  Finish populating the prev field of the wordinfo array.  Starting at
     *  each word's accept state, walk back through predecessor states until
     *  we find the next earlier accepting state, and point the first word's
     *  .prev field at that word. If the
     *  second already has a .prev field set, stop now. This will be the
     *  case either if we've already processed that word's accept state,
     *  or that state had multiple words, and the overspill words were
     *  already linked up earlier.
     */
    {
        U32 word;
        U32 state;
        U32 prev;

        /* If no word is a duplicate or prefix of another, AHO-CORASICK
         * can find the correct match by itself - and will later be setup
         * to do so if entire pattern consists of this single TRIE node.
         * Jump tries by their nature have additional nodes. */
        bool stclass_can_match = !(trie->jump);

        for (word = 1; word <= trie->wordcount; word++) {
            prev = 0;
            if (trie->wordinfo[word].prev) {
                stclass_can_match = false;
                continue;
            }
            state = trie->wordinfo[word].u.accept;
            while (state) {
                state = prev_states[state];
                if (!state)
                    break;
                prev = trie->states[state].wordnum;
                if (prev)
                    break;
            }
            trie->wordinfo[word].prev = prev;
            if (prev)
                stclass_can_match = false;
        }
        if (stclass_can_match)
            trie->prop_flags |= TRIE_STCLASS_MATCH;

        if (!TRIE_IS_FOLDED(trie)) {
            /* Repurpose the per-word accept slot to store UTF-8 octet
             * lengths now that we have finished building acceptance chains.
             * We reuse the predecessor array for path depths, which give
             * the octet lengths.  Each state follows its parent in allocation
             * order, so we can replace the predecessors in place.
             *
             * AC conversion excludes tries with an extracted prefix, so its
             * word lengths can include the complete path from state 1.
             */
            prev_states[1] = 0;
            for (state = 2; state < trie->statecount; state++) {
                assert(prev_states[state] < state);
                prev_states[state] = prev_states[prev_states[state]] + 1;
            }
            for (word = 1; word <= trie->wordcount; word++) {
                const U32 accept = trie->wordinfo[word].u.accept;
                trie->wordinfo[word].u.len_utf8 = prev_states[accept];
            }
        }
        Safefree(prev_states);
    }


    /* and now dump out the compressed format */
    DEBUG_TRIE_COMPILE_r(dump_trie(trie, depth+1));
#ifdef DEBUGGING
    RExC_rxi->data->data[ data_slot + TRIE_WORDS_OFFSET ] = (void*)trie_words;
#endif
    return trie->jump
           ? MADE_JUMP_TRIE
           : trie->startstate > 1
             ? MADE_EXACT_TRIE
             : MADE_TRIE;
}

/* Convert one trie path to the octets seen in a Latin-1 target.  A path with
 * one octet per source character contains only UTF-8 invariant characters,
 * so its octets already have the target representation.  Longer paths are
 * UTF-8 encodings and can be downgraded only when every character fits in
 * Latin-1.  The caller excludes case-folded tries. */
static bool
S_ac_path_as_latin1(const U8 *path, const U32 path_len, const U32 source_chars,
                    U8 *latin1_path, U32 *latin1_len)
{
    if (path_len == source_chars) {
        Copy(path, latin1_path, path_len, U8);
        *latin1_len = path_len;
        return TRUE;
    }

    if (path_len < source_chars)
        return FALSE;

    U32 pos = 0;
    U32 out = 0;

    while (pos < path_len) {
        STRLEN char_len = 0;
        const UV cp = valid_utf8_to_uv(path + pos, &char_len);

        if (cp > 255 || !char_len || char_len > path_len - pos)
            return FALSE;
        latin1_path[out++] = (U8)cp;
        pos += (U32)char_len;
    }

    if (out != source_chars)
        return FALSE;
    *latin1_len = out;

    return TRUE;
}

/* The map describes original target octets, rather than trie transitions.
 * A wide codepoint has only a UTF-8 entry.  Native Latin-1 codepoints have
 * an entry for each target encoding. */
static void
S_ac_map_start_codepoint(pTHX_ U8 *map, const UV cp)
{
    U8 encoded[UTF8_MAXBYTES + 1];

    if (cp <= 255)
        map[(U8)cp] |= REG_AC_PREFILTER_LATIN1_MASK;
    uv_to_utf8(encoded, cp);
    map[encoded[0]] |= REG_AC_PREFILTER_UTF8_MASK;
}

/* Folded trie paths are UTF-8 encoded.  Visit only the first codepoint of
 * each path, not every accepting word sharing that initial codepoint. */
static void
S_ac_map_folded_starts(pTHX_ const reg_trie_data *trie, const U32 state,
                       U8 *path, const U32 path_len, U8 *map,
                       SV **first_folds, bool *has_multichar_start)
{
    const U32 base = trie->states[state].trans.base;

    for (U32 ch = trie->states[state].min_octet;
         base && ch <= trie->states[state].max_octet; ch++)
    {
        const U32 next = S_trie_trans_state(trie, state, base, ch, 0);

        if (!next)
            continue;

        assert(path_len < UTF8_MAXBYTES);
        path[path_len] = (U8)ch;
        if (path_len + 1 == UTF8SKIP(path)) {
            U8 folded[UTF8_MAXBYTES_CASE + 1];
            STRLEN folded_len;
            U32 first;
            const U32 *remaining;
            const UV cp = valid_utf8_to_uv(path, NULL);
            const UV initial = to_uni_fold(cp, folded, &folded_len);
            const Size_t count = inverse_folds_(initial, &first, &remaining);

            /* Unicode folding, together with native /d fold pairs, covers all
             * possible starts under /d and /aa.  It may admit false positives,
             * but that is fine as AC rejects them using the actual folding rules. */
            S_ac_map_start_codepoint(aTHX_ map, cp);
            if (cp <= 255 && (trie->prop_flags & TRIE_FOLD_NATIVE))
                S_ac_map_start_codepoint(aTHX_ map, PL_fold[(U8)cp]);
            S_ac_map_start_codepoint(aTHX_ map, initial);
            if (count) {
                S_ac_map_start_codepoint(aTHX_ map, first);
                for (Size_t i = 1; i < count; i++)
                    S_ac_map_start_codepoint(aTHX_ map, remaining[i - 1]);
            }
            *first_folds = add_cp_to_invlist(*first_folds, initial);
            if (is_MULTI_CHAR_FOLD_START_utf8(folded))
                *has_multichar_start = TRUE;
        }
        else {
            S_ac_map_folded_starts(aTHX_ trie, next, path, path_len + 1,
                                   map, first_folds, has_multichar_start);
        }
    }
}

#ifdef DEBUGGING
static void
S_dump_ac_prefilter_table(pTHX_ const char *name, const U8 *table,
                          const U32 length, const U32 depth)
{
    U32 c;

    re_indentf("%s\n", depth, name);
    for (c = 0; c < length; c++) {
        if (!(c % 16))
            re_indentf("%02" UVXf ":", depth + 1, (UV)c);
        re_printf(" %02" UVXf, (UV)table[c]);
        if (c % 16 == 15)
            re_printf("\n");
    }
}

static void
S_dump_ac_prefilters(pTHX_ const reg_ac_data *aho, const U32 depth)
{
    re_indentf("AC prefilters: Latin-1 m=%u, UTF-8 m=%u\n",
               depth, (unsigned)aho->latin1_minlen,
               (unsigned)aho->utf8_minlen);
    if (!aho->prefilter)
        return;

    S_dump_ac_prefilter_table(aTHX_ "  start-octet map (0x01=Latin-1, 0x02=UTF-8):",
                              aho->prefilter + REG_AC_PREFILTER_MAP_OFFSET,
                              REG_AC_PREFILTER_MAP_SIZE, depth);
    S_dump_ac_prefilter_table(aTHX_ "  Latin-1 BMH shifts:",
                              aho->prefilter + REG_AC_PREFILTER_LATIN1_BMH_OFFSET,
                              TRIE_ALPHABET_SIZE, depth);
    S_dump_ac_prefilter_table(aTHX_ "  UTF-8 BMH shifts:",
                              aho->prefilter + REG_AC_PREFILTER_UTF8_BMH_OFFSET,
                              TRIE_ALPHABET_SIZE, depth);
}
#endif

/* For a Trie containing only single-octet words, an optimized stclass like
 * ANYOFM should be more efficient and streamlined than AHO-CORASICK.
 * (Performance of the generic ANYOF against AHO-CORASICK will likely depend
 * upon the nature of the target string being searched.) */
static regnode *
S_one_octet_trie_stclass(pTHX_ RExC_state_t *pRExC_state, const regnode *source) {
    const U32 trie_offset = TRIE_DATA_SLOT(source);
    const reg_trie_data * const trie = (reg_trie_data *)RExC_rxi->data->data[trie_offset];

    /* Caller should have checked these */
    assert(trie->maxlen == 1);
    assert(!(trie->prop_flags & TRIE_FOLD_MASK));

    if (TRIE_CONTAINS_WIDE(trie) )      /* Looking for single U8s only */
        return NULL;

    /* Shouldn't be any empty words */
    assert(trie->minlen == 1);
    assert(trie->startstate == 1);
    assert(!trie->states[1].wordnum);
    assert(trie->states[1].trans.base == 1);

    SV * cp_list = NULL;

    for (U32 ch = trie->states[1].min_octet; ch <= trie->states[1].max_octet; ch++) {
        const reg_trie_trans * const trans = &trie->trans[1 + ch];
        if (trans->next) {
            assert(trans->check == 1);
            assert(UVCHR_IS_INVARIANT(ch));
            assert(trie->states[trans->next].wordnum);
            cp_list = add_cp_to_invlist(cp_list, ch);
        } else {
            assert(trans->check == 0);
        }
    }
    assert(cp_list);

    regnode_ssc *ssc;
    Newxz(ssc, 1, regnode_ssc);
    regnode *stclass = (regnode *) ssc;

    if (optimize_invariant_class(cp_list, stclass) == END) {
#if 1
        /* No optimization was found. A simple ANYOF may not suffice */
        SvREFCNT_dec(cp_list);
        Safefree(ssc);
        return NULL;
#else
        /* Alternative code in case ANYOF turns out to be desirable */
        OP(stclass) = ANYOF;
        ARG1u_SET(stclass, ANYOF_MATCHES_NONE_OUTSIDE_BITMAP_VALUE);

        populate_anyof_bitmap_from_invlist(stclass, &cp_list);
        assert(! cp_list);
#endif
    }
    SvREFCNT_dec(cp_list);
    const U32 n = reg_add_data(pRExC_state, STR_WITH_LEN("f"));
    RExC_rxi->data->data[n] = (void *) ssc;
    return stclass;
}

regnode *
Perl_construct_ahocorasick_from_trie(pTHX_ RExC_state_t *pRExC_state, regnode *source, U32 depth)
{
    PERL_ARGS_ASSERT_CONSTRUCT_AHOCORASICK_FROM_TRIE;

/* The Trie is constructed and compressed now so we can build a fail array if
 * it's needed

   This is basically the Aho-Corasick algorithm. Its from exercise 3.31 and
   3.32 in the
   "Red Dragon" -- Compilers, principles, techniques, and tools. Aho, Sethi,
   Ullman 1985/88
   ISBN 0-201-10088-6

   We find the fail state for each state in the trie, this state is the longest
   proper suffix of the current state's 'word' that is also a proper prefix of
   another word in our trie. State 1 represents the word '' and is thus the
   default fail state. This allows the DFA not to have to restart after its
   tried and failed a word at a given point, it simply continues as though it
   had been matching the other word in the first place.
   Consider
      'abcdgu'=~/abcdefg|cdgu/
   When we get to 'd' we are still matching the first word, we would encounter
   'g' which would fail, which would bring us to the state representing 'd' in
   the second word where we would try 'g' and succeed, proceeding to match
   'cdgu'.
 */

    const U32 trie_offset = TRIE_DATA_SLOT(source);
    reg_trie_data *trie = (reg_trie_data *)RExC_rxi->data->data[trie_offset];

    /* But first, if all words contain a single character, check if an
     * (optimized) single-U8 start class can be built */
    if (UNLIKELY(trie->maxlen == 1) && !(trie->prop_flags & TRIE_FOLD_MASK)
        ) {
        regnode * const anyof = S_one_octet_trie_stclass(aTHX_ pRExC_state, source);
        if (anyof)
            return anyof;
    }

 /* add a fail transition */
    U32 *q;
    const U32 numstates = trie->statecount;
    U32 q_read = 0;
    U32 q_write = 0;
    U32 octet;
    U32 base = trie->states[ 1 ].trans.base;
    U32 *fail;
    reg_ac_data *aho;
    const U32 data_slot = reg_add_data( pRExC_state, STR_WITH_LEN("T"));
    regnode *stclass = NULL;
    DECLARE_AND_GET_RE_DEBUG_FLAGS;

#ifndef DEBUGGING
    PERL_UNUSED_ARG(depth);
#endif
    {
        tregnode_AHOCORASICK *op = (tregnode_AHOCORASICK *)
            PerlMemShared_calloc(1, sizeof(tregnode_AHOCORASICK));
        OP(op) = AHOCORASICK;
        TRIE_LITERAL_TYPE_SET(op, TRIE_LITERAL_TYPE(source));
        stclass = (regnode *)op;
    }

    assert(OP(stclass)==AHOCORASICK);
    /* AHOCORASICK nodes are short TRIE's, some compilers arn't smart
     * enough to know that the normal TRIE_DATA_SLOT_set() macro wont
     * ever access undefined memory because of the opcode guards. So we
     * just use the short macro instead here.
     */
    SHORT_TRIE_DATA_SLOT_set(stclass, data_slot);
    aho = (reg_ac_data *) PerlMemShared_calloc( 1, sizeof(reg_ac_data) );
    RExC_rxi->data->data[ data_slot ] = (void*)aho;
    aho->refcount = 1;
    aho->trie = trie_offset;
    aho->states = (reg_trie_state *)PerlMemShared_malloc( numstates * sizeof(reg_trie_state) );
    Copy( trie->states, aho->states, numstates, reg_trie_state );

    /* Only unprefixed tries can be the first regex node and use this AC
     * start class.  The constructor runs after prefix extraction.  An
     * accepting root represents an empty alternative, which must be checked
     * at the current position before any prefilter can skip ahead. */
    if (FLAGS(source) == EXACT && trie->startstate == 1
        && !trie->states[1].wordnum
        && !trie->prefixlen_octets && !trie->prefixlen_chars
        && !(trie->prop_flags & TRIE_FOLD_MASK)
        && trie->minlen)
    {
        U32 *parents;
        U32 *path_depths;
        U8 *parent_octets;
        U8 *path;
        U8 *latin1_path;
        U8 *start_map;
        U8 *latin1_shift;
        U8 *utf8_shift;
        U32 max_path_len = 0;
        U32 utf8_words = 0;
        U32 latin1_minlen = 0;
        U32 utf8_minlen = 255;

        /* Recover each literal's path through the post-prefix trie.  This
         * lets the two tables describe the octets actually scanned for each
         * target encoding, including Latin-1 representations of UTF-8
         * literals. */
        Newxz(parents, numstates, U32);
        Newxz(path_depths, numstates, U32);
        Newxz(parent_octets, numstates, U8);

        /* List construction gives each child a later state number than
         * its parent, so the parent depth is known when we visit a child. */
        for (U32 state = 1; state < numstates; state++) {
            const U32 trans_base = trie->states[state].trans.base;
            for (U32 ch = trie->states[state].min_octet;
                 trans_base && ch <= trie->states[state].max_octet; ch++)
            {
                const U32 next = S_trie_trans_state(trie, state, trans_base,
                                                    ch, 0);
                if (next) {
                    assert(next > state);
                    parents[next] = state;
                    parent_octets[next] = (U8)ch;
                    path_depths[next] = path_depths[state] + 1;
                    if (path_depths[next] > max_path_len)
                        max_path_len = path_depths[next];
                }
            }
        }

        Newx(path, max_path_len ? max_path_len : 1, U8);
        Newx(latin1_path, trie->maxlen ? trie->maxlen : 1, U8);

        /* Build the BMH tables and start map from the trie after prefix
         * extraction.  The scanner uses BMH to find candidates and the map
         * to reject candidates whose first octet cannot start a literal. */
        aho->prefilter = (U8 *)PerlMemShared_calloc(
            REG_AC_PREFILTER_SIZE, sizeof(U8));
        start_map = aho->prefilter + REG_AC_PREFILTER_MAP_OFFSET;
        latin1_shift = aho->prefilter + REG_AC_PREFILTER_LATIN1_BMH_OFFSET;
        utf8_shift = aho->prefilter + REG_AC_PREFILTER_UTF8_BMH_OFFSET;

        /* First pass: find the anchor lengths and both possible start sets. */
        for (U32 state = 2; state < numstates; state++) {
            const U32 word = trie->states[state].wordnum;
            U32 path_len;
            U32 cursor;
            U32 i;

            if (!word)
                continue;

            path_len = path_depths[state];
            cursor = state;
            for (i = path_len; i; i--) {
                path[i - 1] = parent_octets[cursor];
                cursor = parents[cursor];
            }

            utf8_words++;
            if (path_len < utf8_minlen)
                utf8_minlen = path_len;
            if (path_len)
                start_map[path[0]] |= REG_AC_PREFILTER_UTF8_MASK;

            {
                U32 latin1_len = 0;
                if (S_ac_path_as_latin1(path, path_len,
                                        trie->wordinfo[word].len,
                                        latin1_path, &latin1_len))
                {
                    if (!latin1_minlen || latin1_len < latin1_minlen)
                        latin1_minlen = latin1_len;
                    if (latin1_len)
                        start_map[latin1_path[0]] |= REG_AC_PREFILTER_LATIN1_MASK;
                }
            }
        }

        if (latin1_minlen > 255)
            latin1_minlen = 255;
        if (!utf8_words)
            utf8_minlen = 0;
        aho->latin1_minlen = (U8)latin1_minlen;
        aho->utf8_minlen = (U8)utf8_minlen;
        if (utf8_minlen)
            memset(utf8_shift, (int)utf8_minlen, TRIE_ALPHABET_SIZE);
        if (latin1_minlen)
            memset(latin1_shift, (int)latin1_minlen, TRIE_ALPHABET_SIZE);

        /* Second pass: fill the BMH shifts from each target's effective
         * literal representation. */
        for (U32 state = 2; state < numstates; state++) {
            const U32 word = trie->states[state].wordnum;
            U32 path_len;
            U32 cursor;
            U32 i;

            if (!word)
                continue;

            path_len = path_depths[state];
            cursor = state;
            for (i = path_len; i; i--) {
                path[i - 1] = parent_octets[cursor];
                cursor = parents[cursor];
            }

            for (i = 0; i < utf8_minlen; i++) {
                const U8 distance = (U8)(utf8_minlen - 1 - i);
                if (distance < utf8_shift[path[i]])
                    utf8_shift[path[i]] = distance;
            }

            if (latin1_minlen) {
                U32 latin1_len = 0;
                if (S_ac_path_as_latin1(path, path_len,
                                        trie->wordinfo[word].len,
                                        latin1_path, &latin1_len))
                {
                    for (i = 0; i < latin1_minlen; i++) {
                        const U8 distance = (U8)(latin1_minlen - 1 - i);
                        if (distance < latin1_shift[latin1_path[i]])
                            latin1_shift[latin1_path[i]] = distance;
                    }
                }
            }
        }

        DEBUG_TRIE_COMPILE_r(S_dump_ac_prefilters(aTHX_ aho, depth));

        Safefree(latin1_path);
        Safefree(path);
        Safefree(parent_octets);
        Safefree(path_depths);
        Safefree(parents);
    }
    else if (TRIE_IS_FOLDED(trie)
             && FLAGS(source) != EXACTFLU8
             && trie->startstate == 1 && !trie->states[1].wordnum
             && !trie->prefixlen_octets && !trie->prefixlen_chars)
    {
        SV *first_folds = NULL;
        bool has_multichar_start = FALSE;
        U8 path[UTF8_MAXBYTES + 1];
        U8 *start_map;
        UV start, end;

        /* BMH offsets in folded data do not describe the original target.
         * Leave both anchor lengths zero and use only the start map.  Locale
         * folding is excluded because its rules can change at execution. */
        aho->prefilter = (U8 *)PerlMemShared_calloc(
            REG_AC_PREFILTER_SIZE, sizeof(U8));
        start_map = aho->prefilter + REG_AC_PREFILTER_MAP_OFFSET;
        S_ac_map_folded_starts(aTHX_ trie, 1, path, 0, start_map,
                               &first_folds, &has_multichar_start);

        /* A single target codepoint can supply several folded characters.
         * Add every such codepoint whose fold begins with a possible first
         * folded character.  We need not compare the rest of its fold: false
         * positives are safe, including folds extending beyond a trie word
         * into its following regex nodes. */
        if (has_multichar_start) {
            invlist_iterinit(PL_HasMultiCharFold);
            while (invlist_iternext(PL_HasMultiCharFold, &start, &end)) {
                for (UV cp = start; cp <= end; cp++) {
                    U8 folded[UTF8_MAXBYTES_CASE + 1];
                    STRLEN folded_len;
                    const UV initial = to_uni_fold(cp, folded, &folded_len);

                    if (first_folds
                        && invlist_contains_cp_(first_folds, initial))
                    {
                        S_ac_map_start_codepoint(aTHX_ start_map, cp);
                    }
                }
            }
        }
        SvREFCNT_dec(first_folds);
        DEBUG_TRIE_COMPILE_r(S_dump_ac_prefilters(aTHX_ aho, depth));
    }
    /* Each non-root trie state has exactly one parent and is enqueued once.
     * Thus the entire breadth-first traversal fits in numstates entries;
     * both indexes can advance linearly without wrapping or division. */
    Newx( q, numstates, U32);
    aho->fail = (U32 *) PerlMemShared_calloc( numstates, sizeof(U32) );
    fail = aho->fail;
    /* initialize fail[0..1] to be 1 so that we always have
       a valid final fail state */
    fail[ 0 ] = fail[ 1 ] = 1;

    /* Root transitions have no failure link to follow.  Seed the breadth-
     * first traversal with them and make their failure state the root.
     * Later lookups use special = 1 so a failed transition falls back to the
     * root transition. */
    if (base) {
        for ( octet = trie->states[1].min_octet;
              octet <= trie->states[1].max_octet; octet++ ) {
            const U32 newstate = S_trie_trans_state(trie, 1, base, octet, 0);
            if ( newstate ) {
                assert(q_write < numstates);
                q[ q_write ] = newstate;
                /* set to point at the root */
                fail[ q[ q_write++ ] ]=1;
            }
        }
    }
    while ( q_read < q_write) {
        const U32 cur = q[ q_read++ ];
        base = trie->states[ cur ].trans.base;

        if (base) {
            for ( octet = aho->states[cur].min_octet;
                  octet <= aho->states[cur].max_octet; octet++ ) {
                const U32 ch_state = S_trie_trans_state(trie, cur, base,
                                                        octet, 1);
                if (ch_state) {
                    U32 fail_state = cur;
                    U32 fail_base;
                    do {
                        fail_state = fail[ fail_state ];
                        fail_base = aho->states[ fail_state ].trans.base;
                    } while ( !S_trie_trans_state(trie, fail_state, fail_base,
                                                  octet, 1) );

                    fail_state = S_trie_trans_state(trie, fail_state, fail_base,
                                                octet, 1);
                    fail[ ch_state ] = fail_state;
                    if ( !aho->states[ ch_state ].wordnum && aho->states[ fail_state ].wordnum )
                    {
                            aho->states[ ch_state ].wordnum =  aho->states[ fail_state ].wordnum;
                    }
                    assert(q_write < numstates);
                    q[ q_write++ ] = ch_state;
                }
            }
        }
    }
    /* restore fail[0..1] to 0 so that we "fall out" of the AC loop
       when we fail in state 1, this allows us to use the
       charclass scan to find a valid start char. This is based on the principle
       that theres a good chance the string being searched contains lots of stuff
       that cant be a start char.
     */
    fail[ 0 ] = fail[ 1 ] = 0;
    DEBUG_TRIE_COMPILE_r({
        re_indentf("Stclass Failtable (%" U32uf " states): 0",
                      depth, numstates
        );
        for( q_read = 1; q_read < numstates; q_read++ ) {
            re_printf(", %" U32uf, fail[q_read]);
        }
        re_printf("\n");
    });
    Safefree(q);
    /*RExC_seen |= REG_TRIEDFA_SEEN;*/
    return stclass;
}
