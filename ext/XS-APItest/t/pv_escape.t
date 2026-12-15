#!perl

# Tests for pv_escape(), pv_pretty() and pv_display(), and for the
# quoting %p formats (SVf_QUOTEDPREFIX and friends) built on them.

use strict;
use warnings;

use Test::More;
use XS::APItest;

my %F = %{ XS::APItest::pv_escape_flags() };

sub flags {
    my $flags = 0;
    for my $name (@_) {
        my $value = $F{"PERL_PV_$name"} // $F{$name}
            // die "Unknown flag $name";
        $flags |= $value;
    }
    return $flags;
}

my $UNI = flags("ESCAPE_UNI");
my $QP  = flags("PRETTY_QUOTEDPREFIX");
my $QPL = $F{PERL_QUOTEDPREFIX_LEN};

# Run pv_escape() on the characters of $str.  An upgraded string is
# passed as UTF-8 bytes with PERL_PV_ESCAPE_UNI, and its output is decoded
# again, so that both kinds of input return characters.
sub esc {
    my ($str, $max, $flags, $init) = @_;
    my $uni = utf8::is_utf8($str);
    if ($uni) {
        utf8::encode($str);
        $flags |= $UNI;
    }
    my ($out, $escaped) = test_pv_escape($str, $max, $flags,
                                         defined $init ? $init : ());
    utf8::decode($out) if $uni && !utf8::is_utf8($out);
    return wantarray ? ($out, $escaped) : $out;
}

# Likewise for pv_pretty().
sub pretty {
    my ($str, $max, $flags, @colors) = @_;
    my $uni = utf8::is_utf8($str);
    if ($uni) {
        utf8::encode($str);
        $flags |= $UNI;
    }
    my $out = test_pv_pretty($str, $max, $flags, @colors);
    utf8::decode($out) if $uni;
    return $out;
}

sub up   { my $s = shift; utf8::upgrade($s);   $s }
sub down { my $s = shift; utf8::downgrade($s); $s }

# A reference model of the escaping done for PERL_PV_PRETTY_QUOTEDPREFIX
# and of its middle elision.  Each character becomes one token: a literal
# character, which displays as one character, or an escape, which
# displays as its length.
sub qp_token {
    my ($ch, $next) = @_;
    my $u = ord $ch;
    if ($u > 127) {
        return $ch if $ch =~ /\A\w\z/u;
        return sprintf '\\x{%02x}', $u;
    }
    my %named = ("\t" => '\t', "\n" => '\n', "\r" => '\r', "\f" => '\f',
                 '"' => '\\"', '\\' => '\\\\');
    return $named{$ch} if exists $named{$ch};
    if ($u < 32 || $u == 127) {
        return sprintf((defined $next && $next =~ /\A[0-9]\z/)
                       ? '\\%03o' : '\\%o', $u);
    }
    return $ch;
}

sub qp_tokens {
    my @c = split //, shift;
    return map { qp_token($c[$_], $c[$_ + 1]) } 0 .. $#c;
}

# The whole string if its width is at most $max.  Otherwise whole tokens
# from the start up to ceil($max/2) wide and from the end up to
# floor($max/2) wide, joined by "...".  If either half would be empty,
# whole tokens from the start up to $max wide followed by "...", or the
# start of the first token cut to $max if not even that fits.  Compare
# the result, including punctuation, with the whole string.
sub qp_model {
    my ($str, $max) = @_;
    my @t = qp_tokens($str);
    my $width = 0;
    $width += length for @t;
    my $whole = '"' . join('', @t) . '"';
    return $whole if !$max || $width <= $max;

    my $prefix = sub {
        my $limit = shift;
        my ($head, $w, $i) = ('', 0, 0);
        while ($i < @t && $w + length($t[$i]) <= $limit) {
            $w += length $t[$i];
            $head .= $t[$i++];
        }
        return ($head, $i);
    };

    my $tail_max = int($max / 2);
    my ($head, $i) = $prefix->($max - $tail_max);
    my ($tail, $tail_w, $j) = ('', 0, $#t);
    while ($j >= $i && $tail_w + length($t[$j]) <= $tail_max) {
        $tail_w += length $t[$j];
        $tail = $t[$j--] . $tail;
    }
    my $short;
    if (length $head && length $tail) {
        $short = qq{"$head"..."$tail"};
    }
    else {
        ($head) = $prefix->($max);
        $head = substr $t[0], 0, $max if !length $head;
        $short = qq{"$head"...};
    }
    return length($whole) <= length($short) ? $whole : $short;
}

# Shorten long strings in test names.
sub show {
    my $s = shift;
    $s =~ s/([^\x20-\x7e])/sprintf '\\x{%x}', ord $1/ge;
    return length $s > 40 ? substr($s, 0, 20) . '...' . substr($s, -17) : $s;
}

# TODO diagnostics include wide characters.
binmode Test::More->builder->todo_output, ":utf8";

# Tests known to fail, by name.  check() and check_ok() mark them TODO.
my %todo;
{
    my @todo = (
        [ q{EXACTSIZE miscounts punctuation or colours},
          q{EXACTSIZE does not count colours},
          q{EXACTSIZE includes the quotes around both parts},
          q{EXACTSIZE uses the full prefix when two quoted parts do not fit},
        ],
        [ q{FIRSTCHAR obeys max and reports nothing escaped},
          q{... and escapes its two bytes},
          q{... and escapes one byte},
          q{FIRSTCHAR ignores max},
        ],
        [ q{NOBACKSLASH mixes encodings},
          q{... with the expected characters},
          q{NOBACKSLASH output for UTF-8 input is UTF-8},
        ],
        [ q{NON_WC only applies with NONASCII},
          q{escape of Latin-1 word, NON_WC},
        ],
        [ q{literal characters count their bytes},
          q{... and four bytes were escaped},
          q{two literal Cyrillic characters fit max 2},
        ],
        [ q{middle elision overlaps or misplaces the halves},
          q{ASCII then Cyrillic, upgraded},
          q{ASCII then euro signs, upgraded},
          q{CJK, upgraded},
          q{Cyrillic packages, upgraded},
          q{Cyrillic, upgraded},
          q{Latin-1 non-word characters, downgraded},
          q{Latin-1 non-word characters, upgraded},
          q{Latin-1 then ASCII, downgraded},
          q{Latin-1 then ASCII, upgraded},
          q{Latin-1 word characters, downgraded},
          q{Latin-1 word characters, upgraded},
          q{NUL before a digit in the tail, downgraded},
          q{NUL before a digit in the tail, upgraded},
          q{TRUNC_MIDDLE elision of 0 to 14 characters at max 1},
          q{TRUNC_MIDDLE elision of 0 to 14 characters at max 10},
          q{TRUNC_MIDDLE elision of 0 to 14 characters at max 16},
          q{TRUNC_MIDDLE elision of 0 to 14 characters at max 17},
          q{TRUNC_MIDDLE elision of 0 to 14 characters at max 2},
          q{TRUNC_MIDDLE elision of 0 to 14 characters at max 3},
          q{TRUNC_MIDDLE elision of 0 to 14 characters at max 4},
          q{TRUNC_MIDDLE elision of 0 to 14 characters at max 5},
          q{TRUNC_MIDDLE elision of 0 to 14 characters at max 6},
          q{TRUNC_MIDDLE elision of 0 to 14 characters at max 7},
          q{TRUNC_MIDDLE elision of 0 to 14 characters at max 8},
          q{TRUNC_MIDDLE elision of 0 to 14 characters at max 9},
          q{an escape at the split, upgraded},
          q{ascii 1000, downgraded},
          q{ascii 1000, upgraded},
          q{ascii 129, downgraded},
          q{ascii 129, upgraded},
          q{ascii 256, downgraded},
          q{ascii 256, upgraded},
          q{ascii 257, downgraded},
          q{ascii 257, upgraded},
          q{ascii 261, downgraded},
          q{ascii 261, upgraded},
          q{ascii 262, downgraded},
          q{ascii 262, upgraded},
          q{elision of 0123 (4 characters) at max 6, downgraded},
          q{elision of 0123 (4 characters) at max 6, upgraded},
          q{elision of \x{2028}abc (4 characters) at max 5, upgraded},
          q{elision of \x{2028}xyz12 (6 characters) at max 4, upgraded},
          q{elision of \x{442}\x{442}\x{442...42}\x{442}\x{442} (10 characters) at max 10, upgraded},
          q{elision of \x{442}\x{442}\x{442...42}\x{442}\x{442} (11 characters) at max 10, upgraded},
          q{elision of \x{442}\x{442}\x{442...42}\x{442}\x{442} (16 characters) at max 10, upgraded},
          q{elision of aaaaaaaaaaaaaaaaaaaa...x{e9}\x{e9}\x{e9} (40 characters) at max 16, downgraded},
          q{elision of aaaaaaaaaaaaaaaaaaaa...x{e9}\x{e9}\x{e9} (40 characters) at max 16, upgraded},
          q{elision of ab\x{2028} (3 characters) at max 4, upgraded},
          q{elision of abc (3 characters) at max 1, downgraded},
          q{elision of abc (3 characters) at max 1, upgraded},
          q{elision of abcd\x{a}efghij (11 characters) at max 10, downgraded},
          q{elision of abcd\x{a}efghij (11 characters) at max 10, upgraded},
          q{elision of abcd\x{a}efghijklmn (15 characters) at max 10, downgraded},
          q{elision of abcd\x{a}efghijklmn (15 characters) at max 10, upgraded},
          q{elision of abcdef (6 characters) at max 2, downgraded},
          q{elision of abcdef (6 characters) at max 2, upgraded},
          q{elision of abcdefg (7 characters) at max 2, downgraded},
          q{elision of abcdefg (7 characters) at max 2, upgraded},
          q{elision of abcdefgh (8 characters) at max 2, downgraded},
          q{elision of abcdefgh (8 characters) at max 2, upgraded},
          q{escapes only, downgraded},
          q{escapes only, upgraded},
          q{newlines in the tail, downgraded},
          q{newlines in the tail, upgraded},
          q{packages 300, downgraded},
          q{packages 300, upgraded},
          q{pv_escape() avoids a longer quoted result},
          q{pv_escape() with TRUNC_MIDDLE},
          q{pv_escape() with TRUNC_MIDDLE at a tiny max},
          q{pv_escape() without quotes needs only three dots},
          q{wide escapes in a short string, upgraded},
          q{wide escapes then ASCII, upgraded},
        ],
        [ q{vertical tab is shown as \v},
          q{escape of vertical tab},
          q{escape of vertical tab, DWIM},
        ],
    );
    for my $group (@todo) {
        my ($reason, @names) = @$group;
        $todo{$_} = $reason for @names;
    }
}

sub check {
    my ($got, $want, $name) = @_;
    local $::TODO = $todo{$name};
    local $Test::Builder::Level = $Test::Builder::Level + 1;
    return is($got, $want, $name);
}

sub check_ok {
    my ($ok, $name) = @_;
    local $::TODO = $todo{$name};
    local $Test::Builder::Level = $Test::Builder::Level + 1;
    return ok($ok, $name);
}

# Middle elision at small limits.  The input is every prefix of a run of
# distinct characters, so overlapping halves show up as repeats.
{
    my $digits = "0123456789ABCD";
    for my $max (1 .. 10, 16, 17) {
        my (@got, @want);
        for my $len (0 .. length $digits) {
            my $str = substr $digits, 0, $len;
            push @got,  pretty($str, $max, $QP);
            push @want, qp_model($str, $max);
        }
        check(join("\n", @got), join("\n", @want),
              "TRUNC_MIDDLE elision of 0 to 14 characters at max $max");
    }
}

# The same at the sprintf limit, through every quoting format.
{
    my $alpha = join '', map { chr(ord('A') + $_ % 26) } 0 .. 999;
    my @cases = (
        [ 'ascii 128', substr($alpha, 0, 128) ],
        [ 'ascii 129', substr($alpha, 0, 129) ],
        [ 'ascii 256', substr($alpha, 0, 256) ],
        [ 'ascii 257', substr($alpha, 0, 257) ],
        [ 'ascii 261', substr($alpha, 0, 261) ],
        [ 'ascii 262', substr($alpha, 0, 262) ],
        [ 'ascii 1000', $alpha ],
        [ 'packages 300',
          substr(join('::', map "Pkg$_", 1 .. 60), 0, 300) ],
        [ 'NUL before a digit in the tail', ('a' x 300) . "\0" . '1' ],
        [ 'newlines in the tail', ('a' x 300) . ("\n" x 100) ],
        [ 'escapes only', "\1" x 300 ],
        [ 'Latin-1 word characters', "\xe9" x 300 ],
        [ 'Latin-1 then ASCII', ("\xe9" x 150) . ('a' x 150) ],
        [ 'Latin-1 non-word characters', "\xa0" x 300 ],
        [ 'Cyrillic', "\x{442}" x 300 ],
        [ 'CJK', "\x{4e2d}" x 300 ],
        [ 'Cyrillic packages',
          join('::', map { "\x{442}$_" } 1 .. 100) ],
        [ 'ASCII then Cyrillic', ('a' x 150) . ("\x{442}" x 150) ],
        [ 'ASCII then euro signs', ('a' x 150) . ("\x{20ac}" x 150) ],
        [ 'wide escapes in a short string', "\x{2028}" x 100 ],
        [ 'wide escapes then ASCII', ("\x{2028}" x 20) . ('b' x 200) ],
        [ 'an escape at the split', ('a' x 127) . "\x{2028}" . ('b' x 200) ],
    );
    for my $case (@cases) {
        my ($name, $str) = @$case;
        my $want = qp_model($str, $QPL);
        my @forms = $str =~ /[^\x00-\xff]/ ? (up($str))
                  :                         (down($str), up($str));
        for my $s (@forms) {
            my $kind = utf8::is_utf8($s) ? 'upgraded' : 'downgraded';
            my @formats = qw(SVf UTF8f HEKf HEKf256);
            check(join("\n", map { "$_: " . test_quotedprefix($_, $s) } @formats),
                  join("\n", map { "$_: $want" } @formats),
                  "$name, $kind");
        }
    }
}

# Corner cases of the elision.
{
    my @cases = (
        # input, max, expected
        [ "abcdef",                  2, '"abcdef"' ],
        [ "abcdefg",                 2, '"abcdefg"' ],
        [ "abcdefgh",                2, '"a"..."h"' ],
        [ "abc",                     1, '"abc"' ],
        [ "abcd\nefghij",           10, '"abcd\nefghij"' ],
        [ "abcd\nefghijklmn",       10, '"abcd"..."jklmn"' ],
        [ "abcdef",                  1, '"a"...' ],
        [ "\x{2028}xyz12",           4, '"\x{2"...' ],
        [ "\x{2028}abc",             5, '"\x{20"...' ],
        [ "ab\x{2028}",              4, '"ab"...' ],
        [ "\x{2028}\x{2029}",       10, '"\x{2028}"...' ],
        [ ("a" x 20) . ("\xe9" x 20), 16, qq{"aaaaaaaa"..."} . ("\xe9" x 8) . '"' ],
        [ "0123",                    6, '"0123"' ],
        [ "\x{442}" x 10,           10, '"' . ("\x{442}" x 10) . '"' ],
        [ "\x{442}" x 11,           10, '"' . ("\x{442}" x 11) . '"' ],
        [ "\x{442}" x 16,           10, '"' . ("\x{442}" x 5) . '"..."'
                                        . ("\x{442}" x 5) . '"' ],
    );
    for my $case (@cases) {
        my ($str, $max, $want) = @$case;
        my @forms = $str =~ /[^\x00-\xff]/ ? (up($str))
                  :                         (down($str), up($str));
        for my $s (@forms) {
            my $kind = utf8::is_utf8($s) ? 'upgraded' : 'downgraded';
            my $name = sprintf "%s (%d characters) at max %d, %s",
                show($str), length $str, $max, $kind;
            check(pretty($s, $max, $QP), $want, "elision of $name");
        }
    }
}

# pv_escape() called directly with TRUNC_MIDDLE puts the closing and
# opening quotes around the ellipsis, and reports the whole string as
# escaped when it shows the end of it.
{
    my $flags = flags(qw(ESCAPE_QUOTE ESCAPE_TRUNC_MIDDLE));
    my ($out, $escaped) = esc("0123456789", 6, $flags);
    check($out, '0123456789', 'pv_escape() avoids a longer quoted result');
    check($escaped, 10, '... reports the complete input');
    check(scalar esc("0123456789", 6, flags("ESCAPE_TRUNC_MIDDLE")),
          '012...789', 'pv_escape() without quotes needs only three dots');
    ($out, $escaped) = esc("0123456abc789", 6, $flags);
    check($out, '012"..."789', "pv_escape() with TRUNC_MIDDLE");
    check($escaped, 13, "... reports every byte as escaped");

    # Too small for either half: truncated, with the escape cut to max
    ($out, $escaped) = esc("\x{2028}ab", 3,
                           $flags | flags("ESCAPE_NONASCII"));
    check($out, '\x{', "pv_escape() with TRUNC_MIDDLE at a tiny max");
    check($escaped, 0, "... reports nothing escaped");
}

# The width of literal characters.  A literal character counts one
# against max, however many bytes it has.
{
    my $flags = flags(qw(ESCAPE_NONASCII ESCAPE_NON_WC));
    my ($out, $escaped) = esc("\x{442}\x{442}\x{442}", 2, $flags);
    check($out, "\x{442}\x{442}", "two literal Cyrillic characters fit max 2");
    check($escaped, 4, "... and four bytes were escaped");
}

# Prefix truncation stops before an escape that does not fit, and
# reports how many bytes it consumed.
{
    my ($out, $escaped) = esc("ab\ncd", 3, 0);
    check($out, 'ab', 'an escape that does not fit is left out');
    check($escaped, 2, '... and is not counted as escaped');
    ($out, $escaped) = esc("ab\ncd", 4, 0);
    check($out, 'ab\n', 'an escape that fits exactly is shown');
    check($escaped, 3, '... and counted');
    ($out, $escaped) = esc(up("\x{100}bc"), 9, flags("ESCAPE_NONASCII"));
    check($out, '\x{100}bc', 'a wide escape and two literals fit max 9');
    check($escaped, 4, '... consuming four bytes');
}

# FIRSTCHAR escapes only the first character, whatever max is.
{
    my $flags = flags("ESCAPE_FIRSTCHAR");
    my ($out, $escaped) = esc("\n123", 1, $flags);
    check($out, '\n', 'FIRSTCHAR ignores max');
    check($escaped, 1, '... and escapes one byte');
}
{
    my ($out, $escaped) = esc(up("\x{100}x"), 0, flags("ESCAPE_FIRSTCHAR"));
    check($out, '100', 'FIRSTCHAR shows a wide character as plain hex');
    check($escaped, 2, '... and escapes its two bytes');
}

# DWIM is tested separately because its hex escapes distinguish byte
# strings from UTF-8 strings.
{
    my @combos = (
        [ 'none',            0 ],
        [ 'QUOTE',           flags(qw(ESCAPE_QUOTE)) ],
        [ 'NONASCII',        flags(qw(ESCAPE_NONASCII)) ],
        [ 'QUOTEDPREFIX',    $QP ],
        [ 'REGPROP',         flags("PRETTY_REGPROP") ],
        [ 'RE QUOTE NONASCII',
                             flags(qw(ESCAPE_RE ESCAPE_QUOTE ESCAPE_NONASCII)) ],
        [ 'NON_WC',          flags(qw(ESCAPE_NON_WC)) ],
        [ 'ALL',             flags(qw(ESCAPE_ALL)) ],
        [ 'ALL NON_WC',      flags(qw(ESCAPE_ALL ESCAPE_NON_WC)) ],
        [ 'NOBACKSLASH',     flags(qw(ESCAPE_NOBACKSLASH)) ],
    );
    my $all = join '', map { chr($_) . 'z' . chr($_) . '7' } 0 .. 255;
    for my $combo (@combos) {
        my ($name, $flags) = @$combo;
        my $down = esc(down($all), 0, $flags);
        my $up   = esc(up($all), 0, $flags);
        check($up, $down, "$name: upgraded and downgraded input agree");
    }
}

# What a few characters escape to.
{
    my $NONASCII = flags("ESCAPE_NONASCII");
    my $DWIM     = flags(qw(ESCAPE_NONASCII ESCAPE_DWIM));
    my $ALL_HEX  = flags("ESCAPE_DWIM_ALL_HEX");
    my $NON_WC   = flags("ESCAPE_NON_WC");
    my @cases = (
        # name, input, flags, expected
        [ 'vertical tab',            "\x0b",        0,         '\13' ],
        [ 'vertical tab, DWIM',      "\x0b",        $DWIM,     '\x0b' ],
        [ 'NUL before a digit',      "\0" . "1",    0,         '\0001' ],
        [ 'NUL before a letter',     "\0a",         0,         '\0a' ],
        [ 'NUL, DWIM',               "\0",          $DWIM,     '\0' ],
        [ 'NUL, DWIM_ALL_HEX',       "\0",          $ALL_HEX,  '\x00' ],
        [ 'Latin-1, DWIM',           "\xe9",        $DWIM,     '\xe9' ],
        [ 'Latin-1, DWIM, upgraded', up("\xe9"),    $DWIM,     '\x{e9}' ],
        [ 'control, DWIM, upgraded', up("\1"),      $DWIM,     '\x{01}' ],
        [ 'Latin-1, DWIM_ALL_HEX',   "\xe9",        $ALL_HEX,  '\xE9' ],
        [ 'wide, DWIM',              "\x{100}",     $DWIM,     '\x{100}' ],
        [ 'Latin-1, NONASCII',       "\xe9",        $NONASCII, '\x{e9}' ],
        [ 'Latin-1, no flags',       "\xe9",        0,         '\351' ],
        [ 'Latin-1 word, NON_WC',    "\xe9",        $NON_WC,   "\xe9" ],
        [ 'Latin-1 non-word, NON_WC', "\xa0",       $NON_WC,   '\240' ],
        [ 'wide word, NON_WC',       "\x{100}",     $NON_WC,   "\x{100}" ],
        [ 'wide non-word, NON_WC',   "\x{2028}",    $NON_WC,   '\x{2028}' ],
    );
    for my $case (@cases) {
        my ($name, $str, $flags, $want) = @$case;
        check(scalar esc($str, 0, $flags), $want, "escape of $name");
    }
}

# Literal non-ASCII characters keep the encoding of the input.  Appended
# to a UTF-8 string they are added as characters.
{
    my $flags = flags(qw(ESCAPE_NOBACKSLASH));
    my ($out) = test_pv_escape(up_bytes("\xe9\x{100}"), 0, $flags | $UNI);
    my $copy = $out;
    my $valid = utf8::decode($copy);
    check_ok($valid, 'NOBACKSLASH output for UTF-8 input is UTF-8');
    check($valid ? $copy : 'malformed', "\xe9" . '\x{100}', '... with the expected characters');
}
{
    my $flags = flags(qw(ESCAPE_NONASCII ESCAPE_NON_WC));
    my ($out) = test_pv_escape("caf\xe9", 0, $flags, up("<\x{100}>"));
    check($out, "<\x{100}>caf\xe9",
          'a literal Latin-1 byte is appended to a UTF-8 string as a character');
}

sub up_bytes { my $s = shift; utf8::encode($s); $s }

# EXACTSIZE pads to max displayed characters, not counting colours.
{
    my $flags = flags(qw(PRETTY_QUOTE PRETTY_EXACTSIZE));
    my $out = pretty("abc", 10, $flags, "<<", ">>");
    check($out, '"<<abc>>"     ', 'EXACTSIZE does not count colours');
    check(pretty("abc", 10, $flags), '"abc"     ',
          'EXACTSIZE without colours');
    my $exact = $QP | flags("PRETTY_EXACTSIZE");
    check(pretty("abcdefghij", 8, $exact), '"abc"...',
          'EXACTSIZE uses the full prefix when two quoted parts do not fit');
    check(pretty("abcdefghij", 9, $exact), '"a"..."j"',
          'EXACTSIZE includes the quotes around both parts');
}

# pv_display() appends \0 when the string is followed by a NUL.
{
    check(test_pv_display("abc", 4, 0), '"abc"\0', 'pv_display() shows a trailing NUL');
    check(test_pv_display("abc", 3, 0), '"abc"', '... only when there is one');
    check(test_pv_display("abcdef", 7, 3), '"abc"...\0',
          'pv_display() truncates to pvlim');
}

done_testing();
