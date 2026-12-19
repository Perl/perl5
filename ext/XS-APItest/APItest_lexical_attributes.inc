/* At compiletime of `my sub` or anon subs, we only see the protocv when we
 * apply attributes to it. But during runtime of the associated .t test file
 * in pureperl, it can only see the runtime-cloned CV. Thus, we need this
 * extra piece of magic to copy the attribute application from the protocv to
 * the cloned CV so the test can see it.
 */

static MAGIC *magic_copyattr_clone_cv(pTHX_ SV *ncv, SV *protocv, MAGIC *protomg)
{
    SV *attrvalue = MgAUXSV(protomg);

    SV *keysv = newSVpvs_flags("red/", SVs_TEMP);
    sv_catpvf(keysv, "%" UVxf, PTR2UV(ncv));

    HV *applied_hv = get_hv("main::ATTRIBUTES_APPLIED", GV_ADD);
    hv_store_ent(applied_hv, keysv, newSVsv(attrvalue), 0);

    return NULL;
}

static const struct CodeMagicFunctions funcs_copyattr = {
    .ver = 2,
    .shape = MGv2s_CODE,

    .clone_cv = &magic_copyattr_clone_cv,
};

static void
S_apply_attribute_red(pTHX_
    struct PerlAttributeTarget *target,
    SV *attrvalue, void *data)
{
    PERL_UNUSED_ARG(data);

    SV *keysv = newSVpvs_flags("red/", SVs_TEMP);

    switch (target->kind) {
        case PERL_ATTRTARGET_SV:
        {
            SV *sv = target->sv;
            if (SvTYPE(sv) == SVt_PVCV && CvHasNAME_HEK((CV *)sv)) {
                sv_catpvf(keysv, "%" UVxf "=%" HEKf, PTR2UV(sv), HEKfARG(CvNAME_HEK((CV *)sv)));
            }
            else
                sv_catpvf(keysv, "%" UVxf, PTR2UV(sv));

            if (SvTYPE(sv) == SVt_PVCV && CvCLONE(sv)) {
                sv_magicv2_add(sv, (const struct MagicFunctions *)&funcs_copyattr, 0, newSVsv(attrvalue));
            }
            break;
        }

        case PERL_ATTRTARGET_PKGSCOPED:
        {
            switch (SvTYPE(target->pkgscoped.sv)) {
                case SVt_PVAV: sv_catpvs(keysv, "@"); break;
                case SVt_PVCV: sv_catpvs(keysv, "&"); break;
                case SVt_PVHV: sv_catpvs(keysv, "%"); break;
                default:       sv_catpvs(keysv, "$"); break;
            }
            GV *gv = target->pkgscoped.namegv;
            HV *stash = GvSTASH(gv);
            sv_catpvn(keysv, HvNAME(stash), HvNAMELEN(stash));
            sv_catpvs(keysv, "::");
            sv_catpvn(keysv, GvNAME(gv), GvNAMELEN(gv));
            break;
        }

        case PERL_ATTRTARGET_LEXICAL:
            sv_catpvf(keysv, "my %" PNf, PNfARG(target->lexical.padname));
            break;

        default:
            croak("Unsure how to apply :red to a non-package scoped target");
    }

    HV *applied_hv = get_hv("main::ATTRIBUTES_APPLIED", GV_ADD);
    hv_store_ent(applied_hv, keysv, newSVsv(attrvalue), 0);
}

static const struct PerlAttributeDefinition attribute_red = {
    .flags = PERL_ATTRf_MAY_VALUE,
    .apply = &S_apply_attribute_red,
};

/*
 * Local variables:
 * mode: c
 * End:
 *
 * ex: set ts=8 sts=4 sw=4 et ft=c:
 */
