#!perl
#
# Test the rpp_foo() reference-counted stack API

use warnings;
use strict;
use Test::More;
use XS::APItest;


# The expected ref count of each SV left on the stack after the return
# from the rpp_foo() call.
# On non-RC builds, they typically just have the ref from @base; while
# on RC builds they acquire two extra refs from being pushed on
# the stack when calling call_rpp_fn() and from call_rpp_fn() itself
# pushing them onto the inner stack. For _norc variants, the non-RC build
# case gets an extra ref count from the temps stack.

my $is_rc = (Internals::stack_refcounted() & 1) ? 1 : 0;
my $erc   = $is_rc ? 3 : 1; # expected ref count of returned SVs
my $erc_n = $is_rc ? 3 : 2; # ditto for rpp_foo_norc variants
my $erc_i = 999;            # IMM variants: the refcnt of immortals as
                            # returned by call_rpp_fn() is always faked up.

# Values to always populate the new stack with before calling the function
my @base = qw(base0 base1 base2);
my $nbase = @base;
# What to expect of the returned refcount / base pairs.
# The *1 and *2 variants are with one or two base items popped off the
# stack.
my @ebase =  map { ($erc, $_) } @base;
my @ebase1 =  @ebase;  pop @ebase1; pop @ebase1;
my @ebase2 =  @ebase1; pop @ebase2; pop @ebase2;

# Tests:
# ndiff is the difference in size of the stack before and after the
# rpp_function is called. So e.g. rpp_push_2() is +2, while
# rpp_popfree_1() is -1.

my @tests = (
     # name,             ndiff,  [ args to pass to rpp function ],
     #                           [ expected final contents of stack ]

    [ "RPP_EXTEND",          0,  [ 9 ],
                                 [ @ebase,                          ] ],


    [ "RPP_PUSH_1",          1,  [ "arg0" ],
                                 [ @ebase, $erc,   "arg0"           ] ],

    [ "RPP_PUSH_2",          2,  [ "arg0", "arg1" ],
                                 [ @ebase, $erc,   "arg0" , $erc, "arg1"  ] ],

    [ "RPP_XPUSH_1",         1,  [ "arg0" ],
                                 [ @ebase, $erc,   "arg0"           ] ],

    [ "RPP_XPUSH_2",         2,  [ "arg0", "arg1" ],
                                 [ @ebase, $erc,   "arg0" , $erc, "arg1"  ] ],

    [ "RPP_PUSH_1_NORC",     1,  [ "arg0" ],
                                 [ @ebase, $erc_n, "arg0"           ] ],

    [ "RPP_PUSH_IMM",        1,  [],
                                 [ @ebase, $erc_i,  1               ] ],

    [ "RPP_XPUSH_IMM",       1,  [],
                                 [ @ebase, $erc_i,  1               ] ],



    [ "RPP_POPFREE_1",      -1,  [],
                                 [ @ebase1,                         ] ],

    [ "RPP_POPFREE_2",      -2,  [],
                                 [ @ebase2,                         ] ],

    [ "RPP_POPFREE_TO",     -2,  [ 1 ],
                                 [ @ebase2,                         ] ],

    [ "RPP_OBLITERATE_STACK_TO", -2,  [ 1 ],
                                 [ @ebase2,                         ] ],

    [ "RPP_POPFREE_1_NN",   -1,  [],
                                 [ @ebase1,                         ] ],

    [ "RPP_POPFREE_2_NN",   -2,  [],
                                 [ @ebase2,                         ] ],

    [ "RPP_POPFREE_TO_NN",  -2,  [ 1 ],
                                 [ @ebase2,                         ] ],

    # ndiff is zero here because call_rpp_fn() pushes the popped value
    # back on the stack before returning so that its value and ref count
    # can be tested.
    [ "RPP_POP_1_NORC",      0,  [],
                                 [ @ebase1, $erc_n, "base2"         ] ],



    [ "RPP_REPLACE_1_1",        0, [ "arg0" ],
                                   [ @ebase1, $erc, "arg0",           ] ],

    [ "RPP_REPLACE_1_1_NORC",   0, [ "arg0" ],
                                   [ @ebase1, $erc_n, "arg0",         ] ],

    [ "RPP_REPLACE_2_1",       -1, [ "arg0" ],
                                   [ @ebase2, $erc, "arg0",           ] ],

    [ "RPP_REPLACE_2_1_NORC",  -1, [ "arg0" ],
                                   [ @ebase2, $erc_n, "arg0",         ] ],

    [ "RPP_REPLACE_AT",         0, [ $nbase, "arg0" ],
                                   [ @ebase1, $erc, "arg0",           ] ],

    [ "RPP_REPLACE_AT_NORC",    0, [ $nbase, "arg0" ],
                                   [ @ebase1, $erc_n, "arg0",         ] ],

    [ "RPP_REPLACE_1_1_NN",     0, [ "arg0" ],
                                   [ @ebase1, $erc, "arg0",           ] ],

    [ "RPP_REPLACE_1_1_NORC_NN",0, [ "arg0" ],
                                   [ @ebase1, $erc_n, "arg0",         ] ],

    [ "RPP_REPLACE_2_1_NN",    -1, [ "arg0" ],
                                   [ @ebase2, $erc, "arg0",           ] ],

    [ "RPP_REPLACE_2_1_NORC_NN",-1,[ "arg0" ],
                                   [ @ebase2, $erc_n, "arg0",         ] ],

    [ "RPP_REPLACE_1_IMM_NN",   0, [],
                                   [ @ebase1, $erc_i, 1,              ] ],

    [ "RPP_REPLACE_2_IMM_NN",  -1, [],
                                   [ @ebase2, $erc_i, 1,              ] ],

    [ "RPP_REPLACE_AT_NN",      0, [ $nbase, "arg0" ],
                                   [ @ebase1, $erc, "arg0",           ] ],

    [ "RPP_REPLACE_AT_NORC_NN", 0, [ $nbase, "arg0" ],
                                   [ @ebase1, $erc_n, "arg0",         ] ],

                                      # mark gimme extra
    [ ["RPP_CONTEXT", "void"   ], -2, [ $nbase-2, G_VOID, 1 ],
                                      [ @ebase2                       ] ],

    [ ["RPP_CONTEXT", "scalar" ], -1, [ $nbase-2, G_SCALAR, 0 ],
                                      [ @ebase[0,1,4,5]               ] ],

    [ ["RPP_CONTEXT", "scalar0"], -1, [ $nbase-2, G_SCALAR, 2 ],
                                      [ @ebase2, $erc_i, undef        ] ],

    [ ["RPP_CONTEXT", "list"   ], -1, [ $nbase-2, G_LIST, 1 ],
                                      [ @ebase1                       ] ],


    [ ["RPP_IS_LONE", "tmp" ],     1, [ 0 ],
                                      [ @ebase1, 2,        888, $erc_i, "1"] ],

    [ ["RPP_IS_LONE", "tmp2" ],    1, [ 1 ],
                                      [ @ebase1, 3+$is_rc, 888, $erc_i, "" ] ],

    [ ["RPP_IS_LONE", "imm"  ],    1, [ 2 ],
                                      [ @ebase1, $erc_i,   "1", $erc_i, "" ] ],

    [ "RPP_STACK_IS_RC",         0,  [],
                                     [ @ebase1, $erc_i, $is_rc ? "1" : ""  ] ],
);


my @enums; # ("RPP_PUSH_1", "RPP_POP_FREE_1",  ...)
my %enums; # ("RPP_PUSH_1" -> 0, "RPP_POP_FREE_1" => 1, ...)

{
    # Parse the .inc file to get the enum values of all the RPP_FOOs
    # which call_rpp_fn() is expected to know about.
    # Populate @enums and %enums

    my $file = 'APItest_rpp.inc';

    open my $fh, "<", $file
        or die "rpp.t: can't open $file: $!\n";

    while (<$fh>) {
        if (/^\s+(RPP_\w+),?\s*$/) {
            $enums{$1} = @enums;
            push @enums, $1;
        }
    }
}

my %unseen_enums = %enums;

for my $test (@tests) {
    my ($name, $ndiff, $args, $expected) = @$test;
    my $desc = $name;
    # handle name being [ "RPP_FOO", "description modifier" ]
    if (ref($name)) {
        $desc = "$name->[0] ($name->[1])";
        $name = $name->[0];
    }
    my $ix = $enums{$name};

    my ($real_nret, @ret)  = call_rpp_fn($ix, $nbase, $ndiff,
                                            @base, @$args);

    is($real_nret, $nbase+$ndiff, "$desc: corrrect number of return values");
    ok(@ret % 2 == 0,     "$desc: even return value / refcount pairs");
    is_deeply(\@ret, $expected, "$desc expected return value(s)")
        or do { require Data::Dumper; diag Data::Dumper::Dumper(\@ret); };

    delete $unseen_enums{$name};
}


# Check all enums have tests

ok(!%unseen_enums, "all emums have tests")
    or diag "missing tests for: " . join ", ", sort keys %unseen_enums;

done_testing();
