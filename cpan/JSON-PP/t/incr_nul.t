use strict;
use warnings;
use Test::More;
use JSON::PP;
#SKIP_ALL_UNLESS_PP 4.19
#SKIP_ALL_UNLESS_XS 4.06
#SKIP_ALL_IF_CPANEL

# the incremental scanner stopped at a NUL byte and waited for more input
# forever; like JSON::XS 4.05, it now croaks
my $nul = qr/invalid NUL character in JSON text/;

for my $case (
    ["[1,\0 2]",  'inside an array'],
    [" \0 [1]",   'in leading whitespace'],
    ["\"a\0b\"",  'inside a string'],
    ["\"a\\\0\"", 'after a backslash'],
    ["12\0",      'after a top-level number'],
) {
    my ($text, $name) = @$case;
    my $json = JSON::PP->new;
    eval { my $value = $json->incr_parse($text) };
    like $@, $nul, "scalar context: $name";
    $json = JSON::PP->new;
    eval { my @values = $json->incr_parse($text) };
    like $@, $nul, "list context: $name";
}

{
    my $json = JSON::PP->new;
    is_deeply scalar $json->incr_parse("[1]\0"), [1], 'scalar context returns the text before a NUL';
    eval { my $value = $json->incr_parse };
    like $@, $nul, 'and reports the NUL on the next call';
    $json = JSON::PP->new;
    eval { my @values = $json->incr_parse("[1]\0") };
    like $@, $nul, 'list context: after a complete text';
}

{
    my $json = JSON::PP->new->relaxed;
    eval { my $value = $json->incr_parse("# a\0b\n[1]") };
    like $@, $nul, 'inside a comment';
}

{
    my $json = JSON::PP->new;
    eval { my @values = $json->incr_parse("[1] [2,\0") };
    like $@, $nul, 'texts before the NUL are lost, as with other errors';
    $json->incr_skip;
    is_deeply scalar $json->incr_parse('[3]'), [3], 'incr_skip skips past the NUL';
}

for my $utf8 (0, 1) {
    my $json = JSON::PP->new->utf8($utf8);
    my $text = "[\"\x{e9}\x{263a}\",\0";
    utf8::encode($text) if $utf8;
    eval { my $value = $json->incr_parse($text) };
    like $@, $nul, "after non-ASCII input (utf8=$utf8)";
    $json->incr_skip;
    is_deeply scalar $json->incr_parse('[4]'), [4], "incr_skip recovers (utf8=$utf8)";
}

done_testing;
