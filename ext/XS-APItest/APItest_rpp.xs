MODULE = XS::APItest  PACKAGE = XS::APItest::RPP

# Test the rpp_foo() reference-counted stack API


# call_rpp_fn(): this XSUB invokes one of many rpp_foo() functions depending
# on the value of rpp_ix.
#
# It sets up a new stack with suitable initial contents, calls the
# relevant rpp_ function, then copies anything on the new stack back to
# the old stack (along with a second IV SV for each value which gives the
# SV's reference count at the time), and returns it to the test program
# for analysis.

void
call_rpp_fn(     \
    int rpp_ix,  \
    IV nbase,    \
    IV ndiff,    \
    ...          \
)
  PPCODE:

    IV nret = nbase + ndiff;
    /* return a Sv/SvREFCNT(sv) pair for each SV on the inner stack,
     * plus the inner stack size */
    EXTEND(SP, nret*2 + 1);
    SV **osp = SP + 4; /* start of the base SVs */

    /* The current stack is always non-RC.
     * Do the actual rpp function call on a fresh stack, which will
     * be RC or non-RC depending on PERL_RC_STACK.
     */
#ifdef PERL_RC_STACK
    push_stackinfo(PERLSI_UNKNOWN, 1);
#else
    push_stackinfo(PERLSI_UNKNOWN, 0);
#endif

    /* The new stack needs to be big enough hold the base SVs plus
     * anything the function call itself may push */
    rpp_extend(nbase + (ndiff > 0 ? ndiff : 0));

    /* Copy some base SVs to the new stack which can be popped /
     * replaced / added to as appropriate */
    for (IV i = 0; i < nbase; i++)
        rpp_push_1(*osp++);

    /* At this point osp points to first of the SVs (if any) pushed after
     * the base SVs by the caller and intended to be used arguments
     * to the  rpp function.
     */

    switch (rpp_ix) {
    case RPP_EXTEND:
        rpp_extend(SvIV(osp[0]));
        break;

    case RPP_PUSH_1:
        rpp_push_1(osp[0]);
        break;

    case RPP_PUSH_2:
        rpp_push_2(osp[0], osp[1]);
        break;

    case RPP_XPUSH_1:
        rpp_xpush_1(osp[0]);
        break;

    case RPP_XPUSH_2:
        rpp_xpush_2(osp[0], osp[1]);
        break;

    case RPP_PUSH_1_NORC:
        SvREFCNT_inc(osp[0]); /* compensate for _norc */
        rpp_push_1_norc(osp[0]);
        break;

    case RPP_PUSH_IMM:
        rpp_push_IMM(&PL_sv_yes);
        break;

    case RPP_XPUSH_IMM:
        rpp_xpush_IMM(&PL_sv_yes);
        break;

    case RPP_POPFREE_1:
        rpp_popfree_1();
        break;

    case RPP_POPFREE_2:
        rpp_popfree_2();
        break;

    case RPP_POPFREE_TO:
        rpp_popfree_to(PL_stack_base + SvIV(osp[0]));
        break;

    case RPP_OBLITERATE_STACK_TO:
    {
        /* make a non-RC duplicate of everything on the stack */
        ptrdiff_t n = PL_stack_sp - PL_stack_base;
        rpp_extend(n);
        for (int i = 1; i <= n; i++)
            PL_stack_base[n+i] = PL_stack_base[i];
        PL_stack_sp += n;
#ifdef PERL_RC_STACK
        assert(!PL_curstackinfo->si_stack_nonrc_base);
        PL_curstackinfo->si_stack_nonrc_base = n + 1;
#endif

        rpp_obliterate_stack_to(SvIV(osp[0]));
        break;
    }

    case RPP_POPFREE_1_NN:
        rpp_popfree_1_NN();
        break;

    case RPP_POPFREE_2_NN:
        rpp_popfree_2_NN();
        break;

    case RPP_POPFREE_TO_NN:
        rpp_popfree_to_NN(PL_stack_base + SvIV(osp[0]));
        break;

    case RPP_POP_1_NORC:
    {
        SV *sv = rpp_pop_1_norc();
        rpp_push_1_norc(sv); /* return value on stack for testing */
        break;
    }

    case RPP_REPLACE_1_1:
        rpp_replace_1_1(osp[0]);
        break;

    case RPP_REPLACE_1_1_NORC:
        SvREFCNT_inc(osp[0]); /* compensate for _norc */
        rpp_replace_1_1_norc(osp[0]);
        break;

    case RPP_REPLACE_2_1:
        rpp_replace_2_1(osp[0]);
        break;

    case RPP_REPLACE_2_1_NORC:
        SvREFCNT_inc(osp[0]); /* compensate for _norc */
        rpp_replace_2_1_norc(osp[0]);
        break;

    case RPP_REPLACE_AT:
        rpp_replace_at(PL_stack_base + SvIV(osp[0]), osp[1]);
        break;

    case RPP_REPLACE_AT_NORC:
        SvREFCNT_inc(osp[1]); /* compensate for _norc */
        rpp_replace_at_norc(PL_stack_base + SvIV(osp[0]), osp[1]);
        break;

    case RPP_REPLACE_1_1_NN:
        rpp_replace_1_1_NN(osp[0]);
        break;

    case RPP_REPLACE_1_1_NORC_NN:
        SvREFCNT_inc(osp[0]); /* compensate for _norc */
        rpp_replace_1_1_norc_NN(osp[0]);
        break;

    case RPP_REPLACE_2_1_NN:
        rpp_replace_2_1_NN(osp[0]);
        break;

    case RPP_REPLACE_2_1_NORC_NN:
        SvREFCNT_inc(osp[0]); /* compensate for _norc */
        rpp_replace_2_1_norc_NN(osp[0]);
        break;

    case RPP_REPLACE_1_IMM_NN:
        rpp_replace_1_IMM_NN(&PL_sv_yes);
        break;

    case RPP_REPLACE_2_IMM_NN:
        rpp_replace_2_IMM_NN(&PL_sv_yes);
        break;

    case RPP_REPLACE_AT_NN:
        rpp_replace_at_NN(PL_stack_base + SvIV(osp[0]), osp[1]);
        break;

    case RPP_REPLACE_AT_NORC_NN:
        SvREFCNT_inc(osp[1]); /* compensate for _norc */
        rpp_replace_at_norc_NN(PL_stack_base + SvIV(osp[0]), osp[1]);
        break;

    case RPP_CONTEXT:
        rpp_context(PL_stack_base + SvIV(osp[0]),
                    (U8)SvIV(osp[1]), (SSize_t)SvUV(osp[2]));
        break;

    case RPP_IS_LONE:
    {
        /* Create a temp SV to examine. Then push the boolean return
         * value of rpp_is_lone() applied to that SV. */

        SV *sv;
        rpp_extend(1);
        IV action = SvIV(osp[0]);

        switch (action) {
        case 0:
        case 1:
            sv = newSViv(888);
            if (action == 1) {
                /* make it no longer lone */
                SvREFCNT_inc(sv);
                (void)sv_2mortal(sv);
#ifdef PERL_RC_STACK
                /* on RC builds an SV can be on the stack *and* have
                 * one TEMP ref and still be regarded as lone. So
                 * make it really not lone.
                 */
                SvREFCNT_inc(sv);
                (void)sv_2mortal(sv);
#endif
            }
            break;
        case 2:
            sv = &PL_sv_yes; /* an immortal */
            break;

        default:
            croak("call_rpp_fn(): panic: unknown RPP_IS_LONE action value: %" IVdf "\n", action);
        }

        rpp_replace_at_norc(PL_stack_sp, sv);
        bool b = rpp_is_lone(sv);
        rpp_push_IMM(boolSV(b));
        /* make sure SV isn't freed before caller has processed it */
        SvREFCNT_inc(sv);
        (void)sv_2mortal(sv);
        break;
    }

    case RPP_STACK_IS_RC:
        rpp_replace_1_IMM_NN(boolSV(rpp_stack_is_rc()));
        break;


    default:
        croak("call_rpp_fn(): panic: unknown ix value: %d\n", rpp_ix);
    }

    IV actual_nret = (IV)(PL_stack_sp - PL_stack_base);
    *++SP = sv_2mortal(newSViv(actual_nret));

    /* Copy all results back to the base of the original stack frame,
     * along with their ref counts. SP still points to the old (and
     * pre-extended) stack */

    /* Can't easily extend original stack if more results than expected */
    if (actual_nret >  nret)
        actual_nret = nret;

    for (IV i = 0; i < actual_nret; i++) {
         SV *sv = PL_stack_base[i+1];
        *++SP = sv_2mortal(newSVuv((UV)(
                                SvIMMORTAL(sv) ? 999 : SvREFCNT(sv))));
        *++SP = sv;
    }

    rpp_popfree_to(PL_stack_base);
    pop_stackinfo();

    PUTBACK;
