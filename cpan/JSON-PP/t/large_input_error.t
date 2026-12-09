use strict;
use warnings;
use Test::More;
use JSON::PP;
#SKIP_ALL_UNLESS_PP 2.27400
#SKIP_ALL_IF_XS
#SKIP_ALL_IF_CPANEL

my $prefix = 'malformed JSON string, neither array, object, number, string or atom, at character offset 1';

# the excerpt in the error message is unchanged
for my $case (
    ['[x' . ('a' x 30),         'xaaaaaaaaaaaaaaaaaaa...'],
    ['[x' . ("\x{263a}" x 30),  'x\x{e2}\x{98}\x{ba}\x{e2}...'],
    ['[x' . ("\x{10000}" x 30), 'x\x{f0}\x{90}\x{80}\x{80}...'],
    ['[x' . ('\\' x 30),        'x' . ('\\\\' x 10) . '...'],
    ['[x' . ('a' x 18),         'x' . ('a' x 18)],
) {
    my ($text, $excerpt) = @$case;
    eval { JSON::PP->new->decode($text) };
    (my $error = $@) =~ s/ at \S+ line \d+\.?\n\z//;
    is $error, qq{$prefix (before "$excerpt")},
        'error excerpt for ' . length($text) . ' characters';
}

done_testing;
