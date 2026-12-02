/* helper C code for APItest_rpp.inc */

/* enum values for the call_rpp_fn() XSUB.
 * Note that this file is parsed by rpp.t, looking for lines starting
 * RPP_\w+, to get a list of the enum names and values.
 */

enum {
    RPP_EXTEND,

    RPP_PUSH_1,
    RPP_PUSH_2,
    RPP_XPUSH_1,
    RPP_XPUSH_2,
    RPP_PUSH_1_NORC,
    RPP_PUSH_IMM,
    RPP_XPUSH_IMM,

    RPP_POPFREE_1,
    RPP_POPFREE_2,
    RPP_POPFREE_TO,
    RPP_OBLITERATE_STACK_TO,
    RPP_POPFREE_1_NN,
    RPP_POPFREE_2_NN,
    RPP_POPFREE_TO_NN,
    RPP_POP_1_NORC,

    RPP_REPLACE_1_1,
    RPP_REPLACE_1_1_NORC,
    RPP_REPLACE_2_1,
    RPP_REPLACE_2_1_NORC,
    RPP_REPLACE_AT,
    RPP_REPLACE_AT_NORC,
    RPP_REPLACE_1_1_NN,
    RPP_REPLACE_1_1_NORC_NN,
    RPP_REPLACE_2_1_NN,
    RPP_REPLACE_2_1_NORC_NN,
    RPP_REPLACE_1_IMM_NN,
    RPP_REPLACE_2_IMM_NN,
    RPP_REPLACE_AT_NN,
    RPP_REPLACE_AT_NORC_NN,

    RPP_CONTEXT,

    RPP_IS_LONE,
    RPP_STACK_IS_RC

    /* these don't currently have tests:
     * RPP_TRY_AMAGIC_1
     * RPP_TRY_AMAGIC_2
     * RPP_INVOKE_XS
     * PUSH_STACKINFO
     * POP_STACKINFO
     * SWITCH_ARGSTACK
     */
};

/*
 * Local variables:
 * mode: c
 * End:
 *
 * ex: set ts=8 sts=4 sw=4 et ft=c:
 */
