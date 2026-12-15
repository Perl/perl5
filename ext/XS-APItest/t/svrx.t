#!perl

# Test SvRX() and SvRXOK()

use strict;
use warnings;

use Test::More;
use XS::APItest;

# A tied hash whose FETCH counts its calls.
package CountFetch {
    require Tie::Hash;
    our @ISA = 'Tie::StdHash';
    our $fetches = 0;

    sub FETCH { $fetches++; $_[0]->SUPER::FETCH($_[1]) }
}

# The same for a tied array.
package CountFetchArray {
    require Tie::Array;
    our @ISA = 'Tie::StdArray';
    our $fetches = 0;

    sub FETCH { $fetches++; $_[0]->SUPER::FETCH($_[1]) }
}

my $qr = qr/foo/;
my $wrapped = "$qr";

# A real REGEXP, directly and through a reference.
{
    my $plain = $$qr;

    my ($ok, $allocated) = svrxok($plain);
    ok($ok, "SvRXOK accepts a REGEXP");
    is($allocated, 0, "SvRXOK allocates nothing for a REGEXP");

    ($ok, $allocated) = svrxok($qr);
    ok($ok, "SvRXOK accepts a reference to a REGEXP");
    is($allocated, 0, "SvRXOK allocates nothing for a reference");

    my ($is_rx, $same, $temp, $pat, $rx_allocated) = svrx($plain);
    ok($is_rx, "SvRX on a REGEXP returns an SVt_REGEXP");
    ok($same, "SvRX on a REGEXP returns that REGEXP");
    ok(!$temp, "SvRX on a REGEXP does not return a temporary");
    is($pat, $wrapped, "SvRX on a REGEXP has its pattern");
    is($rx_allocated, 0, "SvRX allocates nothing for a REGEXP");

    ($is_rx, $same, $temp, $pat, $rx_allocated) = svrx($qr);
    ok($is_rx, "SvRX on a reference returns an SVt_REGEXP");
    ok($same, "SvRX on a reference returns the referenced REGEXP");
    ok(!$temp, "SvRX on a reference does not return a temporary");
    is($pat, $wrapped, "SvRX on a reference has its pattern");
    is($rx_allocated, 0, "SvRX allocates nothing for a reference");
}

# A tied hash element holding a regexp is a PVLV that carries the regexp
# body.  SvRXOK accepts it without a copy.  SvRX returns a mortal copy,
# since the element can be given a new value while the caller holds the
# result.
{
    tie my %h, 'CountFetch';
    $h{x} = $$qr;

    $CountFetch::fetches = 0;
    my ($ok) = svrxok($h{x});
    ok($ok, "SvRXOK accepts a tied hash element holding a regexp");
    is($CountFetch::fetches, 1, "SvRXOK fetches the element once");

    $CountFetch::fetches = 0;
    my ($is_rx, $same, $temp, $pat) = svrx($h{x});
    is($CountFetch::fetches, 1, "SvRX fetches the element once");
    ok($is_rx, "SvRX on a tied hash element returns an SVt_REGEXP");
    ok(!$same, "SvRX on a tied hash element returns a copy");
    ok($temp, "that copy is a temporary");
    is($pat, $wrapped, "that copy has the pattern");

    # Through a reference the element is not fetched again, so this
    # isolates the cost of the checks themselves.
    my $r = \$h{x};
    my $fetched = $$r;

    $CountFetch::fetches = 0;
    my $allocated;
    ($ok, $allocated) = svrxok($r);
    ok($ok, "SvRXOK accepts a reference to a fetched tied hash element");
    is($CountFetch::fetches, 0, "SvRXOK does not fetch through the reference");
    is($allocated, 0, "SvRXOK makes no copy of the element");

    my $rx_allocated;
    ($is_rx, $same, $temp, $pat, $rx_allocated) = svrx($r);
    is($CountFetch::fetches, 0, "SvRX does not fetch through the reference");
    ok($is_rx, "SvRX on that reference returns an SVt_REGEXP");
    ok(!$same, "SvRX on that reference returns a copy");
    ok($temp, "that copy is a temporary");
    is($pat, $wrapped, "that copy has the pattern");
    is($rx_allocated, 1, "SvRX allocates only the copy");
}

# A tied array element holding a regexp behaves the same way.
{
    tie my @a, 'CountFetchArray';
    $a[0] = $$qr;

    $CountFetchArray::fetches = 0;
    my ($ok) = svrxok($a[0]);
    ok($ok, "SvRXOK accepts a tied array element holding a regexp");
    is($CountFetchArray::fetches, 1, "SvRXOK fetches the array element once");

    $CountFetchArray::fetches = 0;
    my ($is_rx, $same, $temp, $pat) = svrx($a[0]);
    is($CountFetchArray::fetches, 1, "SvRX fetches the array element once");
    ok($is_rx, "SvRX on a tied array element returns an SVt_REGEXP");
    ok(!$same, "SvRX on a tied array element returns a copy");
    ok($temp, "that copy is a temporary");
    is($pat, $wrapped, "that copy has the pattern");
}

# A substr() lvalue a regexp was assigned through also holds the regexp
# body, but it is a plain lvalue, not a regexp.
{
    my $str = "abc";
    my $lv = \substr($str, 0, 1);
    $$lv = $$qr;

    my ($ok, $allocated) = svrxok($lv);
    ok(!$ok, "SvRXOK rejects a substr lvalue holding a regexp");
    is($allocated, 0, "SvRXOK allocates nothing for that lvalue");
    is(scalar(() = svrx($lv)), 0,
       "SvRX returns NULL for a substr lvalue holding a regexp");
}

# Values that are not regexps.
{
    tie my %h, 'CountFetch';
    $h{s} = "foo";

    my @cases = (
        [ "undef",                  undef ],
        [ "a string",               "foo" ],
        [ "a string like a regexp", $wrapped ],
        [ "a number",               42 ],
        [ "an array reference",     [] ],
        [ "a scalar reference",     \"foo" ],
        [ "a reference to a qr",    \$qr ],
    );
    for my $case (@cases) {
        my ($name, $value) = @$case;
        my ($ok) = svrxok($value);
        ok(!$ok, "SvRXOK rejects $name");
        is(scalar(() = svrx($value)), 0, "SvRX returns NULL for $name");
    }

    $CountFetch::fetches = 0;
    my ($ok) = svrxok($h{s});
    ok(!$ok, "SvRXOK rejects a tied element holding a string");
    is($CountFetch::fetches, 1, "SvRXOK fetches that element once");
    is(scalar(() = svrx($h{s})), 0,
       "SvRX returns NULL for a tied element holding a string");
}

done_testing();
