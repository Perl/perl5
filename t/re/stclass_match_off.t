#!./perl
use strict;
use warnings;

$| = 1;

BEGIN {
    chdir 't' if -d 't';
    require './test.pl';
    set_up_inc('../lib');
    skip_all_if_miniperl("no dynamic loading on miniperl, no re::optimization");
    ${^RE_NO_STCLASS_MATCH} = 1;
}

use re ();
plan tests => 1;

my $off = re::optimization(qr/[ab]/);
ok(!$off->{stclass_match},"stclass_match: disabled by '\${^RE_NO_STCLASS_MATCH} = 1'");
