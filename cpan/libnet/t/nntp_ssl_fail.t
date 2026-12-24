#!perl
#===============================================================================
#
# t/nntp_ssl_fail.t
#
# DESCRIPTION
#   Net::NNTP->new(SSL => 1) must not return a connection on which the TLS
#   handshake failed, and must use the first host in nntp_hosts for which
#   everything succeeds.
#
#   A dummy IO::Socket::SSL stands in for the real one, so the test never does
#   any real TLS and runs whether or not the real module is installed. The dummy
#   handshake succeeds or fails as told to, and either way then plays the part
#   of a server on 127.0.0.1 which sends a valid greeting, in clear if the
#   handshake failed.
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

use Test::More;

# The listening socket, the server's ends of the connections accepted from it,
# and whether each successive handshake should succeed
my ($listener, @accepted, @handshake_ok);

#===============================================================================
# INITIALIZATION
#===============================================================================

BEGIN {
    unless (eval { require Socket }) {
        plan skip_all => 'no Socket';
    }
    if (ord('A') == 193 && !eval { require Convert::EBCDIC; 1 }) {
        plan skip_all => 'EBCDIC but no Convert::EBCDIC';
    }

    # Must be in place before Net::NNTP is loaded
    package IO::Socket::SSL;
    require IO::Socket::INET;
    our $VERSION = '2.007';
    our @ISA     = qw(IO::Socket::INET);
    $INC{'IO/Socket/SSL.pm'} = __FILE__;
}

{
    package IO::Socket::SSL;

    sub can_client_sni { 0 }
    sub errstr         { 'dummy handshake failure' }

    # Like the real one, rebless the socket on success, but leave it open and in
    # its original class on failure
    sub start_SSL {
        my ($class, $sock) = @_;
        my $server = $listener->accept or die "accept: $!";
        push @accepted, $server;
        # the greeting, and the reply to MODE READER
        syswrite $server, "200 ready\r\n200 reader\r\n";
        return unless shift @handshake_ok;
        return bless $sock, $class;
    }
}

use Net::Config qw(%NetConfig);
use Net::NNTP qw();

$listener = IO::Socket::INET->new(
    Listen => 5, LocalAddr => '127.0.0.1', LocalPort => 0,
) or plan skip_all => "cannot listen on 127.0.0.1: $!";

plan tests => 10;

#===============================================================================
# SUBROUTINES
#===============================================================================

# Call new() with one host for each of the given handshake results. Returns the
# object, if any, and the number of hosts to which a connection was made.
sub connect_ssl {
    @handshake_ok = @_;
    @accepted     = ();
    local $NetConfig{nntp_hosts} = [ ('127.0.0.1') x @handshake_ok ];
    local @ENV{qw(NNTPSERVER NEWSHOST)};
    my $nntp = Net::NNTP->new(
        Port => $listener->sockport, SSL => 1, Timeout => 10,
    );
    return ($nntp, scalar @accepted);
}

#===============================================================================
# MAIN PROGRAM
#===============================================================================

my ($nntp, $count) = connect_ssl(0);
my $err = $@;
ok(!defined $nntp, 'one host: new fails if the handshake fails');
is($err, 'dummy handshake failure', 'one host: reason is in $@');

($nntp, $count) = connect_ssl(1);
isa_ok($nntp, 'IO::Socket::SSL', 'one host: object if the handshake succeeds');

($nntp, $count) = connect_ssl(1, 1);
isa_ok($nntp, 'IO::Socket::SSL', 'two hosts, both good: object');
is($count, 1, 'two hosts, both good: second not tried');

($nntp, $count) = connect_ssl(1, 0);
isa_ok($nntp, 'IO::Socket::SSL', 'two hosts, second bad: object');
is($count, 1, 'two hosts, second bad: second not tried');

($nntp, $count) = connect_ssl(0, 1);
isa_ok($nntp, 'IO::Socket::SSL', 'two hosts, first bad: object');
is($count, 2, 'two hosts, first bad: second tried');

($nntp, $count) = connect_ssl(0, 0);
ok(!defined $nntp, 'two hosts, both bad: new fails');

#===============================================================================
