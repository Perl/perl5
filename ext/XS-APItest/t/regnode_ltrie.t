#!perl

use strict;
use warnings;
use Test::More tests => 6;
use XS::APItest;

my $checks = XS::APItest::regnode_ltrie_accessors();
my $is_long = shift @$checks;
ok($is_long, 'LTRIE metadata selects an argument-held next offset');

SKIP: {
    skip('LTRIE does not select the long-offset layout', 5) unless $is_long;

    my @names = (
        'next offset preserves a distance of 65536',
        'trie data index is preserved beside the wide next offset',
        'regnext follows the wide offset',
        'changing the data index preserves the next offset',
        'changing the next offset preserves the data index',
    );
    ok(shift @$checks, $_) for @names;
}
