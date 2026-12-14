#!./perl
#
# Matching against a UTF-8 flagged string whose final character is
# truncated.  Such a string is malformed, so no particular match result is
# promised, but the engine must stay inside the buffer and must not hand
# back offsets beyond its end.  The tests pin the captures, substitution
# results and match counts the engine gives now, so that a match which
# runs past the end shows up as a wrong answer.
#
# Each case runs in a fresh process, since a failure here tends to be a
# heap overrun or an assertion failure rather than a wrong answer.  A few
# cases read outside the buffer without changing the result.  Those only
# fail under a memory checker such as AddressSanitizer, and their comments
# say so.

BEGIN {
    chdir 't' if -d 't';
    require './test.pl';
    set_up_inc('../lib');
}

use strict;
use warnings;

skip_all('the subjects below are ASCII-platform UTF-8 byte sequences')
    if $::IS_EBCDIC;
skip_all_without_dynamic_extension('Encode');
skip_all_without_dynamic_extension('re');    # for use re 'debug'

# Build a program that turns the bytes given in hex into a UTF-8 flagged
# string $s, runs $code on it and prints the result.  hx() shows a string
# as the hex of its bytes, so that the expected output does not depend on
# how a malformed string would be printed.
sub prog {
    my ($hex, $code) = @_;

    return <<"EOP";
no warnings;
require Encode;
sub hx {
    my \$c = shift;
    return 'undef' unless defined \$c;
    Encode::_utf8_off(\$c);
    return unpack 'H*', \$c;
}
my \$s = pack 'H*', '$hex';
Encode::_utf8_on(\$s);
print do { $code };
EOP
}

sub check {
    my ($hex, $code, $want, $name) = @_;

    fresh_perl_is(prog($hex, $code), $want, {}, "$hex: $name");
}

# Repeated matches by a quantifier.  The quantified node steps from
# character to character, and a truncated final character must not carry
# it past the end of the string.  The capture must hold exactly the
# subject's bytes, and a substitution must not see a match that ends
# beyond the string.
{
    local $::TODO = 'regrepeat() steps past a truncated final character';

    # 0xFF and 0xFE start Perl's extended UTF-8 sequences of 13 and 7
    # bytes.  The others are truncated 2, 3 and 4 byte characters.
    for my $hex (qw(41ff 41fe 41c3 41e282 41f09f98)) {
        check($hex, q{$s =~ /^(.*)$/s ? hx($1) : 'no match'},
              $hex, '/^(.*)$/s captures the whole string');
        check($hex, q{$s =~ /^(.*)/ ? hx($1) : 'no match'},
              $hex, '/^(.*)/ captures the whole string');
        check($hex, q{$s =~ /^([^\n]*)$/ ? hx($1) : 'no match'},
              $hex, '/^([^\n]*)$/ captures the whole string');
        check($hex, q{$s =~ /^(.*?)$/s ? hx($1) : 'no match'},
              $hex, '/^(.*?)$/s captures the whole string');
        check($hex, q{$s =~ /^(.{0,5}?)$/s ? hx($1) : 'no match'},
              $hex, '/^(.{0,5}?)$/s captures the whole string');
        check($hex, q{my $n = $s =~ s/.+//; "$n:" . hx($s)},
              '1:', 's/.+// removes the whole string');
        check($hex, q{$s =~ s/(.+)/[$1]/; hx($s)},
              "5b${hex}5d", 's/(.+)/[$1]/ brackets the whole string');
    }

    # Nodes other than '.' step the same way.  [^a] compiles to NEXACTb
    # and \W under /a to NPOSIXA.  Each subject starts with a character
    # that its node matches.
    for my $hex (qw(41ff 41fe 41c3 41e282 41f09f98)) {
        check($hex, q{$s =~ /^([^a]*)$/ ? hx($1) : 'no match'},
              $hex, '/^([^a]*)$/ captures the whole string');
    }
    for my $hex (qw(21ff 21fe 21c3 21e282 21f09f98)) {
        check($hex, q{$s =~ /^(\W*)$/a ? hx($1) : 'no match'},
              $hex, '/^(\W*)$/a captures the whole string');
    }

    # The reported cases, also repeated to give the heap a chance to
    # notice corruption from a substitution.
    check('41c3', q{my $r = ''; for (1 .. 20) { my $t = $s; $t =~ s/.+//;
                    $r .= hx($t) . ','; my @x = map { 'x' x $_ } 1 .. 50 }
                    $r},
          ',' x 20, 'repeated s/.+// on a truncated two byte character');

    # A minimal quantifier followed by a literal looks ahead for the
    # furthest place the literal could start.  With an unbounded
    # quantifier, it backs up from the end of the string to the start of
    # the final character.  In a string of only continuation bytes that
    # backup ran off the start of the buffer.  The result is the same
    # either way, so this only fails under a memory checker.  The
    # alternative keeps the optimizer from rejecting the match early, and
    # the UTF-8 literal keeps the comparison byte for byte.
    for my $hex (qw(80 8080)) {
        check($hex, q{$s =~ /(.*?)\x{100}|x/ ? hx($1) : 'no match'},
              'no match', '/(.*?)\x{100}|x/ stays inside the string');
    }
}

# With a bounded minimal quantifier, the same look ahead walks forward
# over at most the remaining repeat count, and a truncated final character
# could carry it past the end.  Nothing reads at that position, so this only
# guards against a regression.
check('41ff', q{$s =~ /^(.{0,5}?)\x{100}|^x/ ? hx($1) : 'no match'},
      'no match', '/^(.{0,5}?)\x{100}|^x/ stays inside the string');

# A malformed character in the middle of the string can claim more bytes
# than follow it.  The step lands inside the buffer, so this already works.
check('41e24243', q{$s =~ /^(.*)$/s ? hx($1) : 'no match'},
      '41e24243', 'a malformed character inside the string');

# Trying each start position in turn.  An empty pattern can match at every
# position, including the end of the string, but not after it.
{
    local $::TODO = 'the start position loop steps past a truncated final character';

    for my $hex (qw(41ff 41fe 41c3 41e282 41f09f98)) {
        my $tail = substr $hex, 2;

        check($hex, q{my $n = $s =~ s/(?=)/|/g; "$n:" . hx($s)},
              "3:7c417c${tail}7c", 's/(?=)/|/g inserts at the three positions');
        check($hex, q{my $n = () = $s =~ /(?=)/g; $n},
              '3', '/(?=)/g matches at the three positions');
    }
}

# The optimizer works out where the required substring can lie before
# searching for it.  A malformed character can make the start of that
# window land beyond its end.  The search then reads past the string and
# can report a start position beyond it.  With the window computed
# correctly the optimizer rejects the match before searching.
{
    # These checks read the 'use re "debug"' output of re_intuit_start(),
    # whose messages "Match rejected by optimizer" and "doing 'check' fbm
    # scan" come from regexec.c.  PERL_RE_COLORS would wrap them in
    # terminal codes, so the child runs without it.
    my $prog = prog('e2f48fbfbf', q{($s =~ m{./.} ? 'match' : 'no match') . "\n"});
    $prog =~ s/^/use re 'debug';\n/;

    my $out = do {
        delete local $ENV{PERL_RE_COLORS};
        fresh_perl($prog, {});
    };

    local $::TODO = 'reghopmaybe3() hops beyond its limit';

    like($out, qr/^no match$/m, 'e2f48fbfbf: m{./.} does not match');
    like($out, qr/^Match rejected by optimizer$/m,
         'e2f48fbfbf: the optimizer rejects m{./.} without searching');
    unlike($out, qr/doing 'check' fbm scan/,
           'e2f48fbfbf: no substring search is attempted');

    # The same overrun, reduced from the fuzzer case in GH #16020.  The
    # malformed 0xFF characters reverse the window for the floating " ".
    # The result is the same either way, so this only fails under a
    # memory checker.
    check('ff80002161647b405f55ffffffff',
          q{my $n = $s =~ s/.s\{* //; ($n || 0) . ':' . hx($s)},
          '0:ff80002161647b405f55ffffffff',
          'GH #16020: s/.s\{* // does not match');
}

# A script run checks each character in the part of the string it covers.
{
    local $::TODO = 'isSCRIPT_RUN() decodes past the end of its range';

    for my $hex (qw(41ff 41fe 41c3 41e282 41f09f98)) {
        check($hex, q{$s =~ /(*sr:(.+))/ ? hx($1) : 'no match'},
              $hex, '(*sr:(.+)) captures the whole string');
    }
}

done_testing();
