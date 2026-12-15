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

# A tied element holding a regexp is a PVLV that carries the regexp body,
# but SvRXOK and SvRX accept only an SVt_REGEXP.  [GH #13679]
TODO: {
    local $TODO = "GH #13679";

    tie my %h, 'CountFetch';
    $h{x} = $$qr;

    my ($ok) = svrxok($h{x});
    ok($ok, "SvRXOK accepts a tied hash element holding a regexp");

    my ($is_rx, $same, $temp, $pat) = svrx($h{x});
    ok($is_rx, "SvRX on a tied hash element returns an SVt_REGEXP");
    ok($temp, "that copy is a temporary");
    is($pat, $wrapped, "that copy has the pattern");

    my $r = \$h{x};
    my $fetched = $$r;

    ($ok) = svrxok($r);
    ok($ok, "SvRXOK accepts a reference to a fetched tied hash element");

    my $rx_allocated;
    ($is_rx, $same, $temp, $pat, $rx_allocated) = svrx($r);
    ok($is_rx, "SvRX on that reference returns an SVt_REGEXP");
    ok($temp, "that copy is a temporary");
    is($pat, $wrapped, "that copy has the pattern");
    is($rx_allocated, 1, "SvRX allocates only the copy");

    tie my @a, 'CountFetchArray';
    $a[0] = $$qr;

    ($ok) = svrxok($a[0]);
    ok($ok, "SvRXOK accepts a tied array element holding a regexp");

    ($is_rx, $same, $temp, $pat) = svrx($a[0]);
    ok($is_rx, "SvRX on a tied array element returns an SVt_REGEXP");
    ok($temp, "that copy is a temporary");
    is($pat, $wrapped, "that copy has the pattern");
}

done_testing();
