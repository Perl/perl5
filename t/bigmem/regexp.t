#!perl
BEGIN {
    chdir 't' if -d 't';
    @INC = "../lib";
    require './test.pl';
}

use Config qw(%Config);

$ENV{PERL_TEST_MEMORY} >= 2
    or skip_all("Need ~2Gb for this test");
$Config{ptrsize} >= 8
    or skip_all("Need 64-bit pointers for this test");

plan(57);

# [perl #116907]
# ${\2} to defeat constant folding, which in this case actually slows
# things down
my $x=" "x(${\2}**31) . "abcdefg";
ok $x =~ /./, 'match against long string succeeded';
is "$-[0]-$+[0]", '0-1', '@-/@+ after match against long string';

pos $x = 2**31-1;
my $result;
for(1..5) {
    $x =~ /./g;
    $result .= "$&-";
}
is $result," -a-b-c-d-", 'scalar //g hopping past the 2**31 threshold';
pos $x = 2**31+3;
$x =~ /./g;
is "$'", 'efg', q "$' after match against long string";
is "$-[0],$+[0]", '2147483651,2147483652',
   '@- and @+ after matches past 2**31';

# Substring optimisations
is $x =~ /(?:(?:.{32766}){32766}){2}(?:.{32766}){8}.{8}ef/, 1,
  'anchored substr past 2**31';

# Release the previous subject before allocating another large buffer.
undef $x;
for my $length (2**31 - 1, 2**31, 2**31 + 1) {
    $x = 'a' x $length;
    $x .= 'b';

    # Use ok rather than like so a failure does not print the large subject.
    ok($x =~ /\Aa*?b\z/, "minimal exact repeat spans $length characters");
    ok($x =~ /\Aa+?b\z/, "minimal plus spans $length characters");
    ok($x =~ /\A(a)*?b\z/ && $1 eq 'a',
       "minimal captured repeat spans $length characters");

    utf8::upgrade($x);
    ok($x =~ /\Aa*?b\z/,
       "minimal exact repeat spans $length UTF-8 characters");
    utf8::downgrade($x);

    substr($x, -2, 1) = 'X';
    ok($x !~ /\Aa*?b\z/,
       "minimal exact repeat rejects a mismatch after a long gap: $length");
    ok($x =~ /\A.*?b\z/, "minimal dot repeat spans $length characters");

    substr($x, -2, 1) = "\n";
    ok($x !~ /\A.*?b\z/,
       "minimal dot repeat rejects a newline after a long gap: $length");
    undef $x;
}

# Greedy repeats count in the same way, and must not stop at 2**31 - 1.
for my $length (2**31 - 1, 2**31, 2**31 + 1) {
    $x = 'a' x $length;
    $x .= 'b';

    ok($x =~ /\Aa*b\z/, "greedy exact repeat spans $length characters");
    is($+[0], $length + 1, "greedy exact repeat ends after $length characters");
    ok($x =~ /\Aa+b\z/, "greedy plus spans $length characters");
    ok($x =~ /\A.*b\z/, "greedy dot repeat spans $length characters");
    ok($x =~ /\A[a-c]*+\z/, "possessive class repeat spans $length characters");
    ok($x =~ /\A(a)*b\z/ && $1 eq 'a',
       "greedy captured repeat spans $length characters");
    ok($x =~ /\Aa*ab\z/,
       "greedy repeat backs off after $length characters");

    utf8::upgrade($x);
    ok($x =~ /\Aa*b\z/, "greedy exact repeat spans $length UTF-8 characters");
    utf8::downgrade($x);

    substr($x, -2, 1) = 'X';
    ok($x !~ /\Aa*b\z/,
       "greedy exact repeat rejects a mismatch after a long run: $length");
    ok($x =~ /\A(a*)/ && length($1) == $length - 1,
       "greedy repeat stops at a mismatch after a long run: $length");
    undef $x;
}
