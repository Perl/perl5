#!./perl
# Tests the behavior of wait() on Windows at perl's limit of running children,
# for children from system(1, ...) and for pseudo-processes from fork().

BEGIN {
    chdir 't' if -d 't';
    @INC = '../lib';
    require "./test.pl";
    skip_all("windows specific test") unless $^O eq "MSWin32";
}

use strict;
use warnings;
use Config;

plan(tests => 6);
watchdog(30);

my %spawn = run_wait_children("spawn");
is($spawn{error}, "EAGAIN", "system(1, ...) fails with EAGAIN at the limit");
{
    local $::TODO = "wait() fails with more than 63 children";
    is($spawn{started}, 63, "system(1, ...) starts 63 children");
    is($spawn{wait}, "child", "wait() at the system(1, ...) child limit");
}

SKIP: {
    skip("no fork emulation", 3) unless $Config{d_pseudofork};
    my %fork = run_wait_children("fork");
    is($fork{error}, "EAGAIN", "fork() fails with EAGAIN at the limit");
    {
        local $::TODO = "wait() fails with more than 63 children";
        is($fork{started}, 63, "fork() starts 63 children");
        is($fork{wait}, "child", "wait() at the fork() child limit");
    }
}

sub run_wait_children {
    my ($kind) = @_;
    my $output = runperl(progfile => "win32/wait_children.pl",
                         args => [ $kind, tempfile() ], stderr => 1);
    note($output);
    return $output =~ /^(\w+)=(.*)$/mg;
}
