use strict;
use warnings;
use Test::More;
use JSON::PP;
#SKIP_ALL_UNLESS_PP 4.19

# Escapes are built with chr(92) so that no tool rewrites them.
my $bs = chr 92;
my $H = $bs . 'uD83D';    # high surrogate
my $L = $bs . 'uDE00';    # low surrogate
my $A = $bs . 'u0041';

my $low  = 'missing low surrogate character in surrogate pair';
my $pair = 'surrogate pair expected';

# A high surrogate must be followed at once by a low surrogate escape.
# Messages and offsets are the same as in JSON::XS.
my @errors = (
    [ 'second high surrogate',      qq(["$H$H$L"]),         $pair, 14 ],
    [ 'text after high surrogate',  qq(["${H}HELLO$L"]),    $low,   8 ],
    [ 'text before and after',      qq(["xy${H}z$L"]),      $low,  10 ],
    [ '\n after high surrogate',    qq(["$H${bs}n$L"]),     $low,   8 ],
    [ '\" after high surrogate',    qq(["$H$bs"$L"]),       $low,   8 ],
    [ 'non-ASCII after high surrogate', qq(["$H\x{e9}$L"]), $low,   8 ],
    [ 'string ends after high surrogate', qq(["$H"]),       $low,   8 ],
    [ 'pair split across key and value', qq({"k$H":"v$L"}), $low,   9 ],
    [ 'other escape after high surrogate', qq(["$H$A"]),    $pair, 14 ],
    [ 'low surrogate alone', qq(["$L"]), 'missing high surrogate character in surrogate pair', 8 ],
);

for my $mode ('', 'utf8') {
    my $json = JSON::PP->new;
    $json->utf8 if $mode;
    for my $e (@errors) {
        my ($name, $text, $message, $offset) = @$e;
        utf8::encode($text) if $mode;
        eval { $json->decode($text) };
        like $@, qr/^\Q$message\E, at character offset $offset /, "$name ($mode)";
    }

    my $smile = chr 0x1F600;
    is_deeply $json->decode(qq(["$H$L"])), [$smile], "pair ($mode)";
    is_deeply $json->decode(qq(["a$H${L}b$H$L"])), ["a${smile}b$smile"],
        "two pairs with text around them ($mode)";
    is_deeply $json->decode(qq(["${bs}ud83d${bs}ude00"])), [$smile],
        "lower-case pair ($mode)";
}

done_testing;
