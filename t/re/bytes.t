#!./perl

# Pattern matching under 'use bytes'.  In its scope a UTF-8 string is
# matched as the octets of its encoding, and a pattern compiled there is
# octets too.  Every part of the engine has to agree on that, so these
# tests use patterns that exercise the optimizer as well as the matcher.

BEGIN {
    chdir 't' if -d 't';
    require './test.pl';
    set_up_inc('../lib');
}

use strict;
use warnings;

my $TODO_INTUIT = 'the optimizer sees characters under use bytes';
my $TODO_CONCAT = 'interpolation encodes UTF-8 elements again';
my $TODO_WIDE = 'escapes above 0xFF are not octets';
my $TODO_NAME = 'a Latin-1 \p{Name=...} is read as UTF-8';

# The UTF-8 octets of a character string, as a byte string.
sub enc {
    my $s = shift;
    utf8::encode($s);
    return $s;
}

# Pattern source that matches the given byte string octet by octet.
sub hexpat {
    return join '', map { sprintf '\\x%02X', ord } split //, shift;
}

# Run code compiled from a string, with $_ aliased to the second
# argument.  A pattern spelled out from the variables here is then a
# constant pattern, as in source code.  The code does not run inside an
# eval, so an error fails the test file instead of passing for a failed
# match.
sub run_src {
    my $src  = shift;
    my $code = eval "sub { $src }" or die $@;
    for ($_[0]) {
        return $code->();
    }
}

# Compile a pattern under 'use bytes' from a run-time string.
sub bytes_qr {
    my $p = shift;
    use bytes;
    return qr/$p/;
}

my $wide = "\x{100}";
my $W    = hexpat(enc($wide));          # \xC4\x80 on ASCII platforms

# Literal octets

{
    my $s = "a${wide}b";

    ok(run_src(q{ use bytes; /^.{4}$/s }, $s),
       'each octet is one character to the pattern');
    ok(!run_src(q{ use bytes; /^.{3}$/s }, $s),
       '... so the character count does not match');

    local $::TODO = $TODO_INTUIT;
    ok(run_src(qq{ use bytes; /$W/ }, $s), 'fixed octets of a character');
    ok(run_src(qq{ use bytes; /^a$W/ }, $s),
       'octets anchored to the start of the string');
    ok(run_src(qq{ use bytes; /a${W}b\$/ }, $s),
       'octets anchored to the end of the string');
    ok(run_src(qq{ use bytes; /(??{""})$W/ }, $s),
       'octets after a code block');
    ok(run_src(qq{ use bytes; /a.*$W/ }, $s),
       'octets as a floating substring');
}

# A code point above 0xFF written as an escape in a pattern compiled
# under the pragma means the octets of its UTF-8 encoding, as it does in
# a string literal, and they behave as those octets written out.

{
    my $s   = "a${wide}b";
    my $oct = enc($s);
    my $p   = $wide;
    my $two = enc($wide x 2);
    my $seq = '\N{LATIN CAPITAL LETTER A WITH MACRON AND GRAVE}';
    my $grave = enc("$wide\x{300}");

    ok(do { use bytes; $grave =~ /^$seq\z/ },
       'a named sequence looked up at run time is its octets');

    local $::TODO = $TODO_WIDE;
    ok(do { use bytes; $oct =~ /a\x{100}b/ }, '... also in a byte string');
    ok(do { use bytes; $oct =~ /\N{U+100}/ }, '... and so does \N{U+100}');
    ok(do { use bytes; $oct =~ /\o{400}/ }, '... and \o{400}');
    ok(do { use bytes; $two =~ /^\x{100}{2}\z/ },
       'a quantifier applies to all the octets');
    ok(do { use bytes; "a$two" =~ /^a\x{100}{2}\z/ },
       '... also after literal text');
    ok(do { use bytes; "ab$two" =~ /^ab\x{100}+\z/ }, '... and with +');
    ok(do { use bytes; "a$two" =~ /^a \x{100}  # two of them
                                    {2} \z/x },
       '... and with /x space and a comment before it');
    ok(do { use bytes; $two =~ /^\N{U+100}{2}\z/ }, '... and to \N{U+100}');
    my $a_wide = enc("A$wide");
    ok(do { use bytes; $a_wide =~ /^\N{U+41.100}\z/ },
       'a \N{U+...} sequence matches its octets');
    ok(do { use bytes; "$a_wide$a_wide" =~ /^\N{U+41.100}{2}\z/ },
       '... and a quantifier applies to all of them');
    ok(do { use bytes; "AB$a_wide" =~ /^\N{U+41.42}\N{U+41.100}\z/ },
       '... also after another sequence in the same pattern');

    # A name that toke.c did not resolve is looked up when the pattern is
    # compiled
    my $name = '\N{LATIN CAPITAL LETTER A WITH MACRON}';
    ok(do { use bytes; enc($wide) =~ /^$name\z/ },
       'a name looked up at run time is its octets');

    # A legacy octal escape above 0xFF too
    ok(do { use bytes; enc("\x{1FF}") =~ /^\777\z/ },
       'an octal escape above 0xFF is its octets');
}

# A sequence with a code point above 0xFF is the UTF-8 octets of all of
# it, Latin-1 members included, as in a string literal, whichever way it
# is written.  The octets are written out as escapes, so /x does not take
# one of them as white space.

SKIP: {
    skip 'the octets differ on EBCDIC', 7 if $::IS_EBCDIC;

    my $vert   = enc("\x{E9}\x{329}");
    my $latin1 = "\xE9" . substr($vert, 2);
    my $ogonek = enc("\x{105}\x{301}");     # 0x85 is white space to /x
    my $vname  = '\N{LATIN SMALL LETTER E WITH VERTICAL LINE BELOW AND ACUTE}';
    my $oname  = '\N{LATIN SMALL LETTER A WITH OGONEK AND ACUTE}';
    my $o1name = '\N{LATIN SMALL LETTER A WITH OGONEK}';

    ok(do { use bytes; $latin1 !~ /^\N{U+E9.329}\z/ },
       'a mixed \N{U+...} sequence is not a Latin-1 character and octets');
    ok(do { use bytes; $latin1 !~ /^$vname\z/ },
       '... nor is the same sequence named at run time');
    ok(do { use bytes; $vert =~ /^$vname\z/ },
       'the named sequence is the octets of all of it');

    local $::TODO = $TODO_WIDE;
    ok(do { use bytes; $vert =~ /^\N{U+E9.329}\z/ },
       'a mixed \N{U+...} sequence is the octets of all of it');
    ok(do { use bytes; $ogonek =~ /^\N{U+105.301}\z/x },
       'a \N{U+...} sequence under /x');
    ok(do { use bytes; $ogonek =~ /^$oname\z/x },
       '... and a named sequence');
    ok(do { use bytes; enc("\x{105}") =~ /^$o1name\z/x },
       '... and a name');
}

# A code point that is not portable still warns

SKIP: {
    skip 'no such code point on EBCDIC', 1 if $::IS_EBCDIC;
    skip 'needs a 64-bit IV', 1 if length sprintf("%x", ~0) <= 8;

    my @warnings;
    local $SIG{__WARN__} = sub { push @warnings, @_ };
    eval 'use bytes; use warnings; qr/\x{80000000}/; 1' or die $@;
    like("@warnings", qr/^Code point 0x80000000 is not Unicode, .* not portable/,
         'an escape that needs a Perl extension still warns');
}

# Under the pragma /i folds only ASCII, and /u or /a fold each octet as a
# Latin-1 character.  Something that requires Unicode rules, such as \N{}
# for a character below 0x100, makes /i fold as /u does.  An escape above
# 0xFF follows its octets, and \N{U+...} or \p{Name=...} above 0xFF does
# not switch the pattern to /u.

SKIP: {
    skip 'the octets differ on EBCDIC', 19 if $::IS_EBCDIC;

    my $c480 = "\xC4\x80";
    my $e480 = "\xE4\x80";
    my $c481 = "\xC4\x81";

    ok(!do { use bytes; $e480 =~ /\x{100}/i },
       '/i does not fold the octets of \x{100}');
    ok(!do { use bytes; $c481 =~ /\x{100}/i }, '... nor reach \x{101}');
    ok(!do { use bytes; $e480 =~ /\N{U+100}/i },
       '/i does not fold the octets of \N{U+100} either');
    ok(!do { use bytes; "\xC9$c480" =~ /^\N{U+E9.100}\z/i },
       '... nor of a sequence with a Latin-1 letter');
    ok(!do { use bytes; "\xC9$c480" =~ /\xE9\N{U+100}/i },
       '... nor make other letters fold as Latin-1');
    ok(!do { use feature 'unicode_strings'; use bytes; "\xC9" =~ /\xE9/i },
       '/i folds ASCII only also with unicode_strings');
    ok(do { use bytes; "\xE9\xE9" =~ /\N{U+E9}\xC9/i },
       '... but folds Latin-1 after \N{} of a Latin-1 character');
    my $name = '\N{LATIN CAPITAL LETTER A WITH MACRON}';
    ok(!do { use bytes; $e480 =~ /$name/i },
       '... and a name looked up at run time does not fold its octets');

    local $::TODO = $TODO_WIDE;
    ok(do { use bytes; $c480 =~ /\x{100}/i }, '/i matches the octets');
    my $pname = '\p{Name=LATIN CAPITAL LETTER A WITH MACRON}';
    ok(do { use bytes;
            "A$c480" =~ /a$pname/i && "\xC9$c480" !~ /\xE9$pname/i },
       '\p{Name=...} above 0xFF leaves /i folding ASCII only');
    ok(do { use bytes; "A$c480" =~ /a\N{U+100}/i },
       '... and ASCII letters next to \N{U+100} still fold');
    ok(do { use bytes; $e480 =~ /\x{100}/iu },
       '/iu folds the octets as Latin-1 characters');
    is(do { use bytes; $e480 =~ /\x{100}/iu ? 1 : 0 },
       do { use bytes; $e480 =~ /\xC4\x80/iu ? 1 : 0 },
       '... as /\xC4\x80/iu does');
    is(do { use bytes; $e480 =~ /\N{U+100}/iu ? 1 : 0 },
       do { use bytes; $e480 =~ /\xC4\x80/iu ? 1 : 0 },
       '... and so does \N{U+100}');
    ok(do { use bytes; "a$e480" =~ /^\N{U+41.100}\z/iu },
       '... and a \N{U+...} sequence');
    is(do { use bytes; "a$e480" =~ /^\N{U+41.100}\z/iu ? 1 : 0 },
       do { use bytes; "a$e480" =~ /^\x41\xC4\x80\z/iu ? 1 : 0 },
       '... as its code points written out do');

    # A literal that /i folds ends the node before the octets of the
    # escape that follows it
    ok(do { use bytes; "S$c480" =~ /s\x{100}/i && "SS$c480" =~ /ss\x{100}/i },
       'a folding literal before an escape above 0xFF');
    ok(do { use bytes; "\xDF$c480" =~ /ss\x{100}/iu },
       '... also one with a multi-character fold');
    ok(do { use bytes; "S$c480" =~ /(?l)s\x{100}/i },
       '... and under locale rules');
}

# A code block after an interpolated UTF-8 element sees the match go on
# through the element's octets

{
    my $s = enc("${wide}b");
    my $p = $wide;
    my $x = 0;

    local $::TODO = $TODO_CONCAT;
    ok(do { use bytes; $s =~ /$p(?{ $x = 1 })b/ } && $x,
       'a code block after an interpolated element runs');
}

# A bracketed class matches one octet under the pragma, so a code point
# above 0xFF written in it is an error.  \p{} and the class that (?[ ])
# builds are not affected.

# The error from compiling a pattern under 'use bytes', without the
# location of the eval.
sub bytes_error {
    my ($src, $flags) = (@_, '');
    return '' if eval "use bytes; qr/$src/$flags; 1";
    (my $err = $@) =~ s/ at \(eval \d+\) line \d+\.\n\z//;
    return $err;
}

sub wide_error {
    my ($cp, $marked) = @_;
    return "Use of code point 0x$cp out of range under \"use bytes\""
         . " in regex; marked by <-- HERE in m/$marked/";
}

{
    is(bytes_error($_), '', "/$_/ compiles")
        for '\p{L}', '[\p{L}]', '[\xFF]', '\x{100}', '[\N{U+41.42}]',
            '(?[ \w ])', '(?[ \p{L} ])', '(?[ ! [a] ])';
    is(bytes_error($_, 'iu'), '', "/$_/iu compiles, though it folds above 0xFF")
        for '[k]', '[\xB5]';

    local $::TODO = $TODO_WIDE;
    is(bytes_error('[\x{100}]'), wide_error('100', '[\x{100} <-- HERE ]'),
       'a code point above 0xFF in a class is an error');
    is(bytes_error('[^\x{2028}]'),
       wide_error('2028', '[^\x{2028} <-- HERE ]'), '... also when negated');
    is(bytes_error('[a-\x{100}]'), wide_error('100', '[a-\x{100} <-- HERE ]'),
       '... and in a range that reaches above 0xFF');
    is(bytes_error('[\x{100}-\x{200}]'),
       wide_error('100', '[\x{100}-\x{200} <-- HERE ]'),
       '... which names the first such code point');
    is(bytes_error('[\N{U+100}]'), wide_error('100', '[\N{U+100} <-- HERE ]'),
       '... however it is written');
    is(bytes_error('[\x{1E9E}]', 'i'),
       wide_error('1E9E', '[\x{1E9E} <-- HERE ]'),
       '... also when it folds to more than one character');
    is(bytes_error('[\x{FB00}]', 'i'),
       wide_error('FB00', '[\x{FB00} <-- HERE ]'), '... like a ligature');
    is(bytes_error('[\N{U+41.100}]'),
       wide_error('100', '[\N{U+41.100} <-- HERE ]'),
       '... or is part of a sequence');
    is(bytes_error('[^\N{U+41.100}]'),
       wide_error('100', '[^\N{U+41.100} <-- HERE ]'),
       '... also where only its first character would be used');
    is(bytes_error('[a-\N{U+41.100}]'),
       wide_error('100', '[a-\N{U+41.100} <-- HERE ]'),
       '... like the end of a range');
    is(bytes_error('[\777]'), wide_error('1FF', '[\777 <-- HERE ]'),
       '... or in octal');
    is(bytes_error('(?[ [\x{100}] ])'),
       wide_error('100', '(?[ [\x{100} <-- HERE ] ])'),
       '... and in a class inside (?[ ])');
    is(bytes_error('(?[ \x{100} ])'),
       wide_error('100', '(?[ \x{100}  <-- HERE ])'),
       '... or as an operand of (?[ ])');

    # A pattern interpolated at run time is compiled when the match runs
    my $s   = "a${wide}b";
    my $cls = '[\x{100}]';
    eval { use bytes; $s =~ /$cls/ };
    (my $err = $@) =~ s/ at .* line \d+\.\n\z//;
    is($err, wide_error('100', '[\x{100} <-- HERE ]'),
       'an interpolated class is an error when the match runs');

    # A qr// joined with other text is compiled again from its text, here
    # under the pragma
    my $q = qr/[\x{100}]/;
    eval { use bytes; $s =~ /a$q/ };
    ($err = $@) =~ s/ at .* line \d+\.\n\z//;
    is($err, wide_error('100', 'a(?^u:[\x{100} <-- HERE ])'),
       '... and so is a class from outside joined with text inside');

    my $name = '[\N{LATIN CAPITAL LETTER A WITH MACRON}]';
    eval { use bytes; $s =~ /$name/ };
    ($err = $@) =~ s/ at .* line \d+\.\n\z//;
    is($err, wide_error('100', $name =~ s/]\z/ <-- HERE ]/r),
       '... and so is a name looked up at run time');

    $name = '[\N{LATIN CAPITAL LETTER A WITH MACRON AND GRAVE}]';
    eval { use bytes; $s =~ /$name/ };
    ($err = $@) =~ s/ at .* line \d+\.\n\z//;
    is($err, wide_error('100', $name =~ s/]\z/ <-- HERE ]/r),
       '... also for a named sequence');
}

# A name in a single-quoted pattern is looked up by toke.c, which does
# not allow one above 0xFF under the pragma, in a class or not

{
    for my $src (q{qr'\N{LATIN CAPITAL LETTER A WITH MACRON}'},
                 q{qr'[\N{LATIN CAPITAL LETTER A WITH MACRON}]'})
    {
        eval "use bytes; $src; 1";
        like($@, qr/^Character 0x0100 with name 'LATIN CAPITAL LETTER A WITH MACRON' is above 0xFF with 'use bytes' in effect/,
             "$src is an error");
    }
}

# \p{Name=...} names a character or sequence as \N{} does, so above 0xFF
# it is the octets outside a bracketed class and an error in one, and so
# is its complement.  Within Latin-1 it is the character.

{
    my $a_name = 'LATIN CAPITAL LETTER A WITH MACRON';
    my $seq    = 'LATIN CAPITAL LETTER A WITH MACRON AND GRAVE';
    my $mixed  = 'LATIN SMALL LETTER E WITH VERTICAL LINE BELOW AND ACUTE';

    my $a_oct   = enc($wide);
    my $seq_oct = enc("$wide\x{300}");
    my $mix_oct = enc("\x{E9}\x{329}");
    my $ogo_oct = enc("\x{105}\x{301}");

    local $::TODO = $TODO_WIDE;
    for my $p ("\\p{Name=$a_name}", "\\p{na=$a_name}",
               "\\p{ name : \L$a_name\E }", "\\p{utf8::Na=$a_name}")
    {
        ok(do { use bytes; "a${a_oct}b" =~ /^a${p}b\z/ },
           "$p is its octets");
    }
    my $sp = "\\p{Name=$seq}";
    ok(do { use bytes; $seq_oct =~ /^$sp\z/ },
       '... and a named sequence is the octets of all of it');
    my $mp = "\\p{Name=$mixed}";
    ok(do { use bytes; $mix_oct =~ /^$mp\z/ },
       '... also with a Latin-1 member');
    my $op = '\p{Name=LATIN SMALL LETTER A WITH OGONEK AND ACUTE}';
    ok(do { use bytes; $ogo_oct =~ /^$op\z/x }, '... under /x');
    ok(do { use bytes; "$a_oct$a_oct" =~ /^\p{Name=$a_name}{2}\z/ },
       '... and a quantifier applies to all of them');

    is(bytes_error("[\\p{Name=$a_name}]"),
       wide_error('100', "[\\p{Name=$a_name} <-- HERE ]"),
       '\p{Name=...} above 0xFF in a class is an error');
    is(bytes_error("[\\p{Name=$seq}]"),
       wide_error('100', "[\\p{Name=$seq} <-- HERE ]"),
       '... and so is a named sequence');
    is(bytes_error("\\P{Name=$a_name}"),
       wide_error('100', "\\P{Name=$a_name} <-- HERE "),
       '... and \P{Name=...} outside a class');
    is(bytes_error("\\p{^Name=$a_name}"),
       wide_error('100', "\\p{^Name=$a_name} <-- HERE "),
       '... and \p{^Name=...}');
    is(bytes_error("(?[ \\p{Name=$a_name} ])"),
       wide_error('100', "(?[ \\p{Name=$a_name} <-- HERE  ])"),
       '... and \p{Name=...} in (?[ ])');
}

# Within Latin-1, \p{Name=...} is the character.  charnames gives its
# value under the pragma as a byte string.

{
    local $::TODO = $TODO_NAME;
    my $e_name = 'LATIN SMALL LETTER E WITH ACUTE';
    my $e9     = chr utf8::unicode_to_native(0xE9);
    my $ep     = "\\p{Name=$e_name}";

    is(do { use bytes; eval { $e9 =~ /^$ep\z/ ? 1 : 0 } // $@ }, 1,
       '\p{Name=...} in Latin-1');
    is(do { use bytes; eval { $e9 =~ /^[$ep]\z/ ? 1 : 0 } // $@ }, 1,
       '... also in a class');
    is(do { use bytes; eval { "a" =~ /^\P{Name=$e_name}\z/ ? 1 : 0 } // $@ },
       1, '... and \P{}');

    # It makes /i fold Latin-1, as \N{} of such a character does
    my $C9  = chr utf8::unicode_to_native(0xC9);
    my $pat = sprintf '^\x{%X}%s\z', ord $e9, $ep;
    ok(do { use bytes; "$C9$e9" =~ /$pat/i },
       '... and makes /i fold Latin-1');
}

# A \p{name=/.../} wildcard is a set of code points, like any other
# property, so its members above 0xFF, sequences included, never match

{
    no warnings 'experimental::uniprop_wildcards';
    my $latin1 = '\p{name=/^LATIN SMALL LETTER E WITH ACUTE$/}';
    my $both   = '\p{name=/^LATIN SMALL LETTER E WITH (?:ACUTE|MACRON)$/}';
    my $seqs   = '\p{name=/^LATIN CAPITAL LETTER A WITH MACRON/}';
    my $e_mac  = enc("\x{113}");
    my $a_mac  = enc($wide);
    my $a_grv  = enc("$wide\x{300}");
    my $e9     = chr utf8::unicode_to_native(0xE9);

    ok(do { use bytes; $e9 =~ /^$latin1\z/ },
       'a wildcard that matches Latin-1 only');
    ok(do { use bytes; $e9 =~ /^$both\z/ },
       'a wildcard that matches Latin-1 and more matches the Latin-1');
    ok(do { use bytes; $e_mac !~ /$both/ }, '... but not the octets of more');
    ok(do { use bytes; $e9 =~ /^[$both]\z/ }, '... also in a class');
    ok(do { use bytes; $a_mac !~ /$seqs/ && $a_grv !~ /$seqs/ },
       'a wildcard does not match the octets of a sequence');
}

# A property is looked up once, also when switching to Unicode rules
# restarts the parse, so its warnings are given once

{
    my @warnings;
    local $SIG{__WARN__} = sub { push @warnings, @_ };
    my $wild = '\p{name=:^LATIN SMALL LETTER A\z:}';
    my $hyph = '\p{Hyphen}';

    my $re = do { use bytes; qr/\w$wild/ };
    is(scalar @warnings, 1, 'a wildcard after \w warns once');
    @warnings = ();
    $re = do { use bytes; qr/\w$hyph/ };
    is(scalar @warnings, 1, '... and so does a deprecated property');
}

# A property or wildcard whose only member is above 0xFF never matches
# under the pragma, and the pattern stays octets, so an escape after it
# still means its octets

sub IsWideOnly { "0100\n" }

{
    no warnings 'experimental::uniprop_wildcards';
    local $::TODO = $TODO_WIDE;
    my $wild = '\p{name=/^LATIN CAPITAL LETTER A WITH MACRON\z/}';
    my $s    = "ba" . enc($wide);

    ok(do { use bytes; $s =~ /(?:\p{IsWideOnly}|b)a\x{100}/ },
       'a user-defined property above 0xFF, then an escape above 0xFF');
    ok(do { use bytes; $s =~ /(?:$wild|b)a\x{100}/ },
       '... and the same with a wildcard');
}

# Patterns compiled outside the pragma keep their meaning in it

{
    my $s = "a${wide}b";
    my $q = qr/[\x{100}]/;
    my $e = qr/\x{100}/;
    ok(eval { use bytes; $s =~ $q; 1 }, 'a class from outside is not an error');

    # Joined with other text, the qr// is rebuilt from its text, so its
    # escape means the octets again

    # The other way round, a qr// compiled under the pragma and joined
    # with other text outside it is compiled again there, so its escape
    # means the character
    my $in = do { use bytes; qr/\x{100}/ };
    ok("a$wide" =~ /^a$in\z/, 'an escape rebuilt outside is the character');

    local $::TODO = $TODO_INTUIT;
    ok(!do { use bytes; $s =~ $e },
       'an escape from outside keeps its code point');
}

# Character classes

{
    my $s  = "a${wide}b";
    my @o  = split //, enc($wide);
    my $c0 = hexpat($o[0]);
    my $c1 = hexpat($o[1]);

    local $::TODO = $TODO_INTUIT;
    ok(run_src(qq{ use bytes; /a[$c0][$c1]b/ }, $s),
       'classes of single octets');
    ok(run_src(qq{ use bytes; /[$c0\\x00]$c1/ }, $s),
       'a class as a start class');
}

# Quantified groups of byte sequences.  The minimum length and the
# offsets of the optimizer's substrings count octets here, not
# characters.

{
    my $s   = "\x{8B70}\x{4E8B}";

    # Each alternative is a lead octet followed by the right number of
    # any octets, so the pattern fits the encoding on EBCDIC too.
    my $alt = join '|', map {
        my $e = enc($_);
        hexpat(substr($e, 0, 1)) . '.' x (length($e) - 1);
    } split //, $s;
    $alt = "(?:$alt)";

    use bytes;
    ok($s =~ bytes_qr("^$alt$alt\$"), 'repeated group, written out');
    ok($s =~ bytes_qr("^$alt\{2}\$"), 'repeated group, {2}');
    ok($s =~ bytes_qr("^$alt*\$"), 'repeated group, *');

    local $::TODO = $TODO_INTUIT;
    ok($s =~ bytes_qr("^$alt+\$"), 'repeated group, +');
}

# GH #25178: XML::DOM checks names with a pattern that spells out the
# UTF-8 encodings of the letters it accepts.  When nested alternations
# got a start class, this match started to fail.

SKIP: {
    skip 'UTF-8 octets differ on EBCDIC', 2 if $::IS_EBCDIC;

    my $s  = "\x{8B70}\x{4E8B}\x{9332}";
    my $re = qr/^(?:\xE4(?:[\xB8-\xBF][\x80-\xBF])
                   |\xE8(?:[\x80-\xBF][\x80-\xBF])
                   |\xE9(?:[\x80-\xBD][\x80-\xBF]|\xBE[\x80-\xA5]))+$/x;

    local $::TODO = $TODO_INTUIT;
    ok(do { use bytes; $s =~ $re }, 'GH #25178 alternation with a start class');
    ok(do { use bytes; $s =~ /^$re$/ }, '... interpolated in a bytes pattern');
}

# Patterns compiled in one scope and matched in the other.  The pattern
# keeps the view it was compiled with, and the target takes the view of
# the scope where the match runs.

{
    my $s = "a${wide}b";

    my $in = do { use bytes; my $p = $W; qr/$p/ };
    ok(!($s =~ $in), 'an octet pattern does not match the characters');
    ok(enc($s) =~ $in, '... but matches the encoded string');

    my $char_qr = qr/$wide/;
    my $esc_qr  = qr/\x{100}/;
    my $e9      = chr utf8::unicode_to_native(0xE9);
    my $e9_qr   = qr/$e9/;
    my $latin   = "$e9$wide";
    my $oct     = run_src(qq{ qr/$W/ });
    my $p       = $wide;

    local $::TODO = $TODO_INTUIT;
    ok(!do { use bytes; $s =~ $char_qr },
       'a character pattern does not match the octets');
    ok(!do { use bytes; $s =~ /$char_qr/ },
       '... also when it is the whole of an interpolated pattern');
    ok(!do { use bytes; $s =~ $esc_qr }, '... or spelled with an escape');
    ok(!do { use bytes; $s =~ /$esc_qr/ },
       '... also when it is the whole of an interpolated pattern');
    is(do { use bytes; $latin =~ $e9_qr ? 1 : 0 },
       enc($latin) =~ $e9_qr ? 1 : 0,
       'a character below 256 matches as against the encoded string');
    ok(do { use bytes; $s =~ $oct },
       'an octet pattern from outside matches the octets');
    ok(do { use bytes; $s =~ /$p/ },
       'an interpolated UTF-8 string is octets');

    local $::TODO = $TODO_CONCAT;
    ok(do { use bytes; $s =~ /a$p/ },
       '... also when concatenated with a literal');
    ok(do { use bytes; $s =~ /a${p}b/ },
       '... and with literals on both sides');
}

# Interpolation joins the elements as octets, whatever mix of UTF-8 and
# byte strings it is given.

{
    my $p  = $wide;
    my $e  = enc($wide);
    my $hi = "\xE9";
    my @a  = ('a', 'b');
    my $q  = qr/$wide/;

    my $two  = $e x 2;
    my $high = "$e$hi";
    my $s    = "a${wide}b";

    local $::TODO = $TODO_CONCAT;
    ok(do { use bytes; $two =~ /$p$p/ }, 'two UTF-8 elements');
    ok(do { use bytes; $high =~ /^$p$hi$/ },
       'a UTF-8 element followed by a high byte');

    # An overloaded concatenation can return a UTF-8 string and leave the
    # pattern built so far with the UTF-8 flag.  Elements after it are
    # still octets.
    my $obj = Cat->new($wide);
    my $cat = do { use bytes; qr/^$obj$p\z/ };
    my $enc = enc($wide . $wide);
    ok(do { use bytes; $enc =~ $cat }, 'after an overloaded concatenation');

    # The overloaded concatenation itself runs outside the pragma and reads
    # the octets built before it as characters, so joining them with a
    # UTF-8 string encodes them again
    {
        local $::TODO =
            'an overloaded concatenation encodes the octets before it again';
        my $cat_after = do { use bytes; qr/^$p$obj\z/ };
        ok(do { use bytes; $enc =~ $cat_after },
           'before an overloaded concatenation');
    }

    # A character interpolated into a class is its octets, so the class
    # holds each of them, unlike the escape, which is an error there
    my @o = split //, $e;
    ok(do { use bytes; join('', reverse @o) =~ /^[$p]+\z/ },
       'a class of the octets of an interpolated character');

    local $::TODO = $TODO_INTUIT;
    ok(do { use bytes; local $" = $wide; $s =~ /^@a$/ },
       'an array joined with a UTF-8 $"');

    # Joined with other text, the qr// is rebuilt from its text inside the
    # pragma, so its literal U+0100 is read as octets.  Used alone it
    # keeps its compiled meaning, as tested above.
    ok(do { use bytes; $s =~ /^a$q/ },
       'a qr// compiled outside, interpolated inside');
}

# Captures, $&, @- and @+ are bytes and byte offsets

{
    my @o  = split //, enc($wide);
    my $re = bytes_qr(hexpat($o[1]));
    my $s = "x${wide}y";
    my $t = "a${wide}b";

    use bytes;

    my @m = $s =~ /(.)(.)(.)/s;
    is(scalar @m, 3, 'three captures');
    is($m[0], 'x', 'first capture');
    is($m[1], $o[0], 'second capture is the first octet');
    is($m[2], $o[1], 'third capture is the second octet');
    ok(!utf8::is_utf8($m[1]), 'captures are byte strings');

    local $::TODO = $TODO_INTUIT;
    ok($t =~ $re, 'match a single continuation octet');
    is($-[0], 2, '@- counts octets');
    is($+[0] - $-[0], 1, q{@+ counts octets});
    is($&, $o[1], '$& is the octet');
    is($`, "a$o[0]", '$` ends in the middle of the character');
    is($', 'b', q{$' is the rest});
}

# s/// and split

{
    my $s  = "a${wide}b";
    my @o  = split //, enc($wide);
    my $o1 = hexpat($o[1]);

    # Substitute in a copy, which the octets leave as malformed UTF-8,
    # and keep only its octets
    my $u = "${wide}${wide}";
    my ($count, $got) = do {
        use bytes;
        my $c = $u;
        my $n = $c =~ s/(.)/<$1>/gs;
        ($n, join ' ', map { ord substr($c, $_, 1) } 0 .. length($c) - 1);
    };
    is($count, 4, 's///g iterates over the octets');
    is($got, join(' ', map { ord } split //, join '', map { "<$_>" } @o, @o),
       '... and replaces each of them');

    my @f = run_src(qq{ use bytes; split /$o1/ }, $s);
    is(scalar @f, 2, 'split on an octet');
    is($f[0], "a$o[0]", '... first field');
    is($f[1], 'b', '... second field');

    my @all = do { use bytes; split //, $s };
    is(scalar @all, 4, 'split // returns octets');

    local $::TODO = $TODO_INTUIT;
    my $t = $s;
    my $n = run_src(qq{ use bytes; s/$W/X/ }, $t);
    is($n, 1, 's/// matches the octets');
    is($t, 'aXb', '... and replaces them');

    my $r = run_src(qq{ use bytes; s/$W/Y/r }, $s);
    is($r, 'aYb', 's///r replaces the octets');
}

# The rule itself.  Under 'use bytes' a UTF-8 string is its octets, and
# where a pattern was compiled decides how its text is read.  So a match
# under the pragma must give what matching the encoded string gives
# outside it: against the same pattern if that was compiled outside, and
# against a pattern compiled outside from the encoded text if it was
# compiled inside.  Each test lists the cases where the two differ.

my @subjects = (
    "a\x{100}b", "\x{100}", "\xE9\x{100}", "\x{9332}", "\xC9\x{100}",
    "caf\xE9\x{263A}", "\xDF\x{100}", "ss\x{100}", "\x{85}\x{100}",
    "\xA0\x{2028}", "a\x{10000}b", "\r\n\x{100}", "abc\x{100}def",
    "\x{1E9E}",
);
utf8::upgrade($_) for @subjects;

# The result of a match, $& and the captures, as hex octets
sub result_hex {
    my $matched = shift;
    return 'n' if !$matched;
    return join '|', 'y', map { defined ? unpack('H*', $_) : '-' } @_;
}

sub match_hex {
    my ($s, $re) = @_;
    return result_hex(scalar($s =~ $re), $&, @{^CAPTURE});
}

sub match_hex_bytes {
    use bytes;
    my ($s, $re) = @_;
    return result_hex(scalar($s =~ $re), $&, @{^CAPTURE});
}

# Match each subject under the pragma against $in, and its encoding
# outside against $out.  Returns the cases that differ.
sub differences {
    my ($in, $out) = @_;
    my @diff;
    for my $s (@subjects) {
        my $got  = match_hex_bytes($s, $in);
        my $want = match_hex(enc($s), $out);
        push @diff, sprintf('%s on %vX: %s, want %s', $in, $s, $got, $want)
            if $got ne $want;
    }
    return @diff;
}

# Patterns compiled outside: the string is octets, the pattern keeps its
# characters.

{
    my %patterns = (
        'characters' => [
            qr/\x{100}/, qr/\xC4\x80/, qr/\xE9/, qr/\N{U+E9}/, qr/\x{9332}/,
            qr/\xE9/i, qr/\xE9/iu, qr/(?u:\xE9)/i, qr/\xC9/iu,
            qr/\xDF/i, qr/\xDF/iu, qr/(?i)ss/,
        ],
        'dots and anchors' => [
            qr/^a.b\z/, qr/^a..b\z/, qr/^a.+b\z/s, qr/(.)/, qr/a\x{100}?b/,
            qr/(?<=\xC4)\x80/, qr/\x80\z/, qr/^\xC4/,
        ],
        'bracketed classes' => [
            qr/[\x80-\xFF]+/, qr/[^a-z]+/, qr/[\x{100}-\x{200}]/,
            qr/[\xC0-\xDF]/i, qr/[\xE9\x{100}]/, qr/[[:alpha:]]+/,
            qr/[[:alpha:]]+/u, qr/[[:^ascii:]]+/,
        ],
        'escapes and properties' => [
            qr/\w+/, qr/\w+/u, qr/\w+/a, qr/\W/, qr/\s/, qr/\s/u, qr/\d/,
            qr/\b\w/, qr/\b\w/u, qr/\X/, qr/\R/, qr/\h+/, qr/\v/,
            qr/\p{L}+/, qr/\p{Latin}/,
        ],
    );

    my $check = sub {
        my $kind = shift;
        my @diff = map { differences($_, $_) } @{ $patterns{$kind} };
        is(join("\n", @diff), '', "$kind compiled outside match the octets");
    };

    $check->('bracketed classes');
    $check->('escapes and properties');

    local $::TODO = $TODO_INTUIT;
    $check->('characters');
    $check->('dots and anchors');
}

# Patterns compiled inside from interpolated text: the text is octets
# too, so it behaves as the encoded text compiled outside.

{
    my @texts = (
        "\x{100}", "\xE9", "\xDF", "\x{9332}", "a.b", "a..b", "\x{100}+",
        "[\x{100}\x{101}]", "(.)\x{100}", "\xE9|\x{100}", "^\x{100}",
        "\\w+",
    );

    my @diff;
    for my $text (@texts) {
        my $u = $text;
        utf8::upgrade($u);
        my $e = enc($text);
        push @diff, differences(do { use bytes; qr/$u/ }, qr/$e/);
    }

    local $::TODO = $TODO_INTUIT;
    is(join("\n", @diff), '',
       'patterns compiled inside read their text as octets');
}

# Outside 'use bytes' nothing changes

{
    my $s = "a${wide}b";

    ok($s =~ /$wide/, 'a character matches itself');
    ok(!run_src(qq{ /$W/ }, $s), 'the octets do not match the character');
    ok($s =~ /^.{3}$/s, 'three characters');
    $s =~ /b/;
    is($-[0], 2, '@- counts characters');
}

done_testing();

# An object that stringifies and concatenates as the string it holds
package Cat {
    use overload
        '""' => sub { ${ $_[0] } },
        '.'  => sub {
            my ($self, $other, $swap) = @_;
            return $swap ? $other . $$self : $$self . $other;
        };
    sub new { my ($class, $v) = @_; return bless \$v, $class }
}
