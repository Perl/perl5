#!./perl
#
# All the tests in this file are ones that run exceptionally slowly
# (each test taking seconds or even minutes) in the absence of particular
# optimisations. Thus it is a sort of canary for optimisations being
# broken.
#
# Although it includes a watchdog timeout, this is set to a generous limit
# to allow for running on slow systems; therefore a broken optimisation
# might be indicated merely by this test file taking unusually long to
# run, rather than actually timing out.
#

BEGIN {
    chdir 't' if -d 't';
    @INC = ('../lib');
    require './test.pl';
}
use Config;

use strict;
use warnings;
use 5.010;

$| = 1;

plan tests => 4;

watchdog(60);

SKIP: {
    # RT #121975 / GH #13878 COW speedup lost after e8c6a474

    # without COW, this test takes minutes; with COW, its less than a
    # second
    #
    skip "PERL_NO_COW", 1 if $Config{ccflags} =~ /PERL_NO_COW/;

    my ($x, $y);
    $x = "x" x 1_000_000;
    $y = $x for 1..1_000_000;
    pass("COW 1Mb strings");
}

{
    # GH #24531: substr wasn't updating the UTF-8 position cache.
    local ${^UTF8CACHE} = 1; # enable cache, disable debugging
    my $s = "\x{100}" x 1_000_000;
    my $part;
    $part = substr($s, 500_000, 10) for 1..100_000;
    is($part, "\x{100}" x 10, 'repeated substr on a UTF-8 string');
}

{
    local ${^UTF8CACHE} = 1;
    my $captures = 200;
    my $pattern = '(.)' x $captures;
    my $s = "\x{100}" x 1_000_000;
    $s =~ /$pattern\z/ or die 'offset performance match failed';
    my $end;
    for (1..100) {
        $end = $+[$_] for 0..$captures;
    }
    is($end, 1_000_000, 'repeated UTF-8 capture offset reads');
}

{
    my $s = 'x' x 2_000_000;
    substr($s, 0, 1) = 'x';
    Internals::SvREADONLY($s, 1);
    my $count = 0;
    ++$count while $s =~ /(.)/g;
    is($count, 2_000_000, 'scalar /g on a non-COW subject');
}

watchdog(0);

1;
