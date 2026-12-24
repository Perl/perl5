#!./perl

# Test the functions in t/charset_tools.pl which convert escapes.  The point
# of these is that they do the same thing whatever the character set.

BEGIN {
    chdir 't' if -d 't';
    require './test.pl';
    require './charset_tools.pl';
    set_up_inc('../lib');
}

use strict;
use warnings;

# The characters that uni_string() should give.

my $a_grave     = chr utf8::unicode_to_native(0xE0);
my $A_grave     = chr utf8::unicode_to_native(0xC0);
my $next_line   = chr utf8::unicode_to_native(0x85);

is(uni_string('\xe0bc'), $a_grave . "bc", "literals are left alone");
is(uni_string('\x{e0}\xE0\o{340}'), $a_grave x 3, "each way to write a number");
is(uni_string('\x41\x09\x0a'), "A\t\n", "ASCII and control characters");
is(uni_string('\x{85}'), $next_line, "C1 control character");
is(uni_string('\012\0\377x'), "\n\0" . chr(utf8::unicode_to_native(0xFF)) . "x",
   "octal");
is(uni_string('\cA\c?'), "\cA\c?", "control characters by letter");
is(uni_string('a\\\\xe0'), 'a\\xe0', "escaped backslash");
is(uni_string('\t\n\r\f\a\e'), "\t\n\r\f\a\e", "mnemonics");
is(uni_string('$x @y'), '$x @y', "nothing is interpolated");

ok(!utf8::is_utf8(uni_string('\xe0bc')), "no need for UTF-8 below 256");
ok(utf8::is_utf8(uni_string('\xe0\x{100}')), "UTF-8 for 256 and above");
is(uni_string('\xe0\x{100}'), $a_grave . "\x{100}", "mixed string");

is(uni_string('\N{U+E0}b'), "\N{U+E0}b", "\\N{U+...}");
ok(utf8::is_utf8(uni_string('\N{U+E0}b')), "\\N{U+...} makes a string UTF-8");

# Patterns, tried against every character below 256.

sub matches {
    my ($pattern, $modifiers) = @_;
    $modifiers //= "";
    my $qr = eval "qr/(?^$modifiers:\$pattern)/" // die $@;

    return join " ", map  { sprintf "%02X", $_ }
                     grep { chr(utf8::unicode_to_native($_)) =~ /\A$qr\z/ }
                     0 .. 255;
}

is(matches(uni_pattern('[\xe0\xe1]')), "E0 E1", "class");
is(matches(uni_pattern('[\xe0\xe1]'), "ui"), "C0 C1 E0 E1", "class under /i");
is(matches(uni_pattern('\xe0'), "ui"), "C0 E0", "single character under /i");
is(matches(uni_pattern('[\x09\x41b]')), "09 41 62", "controls and literals");

is(matches(uni_pattern('\012')), "0A", "octal");
is(matches(uni_pattern('[\012\101]')), "0A 41", "octal in a class");
is(matches(uni_pattern('\cA')), "01", "control character by letter");
is(matches(uni_pattern('[\N{U+E0}\xe1]')), "E0 E1", "with \\N{U+...}");

is(matches(uni_pattern('[\101-\103]')), "41 42 43", "octal range");
is(matches(uni_pattern('[\x41-\x43]')), "41 42 43", "range");
is(matches(uni_pattern('[\x48-\x4b]')), "48 49 4A 4B",
   "range which is not consecutive in EBCDIC");
is(matches(uni_pattern('[^\x01-\xff]')), "00", "inverted range");
is(matches(uni_pattern('[\xfe-\x{100}]')), "FE FF", "range crossing 256");
like("\x{150}", qr/${\uni_pattern('^[\xfe-\x{200}]$')}/, "its upper part");

is(matches(uni_pattern('[]\x41]')), "41 5D", "class with a leading ]");
is(matches(uni_pattern('[-\x41]')), "2D 41", "class with a leading -");
is(matches(uni_pattern('[\x41-]')), "2D 41", "class with a trailing -");
is(matches(uni_pattern('[\x41\-\x43]')), "2D 41 43", "class with an escaped -");
is(matches(uni_pattern('[[:digit:]\x41]')), "30 31 32 33 34 35 36 37 38 39 41",
   "class with a POSIX class");

like("A-C", qr/${\uni_pattern('^\x41-\x43$')}/, "not a range outside a class");
like($a_grave . "bc", qr/${\uni_pattern('^\xe0bc$')}/, "literals in a pattern");
like('\xe0', qr/${\uni_pattern('^\\\\xe0$')}/, "escaped backslash in a pattern");
like("aa", qr/${\uni_pattern('^(\x61)\1$')}/, "backreference");
like("A1", qr/${\uni_pattern('^\x{41}1$')}/, "number followed by a digit");

unlike($A_grave, qr/${\uni_pattern('^\xe0$')}/i, "does not force Unicode rules");
like($A_grave, qr/${\uni_pattern('^\N{U+E0}$')}/i, "\\N{U+...} does force them");

# What cannot be converted fails on every platform.

for my $bad ('[a-\xff]', '[\x20-z]', '[\xff-\x20]', '(?[ [\xe0] ])', '\xg',
             '\101') {
    ok(!eval { uni_pattern($bad); 1 }, "uni_pattern rejects $bad");
}

for my $bad ('\N{DIGIT ONE}', '\xg', '\q', '\\') {
    ok(!eval { uni_string($bad); 1 }, "uni_string rejects $bad");
}

done_testing();
