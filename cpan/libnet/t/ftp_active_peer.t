#!perl
#===============================================================================
#
# t/ftp_active_peer.t
#
# DESCRIPTION
#   In active mode the data connection must come from the host at the other end
#   of the control connection.
#   A scripted server on 127.0.0.1 opens an intruding connection from 127.0.0.2
#   after each PORT, then the real data connection from 127.0.0.1. Tests 2-3 run
#   a session with no intruder (pass before and after); tests 4-5 check the
#   download and the upload with the intruder: they fail on the unpatched code
#   (the client reads the intruder's data and sends the upload to it) and pass
#   with the fix; test 6 checks put() still succeeds. Skips when fork is
#   unavailable or 127.0.0.2 cannot be used as a source address.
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
my $alt = IO::Socket::INET->new(
    PeerAddr => '127.0.0.1', PeerPort => $probe->sockport,
    LocalAddr => '127.0.0.2', Timeout => 5,
) or plan skip_all => "cannot connect from 127.0.0.2: $!";
close $alt;
close $probe;

plan tests => 6;

use_ok('Net::FTP');

my $REAL  = "data from server\n";
my $FAKE  = "data from intruder\n";
my $UPLOAD = "uploaded body\n";

#===============================================================================
# SUBROUTINES
#===============================================================================

sub run_session {
    my ($intrude) = @_;
    my $l = IO::Socket::INET->new(
        Listen => 1, LocalAddr => '127.0.0.1', LocalPort => 0, ReuseAddr => 1,
    ) or die "listen: $!";
    pipe(my $rd, my $wr) or die "pipe: $!";
    my $pid = fork;
    die "fork: $!" unless defined $pid;
    if (!$pid) {
        close $rd;
        my $c = $l->accept or exit 1;
        $c->autoflush(1);
        my ($host, $port, $intruder);
        print $c "220 ready\r\n";
        while (defined(my $line = <$c>)) {
            $line =~ s/\r?\n\z//;
            my ($cmd, $arg) = split / /, $line, 2;
            $cmd = uc $cmd;
            if ($cmd eq 'USER') { print $c "331 pass\r\n"; next }
            if ($cmd eq 'PASS') { print $c "230 ok\r\n"; next }
            if ($cmd eq 'TYPE') { print $c "200 type\r\n"; next }
            if ($cmd eq 'PORT') {
                my @n = split /,/, $arg;
                ($host, $port) = (join('.', @n[0 .. 3]), $n[4] * 256 + $n[5]);
                if ($intrude) {
                    $intruder = IO::Socket::INET->new(
                        PeerAddr => $host, PeerPort => $port,
                        LocalAddr => '127.0.0.2', Timeout => 5,
                    );
                    if ($intruder) { syswrite $intruder, $FAKE; shutdown $intruder, 1 }
                }
                print $c "200 port\r\n";
                next;
            }
            if ($cmd eq 'RETR' or $cmd eq 'STOR') {
                print $c "150 opening\r\n";
                my $d = IO::Socket::INET->new(
                    PeerAddr => $host, PeerPort => $port,
                    LocalAddr => '127.0.0.1', Timeout => 5,
                ) or do { print $c "425 no data connection\r\n"; next };
                if ($cmd eq 'RETR') {
                    syswrite $d, $REAL;
                } else {
                    local $/;
                    my $got = <$d>;
                    print $wr defined $got ? $got : '';
                }
                close $d;
                print $c "226 done\r\n";
                next;
            }
            if ($cmd eq 'QUIT') { print $c "221 bye\r\n"; last }
            print $c "502 no\r\n";
        }
        close $wr;
        exit 0;
    }
    close $wr;
    my $ftp = Net::FTP->new('127.0.0.1', Port => $l->sockport,
                            Passive => 0, Timeout => 10)
        or die "connect: $@";
    close $l;
    $ftp->login('user', 'pass') or die 'login: ' . $ftp->message;
    $ftp->binary;
    my $got = '';
    open my $out, '>', \$got or die;
    $ftp->get('file', $out);
    close $out;
    open my $in, '<', \$UPLOAD or die;
    my $ok = $ftp->put($in, 'up');
    $ftp->quit;
    my $stored = do { local $/; <$rd> };
    waitpid $pid, 0;
    return ($got, $stored, $ok);
}

#===============================================================================
# MAIN PROGRAM
#===============================================================================

my ($got, $stored) = run_session(0);
is($got,    $REAL,   'download without an intruder');
is($stored, $UPLOAD, 'upload without an intruder');

my $ok;
($got, $stored, $ok) = run_session(1);
is($got,    $REAL,   'download ignores a connection from another host');
is($stored, $UPLOAD, 'upload reaches the server despite another host');
ok($ok, 'put succeeds');

#===============================================================================
