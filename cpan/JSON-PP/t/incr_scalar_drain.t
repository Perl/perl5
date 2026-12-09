use strict;
use warnings;
use Test::More;
use JSON::PP;
#SKIP_ALL_UNLESS_PP 4.19

# A text returned by scalar incr_parse stays in the buffer until it fills
# half of it; these tests check that nothing outside incr_parse can see it.

for my $utf8 (0, 1) {
    my $json = JSON::PP->new->utf8($utf8);
    $json->incr_parse(join '', map { "[$_]" } 1 .. 1000);
    my @got;
    while (defined(my $value = $json->incr_parse)) { push @got, $value->[0] }
    is_deeply \@got, [1 .. 1000], "a scalar loop returns every text in order (utf8=$utf8)";
    is $json->incr_text, '', "nothing is left (utf8=$utf8)";
}

{
    my $json = JSON::PP->new;
    $json->incr_parse('[1][2][3][4][5][6]');
    for my $n (1 .. 6) {
        is_deeply scalar $json->incr_parse, [$n], "text $n";
        is $json->incr_text, join('', map { "[$_]" } $n + 1 .. 6), "incr_text after text $n";
    }
}

{
    # the separator pattern from the JSON::XS documentation
    my $json = JSON::PP->new;
    $json->incr_parse('[1],[2],[3]');
    my @got;
    while (defined(my $value = $json->incr_parse)) {
        push @got, $value->[0];
        $json->incr_text =~ s/^\s*,//;
    }
    is_deeply \@got, [1, 2, 3], 'incr_text can be edited between texts';
}

{
    my $json = JSON::PP->new;
    $json->incr_parse(qq{["\x{263a}"]["\x{e9}"]["x"]});
    is_deeply scalar $json->incr_parse, ["\x{263a}"], 'character input: first text';
    is $json->incr_text, qq{["\x{e9}"]["x"]}, 'character input: incr_text is in characters';
    is_deeply scalar $json->incr_parse, ["\x{e9}"], 'character input: second text';
}

{
    my $json = JSON::PP->new;
    $json->incr_parse('[1][2][bad][3]');
    is_deeply scalar $json->incr_parse, [1], 'before an error: first text';
    is_deeply scalar $json->incr_parse, [2], 'before an error: second text';
    eval { my $value = $json->incr_parse };
    like $@, qr/malformed JSON string.*character offset 1 /, 'the error offset is relative to the failing text';
    $json->incr_skip;
    is_deeply scalar $json->incr_parse, [3], 'incr_skip skips only the failing text';
}

{
    my $json = JSON::PP->new;
    $json->incr_parse("[1][2,\0[3]");
    is_deeply scalar $json->incr_parse, [1], 'before a NUL: first text';
    { #SKIP_IF_CPANEL
    { #SKIP_UNLESS_XS 4.05, 2
    eval { my $value = $json->incr_parse };
    like $@, qr/invalid NUL character/, 'the NUL is reported';
    $json->incr_skip;
    is_deeply scalar $json->incr_parse, [3], 'incr_skip skips past the NUL';
    }
    }
}

{
    # max_size counts what is buffered, not the texts already returned
    my $json = JSON::PP->new->max_size(30);
    $json->incr_parse('[1]' x 10);
    is_deeply scalar $json->incr_parse, [1], 'max_size: first text';
    $json->incr_parse('[2]');
    is_deeply scalar eval { $json->incr_parse }, [1], 'max_size: 30 bytes are still buffered after appending';
    is $@, '', 'max_size: no error';
}

{
    my $json = JSON::PP->new;
    $json->incr_parse('[1][2][3][4]');
    is_deeply scalar $json->incr_parse, [1], 'scalar, then list: scalar';
    is_deeply [$json->incr_parse], [[2], [3], [4]], 'scalar, then list: list';
    is_deeply [$json->incr_parse('[5]')], [[5]], 'appending after the buffer was drained';
}

done_testing;
