use strict;
use warnings;
use Test::More;
use JSON::PP;
#SKIP_ALL_UNLESS_PP 4.19

# Escapes are built with chr(92) so that no tool rewrites them.
my $bs = chr 92;
sub u { join '', map { sprintf '%su%04x', $bs, $_ } @_ }

# The escape for "0" decoded to "0", which is false, and was dropped
# by "|| next"
my $json = JSON::PP->new->allow_nonref;
my $zero = u(0x30);

is $json->decode(qq("$zero")), '0', 'escaped zero alone';
is $json->decode(qq("1$zero")), '10', 'escaped zero after a digit';
is $json->decode(qq("a${zero}b")), 'a0b', 'escaped zero inside a string';
is $json->decode(qq("$zero$zero")), '00', 'two escaped zeros';
is_deeply $json->decode(qq({"k$zero":"v$zero"})), {k0 => 'v0'},
    'escaped zero in a key and a value';
is_deeply decode_json(qq(["$zero"])), ['0'], 'decode_json';

# every escape outside the surrogate range decodes to its own character
my @cp = (0 .. 0xD7FF, 0xE000 .. 0xFFFF);
my $text = '"' . u(@cp) . '"';
# perl before 5.14 warns about chr() of noncharacters such as U+FFFE
my $want = do { no warnings 'utf8'; join '', map { chr } @cp };
for my $mode ('', 'utf8') {
    my $j = JSON::PP->new->allow_nonref;
    $j->utf8 if $mode;
    my $got = $j->decode($text);
    is length $got, length $want, "length of all BMP escapes ($mode)";
    ok $got eq $want, "all BMP escapes ($mode)";
}

done_testing;
