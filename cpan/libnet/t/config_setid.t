#!perl
#===============================================================================
#
# t/config_setid.t
#
# DESCRIPTION
#   Net::Config must not run the user's .libnetrc file in a set-uid or set-gid
#   process, i.e. if the real and effective user or group IDs differ.
#
#   Really changing the IDs needs root, so the variables which hold them are
#   temporarily replaced with ordinary ones instead, and Net::Config is loaded
#   afresh for each case. getpwuid() is overridden to point the home directory
#   at a temporary directory.
#
# COPYRIGHT
#   Copyright (C) 2026 Steve Hay.  All rights reserved.
#
# LICENCE
#   This script is free software; you can redistribute it and/or modify it under
#   the same terms as Perl itself, i.e. under the terms of either the GNU
#   General Public License or the Artistic License, as specified in the LICENCE
#   file.
#
#===============================================================================

use 5.008001;

use strict;
use warnings;

use File::Temp qw(tempdir);
use Scalar::Util qw(dualvar);
use Test::More;

my $home;
our $libnetrc_run;

BEGIN {
    if (!eval { require Socket }) {
        plan skip_all => 'no Socket';
    }
    elsif (ord('A') == 193 && !eval { require Convert::EBCDIC }) {
        plan skip_all => 'EBCDIC but no Convert::EBCDIC';
    }

    # Must be in place before Net::Config is compiled
    no warnings 'once';
    *CORE::GLOBAL::getpwuid = sub { ((undef) x 7, $home) };
}

plan tests => 5;

#===============================================================================
# SUBROUTINES
#===============================================================================

# Load Net::Config with the given real and effective user and group IDs. Returns
# true if .libnetrc was run, whether or not its settings were then used.
sub load_config {
    my ($ruid, $euid, $rgid, $egid) = @_;

    # As a number, the real $( and $) are just the group ID, but as a string they
    # are followed by the list of supplementary groups
    $_ = dualvar($_, "$_ $_ 7") foreach $rgid, $egid;

    no strict 'refs'; ## no critic (TestingAndDebugging::ProhibitNoStrict)
    local *{'main::<'} = \$ruid;
    local *{'main::>'} = \$euid;
    local *{'main::('} = \$rgid;
    local *{'main::)'} = \$egid;

    local $SIG{__WARN__} = sub { warn @_ unless $_[0] =~ /redefined/ };
    delete $INC{'Net/Config.pm'};
    $libnetrc_run = 0;
    require Net::Config;

    return $libnetrc_run;
}

#===============================================================================
# MAIN PROGRAM
#===============================================================================

$home = tempdir(CLEANUP => 1);
open my $fh, '>', "$home/.libnetrc" or die "$home/.libnetrc: $!";
print $fh "\$main::libnetrc_run = 1;\n{ libnetrc_test => 1 }\n";
close $fh;

ok(load_config(5, 5, 6, 6), '.libnetrc run if real and effective IDs match');
{
    no warnings 'once';
    ok($Net::Config::NetConfig{libnetrc_test}, '... and its settings are used');
}
ok(!load_config(5, 8, 6, 6), '.libnetrc not run if user IDs differ');
ok(!load_config(5, 5, 6, 8), '.libnetrc not run if group IDs differ');
ok(!load_config(5, 8, 6, 8), '.libnetrc not run if both differ');

#===============================================================================
