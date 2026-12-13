#!perl
use strict;
use warnings;

require '../../t/test.pl';

use Config;
if (!$Config{useithreads}) {
    skip_all("keyword_plugin thread test requires threads");
}

plan(1);

local $::TODO = "statically linked XS::APItest warns about CHECK and INIT"
    if $Config{static_ext} =~ m|\bXS/APItest\b|;
fresh_perl_is( <<'----', <<'====', {}, "loading XS::APItest in threads works");
use strict;
use warnings;

use threads;

require '../../t/test.pl';
watchdog(5);

for my $t (1 .. 3) {
    threads->create(sub {
        require XS::APItest;
    })->join;
}

watchdog(0);

print "all is well\n";
----
all is well
====
