use strict;
use warnings;
use Test::More;
use JSON::PP;
#SKIP_ALL_UNLESS_PP 4.19

my $value = join '', map { chr($_) } (0xe9, 0x100, 0x10000);
my $encoded = '"' . ($value x 128) . '"';
utf8::encode($encoded);
is(JSON::PP->new->utf8->allow_nonref->decode($encoded), $value x 128,
    'bounded lookahead preserves adjacent two-, three- and four-byte characters');
eval { JSON::PP->new->utf8->allow_nonref->decode('"' . "\xc4" . '"') };
like $@, qr/malformed UTF-8/, 'truncated multibyte input is still rejected';

for my $utf8 (0, 1) {
    my $json = JSON::PP->new->utf8($utf8)->allow_nonref;
    my $unit = '"' . $value . '" ';
    utf8::encode($unit) if $utf8;
    my @values = $json->incr_parse(($unit x 2048) . '["tail');
    is_deeply \@values, [($value) x 2048], "a Unicode batch retains every value (utf8=$utf8)";
    is_deeply scalar $json->incr_parse('"]'), ['tail'], 'an incomplete tail survives batch compaction';

    is scalar $json->incr_parse($unit . '[3]'), $value, 'scalar context returns one value';
    is $json->incr_text, ' [3]', 'scalar context preserves exact trailing input';
    is_deeply scalar $json->incr_parse, [3], 'the remaining value is parsed on the next call';

    my $text = '[' . $unit . ']';
    for my $split (0 .. length $text) {
        $json->incr_reset;
        my @parts = ($json->incr_parse(substr($text, 0, $split)),
                     $json->incr_parse(substr($text, $split)));
        is_deeply \@parts, [[$value]], "Unicode input split at $split (utf8=$utf8)";
    }
}

{
    # character input is kept encoded between calls; callers still see characters
    my $json = JSON::PP->new;
    is_deeply scalar $json->incr_parse('[1] ["' . $value . '"]'), [1], 'one value from a Unicode buffer';
    $json->incr_parse('["' . $value . '"]');
    is $json->incr_text, ' ["' . $value . '"]["' . $value . '"]', 'incr_text returns characters after more input';
    is_deeply [$json->incr_parse], [[$value], [$value]], 'the rest is decoded after incr_text was read';
    $json->incr_text = '["' . $value . '"]';
    is_deeply scalar $json->incr_parse, [$value], 'incr_text can still be assigned characters';
    is_deeply scalar $json->incr_parse('["' . $value . '"]'), [$value], 'and parsing continues after it';

    my @values;
    $json->incr_reset;
    for my $chunk (split //, ('["' . $value . '"] ') x 3) {
        push @values, $json->incr_parse($chunk);
    }
    is_deeply \@values, [([$value]) x 3], 'one character per call';
}

{
    my @calls;
    my $error = bless {}, 'DecodeFailure';
    my $json = JSON::PP->new->filter_json_object(sub {
        push @calls, $_[0]->{n};
        die $error if $_[0]->{n} == 2;
        return $_[0];
    });
    eval { my @values = $json->incr_parse('{"n":1}{"n":2}{"n":3}') };
    is $@, $error, 'callback exceptions propagate unchanged';
    eval { scalar $json->incr_parse };
    is_deeply \@calls, [1, 2, 2], 'retry starts at the failed value without repeating prior callbacks';
    $json->incr_skip;
    is_deeply scalar $json->incr_parse, {n => 3}, 'skip retains the value following a callback failure';
}

{
    my $json = JSON::PP->new;
    eval { my @values = $json->incr_parse('["' . $value . '"][bad][3]') };
    like $@, qr/malformed JSON/, 'a decoder error after Unicode input is preserved';
    $json->incr_skip;
    is_deeply scalar $json->incr_parse, [3], 'error recovery uses character offsets after compaction';
}

{
    my $json = JSON::PP->new->utf8;
    is_deeply scalar $json->incr_parse('[]' . "\xff"), [], 'scalar parsing leaves invalid following bytes for the next call';
    { #SKIP_IF_XS
    eval { scalar $json->incr_parse };
    like $@, qr/malformed JSON/, 'invalid following bytes are still rejected';
    }
}

{
    # offsets in errors are relative to the failing text, not to the batch
    for my $utf8 (0, 1) {
        for my $case (['[1][bad]', 1], ['["' . $value . '"] [bad]', 2]) {
            my ($text, $offset) = @$case;
            utf8::encode($text) if $utf8;
            my $json = JSON::PP->new->utf8($utf8);
            eval { my @values = $json->incr_parse($text) };
            like $@, qr/at character offset $offset \(before "bad\]"\)/,
                "list context reports offset $offset (utf8=$utf8)";
            $json->incr_reset;
            eval { my $v = $json->incr_parse($text); $v = $json->incr_parse };
            like $@, qr/at character offset $offset \(before "bad\]"\)/,
                "scalar context reports offset $offset (utf8=$utf8)";
        }
    }
}

done_testing;
