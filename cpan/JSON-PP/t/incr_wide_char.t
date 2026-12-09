use strict;
use warnings;
use Test::More;
use JSON::PP;
#SKIP_ALL_UNLESS_PP 4.19

# in utf8 mode, a chunk with a wide character was appended before it was
# rejected, so it stayed in the buffer and every later call failed; like
# JSON::XS, it is now rejected before it is appended
my $wide = qr/Wide character/;

for my $context ('void', 'scalar', 'list') {
    my $json = JSON::PP->new->utf8;
    is scalar $json->incr_parse('[1,'), undef, "$context: the first chunk is incomplete";
    eval {
        if    ($context eq 'void')   { $json->incr_parse("\x{263a}") }
        elsif ($context eq 'scalar') { my $value = $json->incr_parse("\x{263a}") }
        else                         { my @values = $json->incr_parse("\x{263a}") }
    };
    like $@, $wide, "$context: a wide character is rejected";
    is_deeply scalar eval { $json->incr_parse('2]') }, [1, 2], "$context: the chunk was not appended";
}

{
    my $json = JSON::PP->new->utf8;
    eval { $json->incr_parse("[\"\x{263a}\"]") };
    like $@, $wide, 'a complete text with a wide character is rejected';
    is $json->incr_text, '', 'the buffer stays empty';
    is_deeply scalar eval { $json->incr_parse('[5]') }, [5], 'the next text is parsed';
}

{
    my $text = "[\"\xc3\xa9\"]"; # e-acute, UTF-8 encoded
    utf8::upgrade($text);
    my $json = JSON::PP->new->utf8;
    is_deeply scalar $json->incr_parse($text), ["\x{e9}"], 'upgraded strings without wide characters are accepted';
}

{
    my $json = JSON::PP->new;
    is_deeply scalar $json->incr_parse("[\"\x{263a}\"]"), ["\x{263a}"], 'character input is unchanged';
}

done_testing;
