#!perl
#===============================================================================
#
# t/smtp_addr.t
#
# DESCRIPTION
#   An address passed to Net::SMTP must not be able to close the "<...>" path in
#   which it is sent, and so add ESMTP parameters to the command. Such addresses
#   must be refused without sending anything to the server.
#
#   The commands which would be sent are captured instead, and all succeed.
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

BEGIN {
    if (!eval { require Socket }) {
        plan skip_all => 'no Socket';
    }
    elsif (ord('A') == 193 && !eval { require Convert::EBCDIC }) {
        plan skip_all => 'EBCDIC but no Convert::EBCDIC';
    }
}

my @sent;

{
    package MockSMTP;

    use Net::Cmd qw(CMD_OK);
    use Net::SMTP qw();
    use Symbol qw(gensym);

    our @ISA = qw(Net::SMTP);

    sub new {
        my ($class, %arg) = @_;
        my $self = bless gensym(), $class;
        ${*$self}{'net_smtp_exact_addr'} = $arg{ExactAddresses};
        ${*$self}{'net_smtp_esmtp'} = { DSN => '', CHECKPOINT => '' };
        $self->set_status(250, ['previous reply']);
        return $self;
    }

    sub command {
        my $self = shift;
        push @sent, join ' ', @_;
        return $self;
    }

    sub response {
        my $self = shift;
        $self->set_status(250, ['ok']);
        return CMD_OK;
    }
}

#===============================================================================
# SUBROUTINES
#===============================================================================

# Call $method and return whether it succeeded, what was sent, and the status
sub result {
    my ($exact, $method, @args) = @_;
    @sent = ();
    my $smtp = MockSMTP->new(ExactAddresses => $exact);
    my $ok = $smtp->$method(@args);
    return [$ok ? 1 : 0, join('|', @sent), $smtp->code, scalar $smtp->message];
}

sub accepted {
    my ($exact, $method, $args, $sent, $name) = @_;
    local $Test::Builder::Level = $Test::Builder::Level + 1;
    is_deeply(result($exact, $method, @$args), [1, $sent, 250, 'ok'],
        "$method: $name");
}

sub refused {
    my ($exact, $method, $args, $name) = @_;
    local $Test::Builder::Level = $Test::Builder::Level + 1;
    is_deeply(result($exact, $method, @$args), [0, '', 553, 'Invalid address'],
        "$method: $name refused");
}

#===============================================================================
# MAIN PROGRAM
#===============================================================================

plan tests => 25;

# Good addresses
accepted(0, 'mail', ['user@example.org'],
    'MAIL FROM:<user@example.org>', 'plain address');
accepted(0, 'mail', ['User <user@example.org>'],
    'MAIL FROM:<user@example.org>', 'address extracted from name');
accepted(0, 'mail', ['<user@example.org> AUTH=<admin@example.org>'],
    'MAIL FROM:<user@example.org>', 'only first bracketed address used');
accepted(0, 'mail', [''], 'MAIL FROM:<>', 'null reverse-path');
accepted(1, 'mail', ['user@example.org'],
    'MAIL FROM:<user@example.org>', 'exact plain address');
accepted(1, 'mail', ['<"funny user"@example.org>'],
    'MAIL FROM:<"funny user"@example.org>', 'exact quoted address');
accepted(1, 'mail', ['<>'], 'MAIL FROM:<>', 'exact null reverse-path');
accepted(0, 'mail', ['user@example.org', Transaction => '<1@example.org>'],
    'MAIL FROM:<user@example.org> TRANSID=<1@example.org>', 'transaction');
accepted(0, 'to', ['user@example.org', { Notify => ['NEVER'] }],
    'RCPT TO:<user@example.org> NOTIFY=NEVER', 'recipient with option');

# Bad addresses
my $bad = 'user@example.org> AUTH=<admin@example.org';
foreach my $method (qw(mail send send_or_mail send_and_mail to)) {
    refused(0, $method, [$bad], '">" in address');
    refused(1, $method, ["<$bad>"], '">" in bracketed exact address');
}
refused(1, 'mail', [$bad], '">" in exact address');
refused(0, 'mail', ['user@example.org', Transaction => '1@x> SIZE=<9'],
    '">" in transaction');
refused(0, 'to', ['victim@example.org> ORCPT=rfc822;x@example.com'],
    'lone ">" in address');
refused(0, 'mail', ['"a>b"@example.org'], '">" in quoted local part');

# SkipBad
{
    my @args = ($bad, 'user@example.org', { SkipBad => 1 });
    accepted(0, 'to', [@args],
        'RCPT TO:<user@example.org>', 'bad address skipped with SkipBad');
    my @ok = MockSMTP->new->to(@args);
    is_deeply(\@ok, ['user@example.org'],
        'to: SkipBad returns good addresses only');
}

#===============================================================================
