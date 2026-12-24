#!perl
#===============================================================================
#
# t/starttls_queue_flush.t
#
# DESCRIPTION
#   Regression tests for starttls() in Net::FTP, Net::NNTP, Net::POP3 and
#   Net::SMTP: input read in clear before the TLS handshake, but not yet
#   consumed, must be discarded whether or not the handshake then succeeds.
#   Also checks that the connection is closed if the handshake fails, and that
#   Net::FTP::starttls() fails if PBSZ or PROT is refused.
#
#   Each client object is one end of a socketpair. The server's reply agreeing
#   to the upgrade is written to the other end with a complete extra line and
#   the start of another one appended, so that Net::Cmd::getline() itself
#   buffers the surplus. A dummy IO::Socket::SSL stands in for the real one, so
#   the test never does any real TLS and runs whether or not the real module is
#   installed. The dummy handshake writes the replies which the server would
#   send inside TLS.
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

use Test::More;

# What the dummy handshake should do, and the server's end of the connection
my ($handshake_ok, $tls_replies, $server);

#===============================================================================
# INITIALIZATION
#===============================================================================

BEGIN {
    unless (eval { require Socket; Socket->import(qw(AF_UNIX SOCK_STREAM)); 1 }) {
        plan skip_all => 'no Socket, or no AF_UNIX/SOCK_STREAM';
    }
    if (ord('A') == 193 && !eval { require Convert::EBCDIC; 1 }) {
        plan skip_all => 'EBCDIC but no Convert::EBCDIC';
    }
    unless (eval { socketpair(my $rd, my $wr, AF_UNIX(), SOCK_STREAM(), 0) }) {
        plan skip_all => 'socketpair not available: ' . ($@ || $!);
    }

    # Must be in place before the Net::* modules are loaded
    package IO::Socket::SSL;
    require IO::Socket::INET;
    our $VERSION = '2.007';
    our @ISA     = qw(IO::Socket::INET);
    $INC{'IO/Socket/SSL.pm'} = __FILE__;
}

{
    package IO::Socket::SSL;

    sub can_ipv6       { '' }
    sub can_client_sni { 0 }
    sub errstr         { 'dummy handshake failure' }
    sub is_SSL         { 0 }

    # Like the real one, close the socket on failure
    sub connect_SSL {
        my $self = shift;
        if (!$handshake_ok) {
            $self->close;
            return;
        }
        syswrite $server, $tls_replies;
        return $self;
    }

    # Like the real one, rebless the socket on success, but leave it open and in
    # its original class on failure
    sub start_SSL {
        my ($class, $sock) = @_;
        return if !$handshake_ok;
        syswrite $server, $tls_replies;
        return bless $sock, $class;
    }
}

use Net::FTP qw();
use Net::NNTP qw();
use Net::POP3 qw();
use Net::SMTP qw();

plan tests => 28;

#===============================================================================
# SUBROUTINES
#===============================================================================

# Return a $class object which is about to read $clear in reply to its first
# command, and $tls after a successful handshake.
sub make_client {
    my ($class, $clear, $ok, $tls) = @_;
    ($handshake_ok, $tls_replies) = ($ok, $tls);
    socketpair(my $client, $server, AF_UNIX(), SOCK_STREAM(), 0)
        or die "socketpair: $!";
    syswrite $server, $clear;
    bless $client, $class;
    my ($proto) = map { lc } $class =~ /(\w+)\z/;
    ${*$client}{"net_${proto}_host"} = 'localhost';
    ${*$client}{"net_${proto}_arg"}  = {};
    $client->timeout(10);
    return $client;
}

# True if there is no input which has been read but not yet consumed
sub queue_is_empty {
    my $client  = shift;
    my $lines   = ${*$client}{'net_cmd_lines'};
    my $partial = ${*$client}{'net_cmd_partial'};
    return !($lines && @$lines) && !(defined $partial && length $partial);
}

#===============================================================================
# MAIN PROGRAM
#===============================================================================

my %test = (
    'Net::FTP' => {
        go       => "234 proceed\r\n",
        injected => "230 injected\r\n",
        tls      => "200 PBSZ ok\r\n200 PROT ok\r\n",
        command  => sub { $_[0]->login('user', 'pass') },
    },
    'Net::NNTP' => {
        go       => "382 proceed\r\n",
        injected => "200 injected\r\n",
        tls      => '',
        command  => sub { $_[0]->reader },
    },
    'Net::POP3' => {
        go       => "+OK proceed\r\n",
        injected => "+OK injected\r\n",
        tls      => '',
        # not user(), which warns if there is no reply at all
        command  => sub { $_[0]->command('USER', 'user')->response },
    },
    'Net::SMTP' => {
        go       => "220 proceed\r\n",
        injected => "250 injected\r\n",
        tls      => "250-localhost\r\n250 REALCAP\r\n",
        command  => sub { $_[0]->mail('user@example.com') },
    },
);

foreach my $class (sort keys %test) {
    my $t = $test{$class};

    # Nothing sent in clear after the reply agreeing to the upgrade
    my $client = make_client($class, $t->{go}, 1, $t->{tls});
    ok($client->starttls, "$class: starttls succeeds");

    # A complete line and the start of another one
    my $clear = "$t->{go}$t->{injected}500 inj";
    $client = make_client($class, $clear, 1, $t->{tls});
    ok($client->starttls, "$class: starttls succeeds with extra input");
    ok(queue_is_empty($client), "$class: extra input discarded");

    # The same, but the handshake fails
    $client = make_client($class, $clear, 0, '');
    ok(!$client->starttls, "$class: starttls fails if handshake fails");
    ok(!defined fileno($client),
        "$class: connection closed if handshake fails");
    # In case it is still open, make sure that it gets no reply
    close $server;
    ok(!$t->{command}->($client),
        "$class: extra input does not answer next command");
}

# The new capabilities must be those sent inside TLS
{
    my $t = $test{'Net::SMTP'};
    my $smtp = make_client(
        'Net::SMTP', "$t->{go}250-injected\r\n250 INJECTED\r\n", 1, $t->{tls},
    );
    $smtp->starttls;
    ok(defined $smtp->supports('REALCAP') && !defined $smtp->supports('INJECTED'),
        'Net::SMTP: capabilities are those sent inside TLS');
}

# Refusal to protect data connections must not be ignored
{
    my $go = $test{'Net::FTP'}{go};

    my $ftp = make_client('Net::FTP', $go, 1, "500 no PBSZ\r\n");
    ok(!$ftp->starttls, 'Net::FTP: starttls fails if PBSZ is refused');

    $ftp = make_client('Net::FTP', $go, 1, "200 PBSZ ok\r\n536 no PROT\r\n");
    ok(!$ftp->starttls, 'Net::FTP: starttls fails if PROT is refused');
    ok(!defined ${*$ftp}{'net_ftp_tlsprot'},
        'Net::FTP: data connections not marked as protected');
}

#===============================================================================
