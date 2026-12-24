#!perl
#===============================================================================
#
# t/ftp_starttls.t
#
# DESCRIPTION
#   Reply lines that a server (or anyone on the path) sends in clear after the
#   234 reply to AUTH TLS must not be taken as replies to later commands.
#   A scripted server on 127.0.0.1 appends a complete line, or the start of one,
#   to the 234 reply. The TLS upgrade itself is stubbed out, so the test runs
#   without IO::Socket::SSL. Tests 2-4 run a session with nothing appended (pass
#   before and after); tests 5-7 check that PBSZ/PROT and the next command get
#   their own replies; tests 8-9 check that login() does not succeed on the
#   strength of a line sent in clear if the TLS handshake fails. Tests 5-7 and 9
#   fail on the unpatched code. Skips when fork is unavailable.
#
# COPYRIGHT
#   Original version by the CPAN Security Group (CPANSec).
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

use Config qw(%Config);
use IO::Socket::INET qw();
use Test::More;

BEGIN {
    plan skip_all => 'fork not available'
        unless $Config{d_fork} || $Config{d_pseudofork};
}

my $probe = IO::Socket::INET->new(
    Listen => 1, LocalAddr => '127.0.0.1', LocalPort => 0,
) or plan skip_all => "cannot listen on 127.0.0.1: $!";
close $probe;

plan tests => 9;

use_ok('Net::FTP');

#===============================================================================
# SUBROUTINES
#===============================================================================

# Connect to a server which appends $extra to its 234 reply, call starttls()
# with $connect_ssl standing in for the TLS handshake, then call $code.
# Returns the result of starttls(), the data connection protection level and the
# result of $code.
sub run_session {
    my ($extra, $connect_ssl, $code) = @_;
    my $l = IO::Socket::INET->new(
        Listen => 1, LocalAddr => '127.0.0.1', LocalPort => 0, ReuseAddr => 1,
    ) or die "listen: $!";
    my $pid = fork;
    die "fork: $!" unless defined $pid;
    if (!$pid) {
        my $c = $l->accept or exit 1;
        $c->autoflush(1);
        syswrite $c, "220 ready\r\n";
        while (defined(my $line = <$c>)) {
            $line =~ s/\r?\n\z//;
            if ($line =~ /^AUTH TLS/i) {
                # a single write, so that the client reads it all in one go
                syswrite $c, "234 proceed\r\n$extra";
                next;
            }
            if ($line =~ /^QUIT/i) { syswrite $c, "221 bye\r\n"; last }
            syswrite $c, "200 reply to [$line]\r\n";
        }
        exit 0;
    }
    my $ftp = Net::FTP->new('127.0.0.1', Port => $l->sockport, Timeout => 10)
        or die "connect: $@";
    close $l;
    my $ok;
    {
        no warnings qw(once redefine);
        local *Net::FTP::can_ssl     = sub { 1 };
        local *Net::FTP::is_SSL      = sub { 0 };
        local *Net::FTP::connect_SSL = $connect_ssl;
        $ok = $ftp->starttls;
    }
    my $result = $code->($ftp);
    my $prot = ${*$ftp}{'net_ftp_tlsprot'};
    $ftp->quit;
    waitpid $pid, 0;
    return ($ok, $prot, $result);
}

sub handshake_ok { 1 }

# IO::Socket::SSL closes the socket if the handshake fails
sub handshake_fails { $_[0]->close; return }

sub noop { my $ftp = shift; $ftp->quot('NOOP'); return scalar $ftp->message }

sub login { my $ftp = shift; return scalar $ftp->login('user', 'pass') }

#===============================================================================
# MAIN PROGRAM
#===============================================================================

my ($ok, $prot, $result) = run_session('', \&handshake_ok, \&noop);
ok($ok, 'starttls succeeds');
is($prot, 'P', 'data connections protected');
like($result, qr/^reply to \[NOOP\]/, 'NOOP gets its own reply');

($ok, $prot, $result) =
    run_session("500 sent in clear\r\n", \&handshake_ok, \&noop);
is($prot, 'P', 'line sent in clear does not answer PBSZ');
like($result, qr/^reply to \[NOOP\]/, 'later replies are not shifted');

($ok, $prot, $result) =
    run_session("500 sent in clear", \&handshake_ok, \&noop);
is($prot, 'P', 'part of a line sent in clear does not answer PBSZ');

($ok, $prot, $result) =
    run_session("230 sent in clear\r\n", \&handshake_fails, \&login);
ok(!$ok, 'starttls fails if the handshake fails');
ok(!$result, 'line sent in clear does not answer USER after failed handshake');

#===============================================================================
