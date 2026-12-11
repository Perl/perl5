#!./perl

BEGIN {
    chdir 't' if -d 't';
    require './test.pl';
    set_up_inc('../lib');
}

use strict;
use warnings;
use Config;

sub check_offsets {
    my ($starts, $ends, $label) = @_;
    my (@starts, @ends);

    my $last = $+[$#$ends];
    for (1..2) {
        for my $n (reverse 0..$#$ends) {
            $starts[$n] = $-[$n];
            $ends[$n] = $+[$n];
        }
    }
    ok(eq_array(\@starts, $starts), "$label: starts");
    ok(eq_array(\@ends, $ends), "$label: ends");
}

my $nested = qr/\Ap((.)(.))()(.)(z)?/;
my $latin1 = chr utf8::unicode_to_native(0xe9);
for my $cache (-1, 0, 1) {
    local ${^UTF8CACHE} = $cache;
    for my $character ('a', $latin1, "\x{100}", "\x{10000}") {
        for my $upgrade (0, 1) {
            my $s = 'p' . $character x 4;
            utf8::upgrade($s) if $upgrade;
            $s =~ $nested or die 'nested match failed';
            check_offsets([0, 1, 1, 2, 3, 3, undef],
                          [4, 3, 2, 3, 3, 4, undef],
                          "nested captures, cache=$cache, upgrade=$upgrade");
            is($1, $character x 2, 'capture strings use octet offsets');
            is($5, $character, 'capture string after an empty capture');
        }
    }
}

my $ahead = qr/\A(?=.*(a))(?=.*(b))/;
for my $tail ('ab', 'ba') {
    my $s = "\x{100}$tail";
    $s =~ $ahead or die 'lookahead match failed';
    my ($a, $b) = $tail eq 'ab' ? (1, 2) : (2, 1);
    check_offsets([0, $a, $b], [0, $a + 1, $b + 1],
                  'lookahead capture order depends on the subject');
}

{
    my $re = qr/x/;
    for my $prefix ('', "\x{100}", 'ab', "\x{10000}\x{100}") {
        my $s = $prefix . 'x';
        $s =~ $re or die 'literal match failed';
        check_offsets([length $prefix], [1 + length $prefix],
                      'literal match without captures');
    }
    my $s = "\x{100}x";
    $s =~ /(?=x)/ or die 'empty match failed';
    check_offsets([1], [1], 'empty full match');
}

{
    my $s = "\x{100}" x 4;
    $s =~ /(.+)\K(.)/ or die 'keep match failed';
    check_offsets([3, 0, 3], [4, 3, 4], 'capture before a full match with \\K');
}

{
    my $s = "\x{100}\x{10000}";
    $s =~ /((?<=(.))(.))/ or die 'lookbehind match failed';
    check_offsets([1, 1, 0, 1], [2, 2, 1, 2], 'lookbehind before full match');
}

{
    my $s = "\x{100}\x{101}\x{100}";
    $s =~ /(?:(\x{100})|(\x{101}))+/ or die 'repeated match failed';
    check_offsets([0, 2, 1], [3, 3, 2], 'captures from different iterations');
}

{
    my $re = qr/(?|(.)(.)|(.))/;
    for my $length (2, 1, 2) {
        my $s = "\x{100}" x $length;
        $s =~ $re or die 'branch reset match failed';
        check_offsets([0, 0, $length == 2 ? 1 : undef],
                      [$length, 1, $length == 2 ? 2 : undef], 'branch reset');
    }
}

{
    my $re = qr/(\x{100})(.)?/;
    my $s = "\x{100}\x{10000}";
    $s =~ $re or die 'initial match failed';
    check_offsets([0, 0, 1], [2, 1, 2], 'before failed match');
    my $other = "\x{10000}";
    ok(!($other =~ $re), 'same pattern fails on another subject');
    check_offsets([0, 0, 1], [2, 1, 2], 'failed match preserves offsets');
    $s = 'changed';
    check_offsets([0, 0, 1], [2, 1, 2], 'saved subject survives mutation');
}

{
    my $s = "\x{100}" x 3;
    my @seen;
    my $re = qr/(.)(?{ push @seen, "$-[0]:$+[0]:$-[1]:$+[1]" })/;
    my $position = 0;
    while ($s =~ /$re/g) {
        check_offsets([$position, $position], [$position + 1, $position + 1],
                      'global match after a code block');
        ++$position;
    }
    ok(eq_array(\@seen, ['0:1:0:1', '1:2:1:2', '2:3:2:3']),
       'offset reads inside code blocks see the current captures');
}

{
    my $re = qr/(\x{100})/;
    my $s = "\x{100}" x 3;
    my @seen;
    $s =~ s/$re/do {
        push @seen, "$-[1]:$+[1]";
        my $inner = 'abc' . "\x{100}";
        $inner =~ $re or die 'inner match failed';
        my $end = $+[1];
        "$end";
    }/ge;
    ok(eq_array(\@seen, ['0:1', '1:2', '2:3']),
       'substitution restores offsets after matching in the replacement');
    is($s, '444', 'replacement strings survive nested matching');
    check_offsets([2, 2], [3, 3], 'last substitution match is restored');
}

{
    my ($re, $inside, $fail);
    my @inner;
    $re = qr/(\x{100})(?{
        unless ($inside) {
            $inside = 1;
            my $s = 'abcd' . "\x{100}x";
            $s =~ $re or die 'recursive match failed';
            push @inner, "$-[1]:$+[1]";
            $inside = 0;
        }
    })(?(?{ $fail && !$inside })(?!)|x)/;
    my $s = 'a' . "\x{100}x";
    $s =~ $re or die 'outer match failed';
    check_offsets([1, 1], [3, 2], 'recursive match restores outer offsets');
    $fail = 1;
    my $failing = 'zz' . "\x{100}x";
    ok(!($failing =~ $re), 'outer match fails after a recursive success');
    check_offsets([1, 1], [3, 2], 'recursive failure preserves outer offsets');
    ok(eq_array(\@inner, ['4:5', '4:5']),
       'recursive matches populate their own offsets');
}

# Successive scalar /g matches reuse the positions counted for earlier
# matches.  That must not survive a change to the subject, where the same
# byte offset can be a different character offset.
for my $cache (-1, 0, 1) {
    local ${^UTF8CACHE} = $cache;
    my @chars = ("\x{100}", 'b', "\x{800}", "\x{10000}");
    my $s = join '', map { $chars[$_ % 4] } 0 .. 39;
    my (@got, @want);

    while ($s =~ /./g) {
        my $pos = pos $s;
        push @got, "$-[0]:$+[0]";
        push @want, ($pos - 1) . ":$pos";
        if (@got == 10 || @got == 20 || @got == 30) {
            # Replace the first character with one of a different width,
            # then continue from the same character position.
            substr($s, 0, 1) = @got == 10 ? 'a'
                             : @got == 20 ? "\x{10000}"
                             :              "\x{100}";
            pos($s) = $pos;
        }
    }
    is(scalar @got, 40, "UTF8CACHE=$cache: scalar /g visits every character");
    is("@got", "@want",
       "UTF8CACHE=$cache: scalar /g offsets follow edits to the subject");

    my $t = join '', map { $chars[$_ % 4] } 0 .. 11;
    my @seen;
    (my $copy = $t) =~ s/(.)/push @seen, "$-[1]:$+[1]"; $1/ge;
    is("@seen", join(' ', map { "$_:" . ($_ + 1) } 0 .. 11),
       "UTF8CACHE=$cache: offsets inside a substitution replacement");

    my @list;
    $t =~ /(.)(.)\z/ and @list = ($-[1], $+[1], $-[2], $+[2]);
    is("@list", '10 11 11 12',
       "UTF8CACHE=$cache: offsets after matching a different subject");
}

SKIP: {
    skip 'PERL_NO_COW', 1 if $Config{ccflags} =~ /PERL_NO_COW/;

    # Reading one offset after each scalar /g match used to count
    # characters from the start of the string every time, making the loop
    # quadratic.  That takes minutes for a string of this length, rather
    # than under a second.  Successive matches should reuse the UTF-8
    # offsets in the saved subject. PERL_SAWAMPERSAND needs /p to save the
    # subject on this match.
    local ${^UTF8CACHE} = 1;
    my $length = 2_000_000;
    my $s = "\x{100}" x $length;
    my $sum = 0;
    my $preserve = grep { $_ eq 'PERL_SAWAMPERSAND' } Config::bincompat_options();
    watchdog(120);
    if ($preserve) {
        $sum += $-[0] while $s =~ /\x{100}/gp;
    } else {
        $sum += $-[0] while $s =~ /\x{100}/g;
    }
    watchdog(0);
    is($sum, $length * ($length - 1) / 2,
       'UTF-8 match offset read after each scalar ' . ($preserve ? '/gp' : '/g') . ' match');
}

SKIP: {
    skip('no ithreads', 3) unless $Config{useithreads};
    require threads;
    my $re = qr/(\x{100})/;
    my $s = "\x{100}";
    $s =~ $re or die 'parent match failed';
    my $end = $+[1];
    my $result = threads->create(sub {
        my $s = 'ab' . "\x{100}";
        $s =~ $re or die 'child match failed';
        return "$-[1]:$+[1]";
    })->join;
    is($result, '2:3', 'thread clone has its own offset cache');
    check_offsets([0, 0], [1, 1], 'parent offsets survive thread cloning');
}

done_testing();
