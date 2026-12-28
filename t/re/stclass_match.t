#!./perl
use v5.44;
no feature 'unicode_strings';

$| = 1;

BEGIN {
    chdir 't' if -d 't';
    require './test.pl';
    set_up_inc('../lib');
    skip_all_if_miniperl("no dynamic loading on miniperl, no re::optimization");
}

use re ();

my $o = re::optimization(qr/[ab]/);
ok($o->{stclass_match}, "stclass_match: enabled by default");

# Test that only single regnode patterns are eligible
foreach my ($pat, $thing) (
    # "more than one regnode" should cover most ineligible patterns, but
    # a few examples are still explicitly tested below just in case...
    '\S+[ab]',       "more than one regnode",
    '(?l)\w',        "locale classes",
    '(?{1})',        "eval",
    '(*{1})',        "optimistic eval",
    '(??{1})',       "logical eval",
    '(**{1})',       "optimistic logical eval",
    '([ab])',        "capture groups",
    '[ab]+',         "quantifiers",
    '\b[ab]',        "boundary assertions",
    '\A[ab]',        "anchors", # also \G, \z, etc.
    '[ab](?=c)',     "lookahead",
    '(?<=c)[ab]',    "lookbehind",
    '(?(R)[ab]|)',   "cond exprs",
    '(?>[ab])',      "subexpressions",
    '(*sr:[ab])',    "script runs",
    '(*ACCEPT)',     "bare verbs",
    '[ab](*ACCEPT)', "regnode with verb",
) {
    use re 'eval';
    $o = re::optimization(qr/$pat/);
    ok($o && ! $o->{stclass_match}, "stclass_match: no $thing");
}

$o = re::optimization(qr/(?#huh)[ab]/);
ok($o->{stclass_match}, "stclass_match: comments are fine");

# To allow legible __END__ strings without doubling up on backslashes,
# escaped characters are decoded by this function.
# Permitted escapes are: \x{HEX}, \N{U+HEX}, \r, \n, \t.
sub decode_string {
    my $str = $_[0];
    die "unsupported escape in '$str'\n"
        if $str =~ /\\(?!x\{[0-9A-Fa-f]+\}|N\{U\+[0-9A-Fa-f]+\}|[rnt])/;
    $str =~ s{\\(?:x\{([0-9A-Fa-f]+)\}|N\{U\+([0-9A-Fa-f]+)\}|([rnt]))}
           { defined $1 ? chr(hex $1)
           : defined $2 ? chr(utf8::unicode_to_native(hex $2))
           :              { r => "\r", n => "\n", t => "\t" }->{$3} }ge;
    return $str;
}

# The following tests verify that PREGf_STCLASS_MATCH is set for all the
# expected simple, single-node compiled patterns and that they execute
# correctly. (Such that the end user in Perl cannot tell that a shortcut
# has been taken rather than full executing the compiled program.)
#
# The tab-separated test format is:
#    - pattern
#    - string to test against
#    - encoding (native or utf8)
#    - minlen
#    - offset pairs, hyphen-separated offsets, with comma separated pairs
#    - //g start position (or '-' for 0)
#    - stclass (syntax matching t/re/opt.t)
#    - comment (optional)

while (<DATA>) {
    chomp;
    next if (m{^\s*(?:#|\z)}); # skip blank/comment lines
    my($pat, $str, $encoding, $minlen, $offsets, $pos, $stclass, $comment) = split /\t/;

    die "line $.: doesn't have enough fields\n"
        unless ($stclass);
    die "line $.: unknown encoding\n" unless ($encoding =~ /^(?:native|utf8)$/);
    die "line $.: unrecognized minlen\n" unless ($minlen =~ /^\d+$/);
    die "line $.: unrecognized offsets\n" unless ($offsets =~ /^(?:-|\d+-\d+(?:,\d+-\d+)*)$/);
    $pos = ($pos eq '-') ? 0 : $pos;
    die "line $.: unrecognized pos\n" unless ($pos =~ /^\d+$/);

    my @offsets = split /,/, $offsets;

    $comment = (defined $comment && length $comment)
        ? "$pat ($comment):"
        : "$pat:";

    my $o = re::optimization(eval "qr{$pat}");
    ok($o->{stclass_match}, "$comment using stclass_match");
    my $unexpected = ($o->{anchored}        || $o->{floating})       ||
                      $o->{'anchored utf8'} || $o->{'floating utf8'} ||
                     ($o->{minlen} != $minlen);
    ok(!$unexpected, "$comment   has no anchors, correct minlen");
    if ($::IS_EBCDIC && $stclass =~ /^\^?N?(?:ANYOF|EXACTb)/) {
        like($o->{stclass}, qr/^N?(?:ANYOF|EXACTb)/,
            "$comment   is an ANYOF-type stclass");
    } elsif ($stclass =~ /\^/) {
        like($o->{stclass}, qr/$stclass/, "$comment   is $stclass as expected");
    } else {
        is($o->{stclass}, $stclass, "$comment   is $stclass as expected");
    }

    $str = decode_string($str);
    if ($encoding eq 'utf8') {
        utf8::upgrade($str);
    } elsif (!utf8::downgrade($str, 1)) {
        die "line $.: string cannot be downgraded\n";
    }
    pos $str = $pos;
    foreach my $pair (@offsets) {
        my $res = $str =~ /$pat/g;
        if ($pair ne '-') { # pattern should match on $str
            ok($res, "$comment matched successfully");
            is("$-[0]-$+[0]", $pair, "$comment   with offsets $pair matching $-[0]-$+[0]");
            is(pos $str, $+[0], "$comment   and pos set to $+[0]");
            ok( $& eq substr($str, $-[0], $+[0] - $-[0]) &&
                $` eq substr($str, 0, $-[0]) &&
                $' eq substr($str, $+[0]),
                "$comment   \$`, \$&, and \$' are correct");
        } else {
            ok(!$res, "$comment correctly failed to match");
        }
    }
    ok($offsets eq '-' || $str !~ /$pat/g, "$comment   no further match")
}

# AHO-CORASICK start classes should only be eligible if they can find the
# same match that the full TRIE match would.
foreach my $trie ('abc|ab|xy', 'ab|abc|xy', '(?i:foo|bar)', '(?iaa:foo|bar)'
) {
    $o = re::optimization(eval "qr/$trie/");
    like($o->{stclass}, qr/AHOCORASICK/, "$trie has AHO-CORASICK stclass");
    ok(!$o->{stclass_match}, "$trie - but ineligible for stclass_match");
}

# Test UTF8CACHE invalidation
foreach my ($pat, $str) (
    '[ac]' => 'c', '\R' => "\r\n", '(?iu)ss' => "\N{U+DF}",
    'fooA|barB' => 'barB'
) {
    foreach my $cache (1, -1) {
        local ${^UTF8CACHE} = $cache;
        my @got;
        for my $i (3, 1) {
            my $str2 = ("\x{100}" x $i).$str;
            push @got, $str2 =~ /$pat/ ? "$-[0]-$+[0]" : "-";
        }
        is("@got", join(" ", map { "$_-" . ($_ + length $str) } 3, 1),
            "$pat: UTF8CACHE correctly cleared");
    }
}

# Light-touch testing of subst and split behaviour
foreach my ($pat, $str, $pieces) (
    '[ac]', "\x{100}_abc_", ["\x{100}_", "b", "_"],
    '\R',   "a\r\nb\rc\nd", ["a", "b", "c", "d"],
    '(?iu)ss', "a\N{U+DF}bSSc", ["a", "b", "c"],
    'fooA|barB', "xfooAybarB\x{100}z", ["x", "y", "\x{100}z"]
) {
    my $expect1 = join 't', $pieces->@*;
    my $expect2 = join 'p', $pieces->@*;
    my $got;
    ($got = $str) =~ s/$pat/t/g;
    is($got, $expect1, "$pat: correctly substituted");
    ($got = $str) =~ s/$pat/$&/g;
    is($got, $str, "$pat: \$& correctly substituted");
    is((join 'p', split /$pat/, $str, -1), $expect2, "$pat: correctly split");
}

# Light-touch confirmation that a failed match using the last successful regex
# does not clobber $&, @-, and @+ from that earlier match.
foreach my ($pat, $match, $nomatch, $want) (
    '[ac]', 'xa', 'yy', 'a:1:2',
    '\R',   "x\r\n", 'yy', "\r\n:1:3",
    'fooA|barB', "\x{100}barB", "\x{100}barC", "barB:1:5"
) {
    my @got;
    foreach my $str ($match, $nomatch) {
        push @got, ($str =~ /$pat/ ? "match" : "nomatch").":$&:$-[0]:$+[0]";
    }
    is("@got", "match:$want nomatch:$want", "$pat: preserves \$&, \@-, \@+");
}

done_testing();

__END__
# Single character ANYOF* and derivatives
[ac]	\x{100}c\x{101}\x{102}a\x{103}	utf8	1	1-2,4-5	-	ANYOFM[ac]
[ac]	\x{100}ca	utf8	1	1-2,2-3	-	ANYOFM[ac]
[ac]	caca	native	1	0-1,1-2,2-3,3-4	-	ANYOFM[ac]
[ac]	none	native	1	-	-	ANYOFM[ac]
[ac]	none	utf8	1	-	-	ANYOFM[ac]
[\x{100}\x{200}]	a\x{100}b\x{200}	utf8	1	1-2,3-4	-	^ANYOFHr\[0100 0200\]	the lead bytes printed differ in UTF-EBCDIC
[^x]	xxy	native	1	2-3	-	NEXACTb[x]
[^x]	x\x{100}x	utf8	1	1-2	-	NEXACTb[x]
[^x]	xxx	native	1	-	-	NEXACTb[x]
[^x]	xxx	utf8	1	-	-	NEXACTb[x]
\p{Greek}	abc\x{3B1}d	utf8	1	3-4	-	^ANYOF\[	the full list changes with the Unicode version
\p{Greek}	\x{3B2}\x{3B3}	utf8	1	0-1,1-2	-	^ANYOF\[
[^\x00-\xff]	ab\x{100}c\x{10400}d	utf8	1	2-3,4-5	-	^ANYOFH\[0100-INFTY\]	ANYOFH
[^\x00-\xff]	\x{FFFD}	utf8	1	0-1	-	^ANYOFH\[0100-INFTY\]
[^\x00-\xff]	abc	native	1	-	-	^ANYOFH\[0100-INFTY\]
[^\x00-\xff]	abc	utf8	1	-	-	^ANYOFH\[0100-INFTY\]
[\x{1000}\x{1100}]	a\x{1000}\x{1001}\x{1100}	utf8	1	1-2,3-4	-	^ANYOFHb\[1000 1100\]	ANYOFHb
[\x{1000}\x{1100}]	\x{1001}\x{10FF}	utf8	1	-	-	^ANYOFHb\[1000 1100\]	same lead byte, not in the class
[\x{1000}\x{1100}]	abc	native	1	-	-	^ANYOFHb\[1000 1100\]
[\x{3000}\x{3002}]	a\x{3000}b\x{3001}\x{3002}	utf8	1	1-2,4-5	-	^ANYOFHs\[3000 3002\]	ANYOFHs
[\x{3000}\x{3002}]	\x{3001}	utf8	1	-	-	^ANYOFHs\[3000 3002\]
[\x{100}\x{102}]	\x{101}\x{100}x\x{102}	utf8	1	1-2,3-4	-	ANYOFHbbm[0100 0102]	ANYOFHbbm
[\x{100}\x{102}]	\x{101}\x{103}	utf8	1	-	-	ANYOFHbbm[0100 0102]
[ab]	xaby	native	1	1-2,2-3	-	ANYOFR[ab]	ANYOFR
[ab]	\x{100}b	utf8	1	1-2	-	ANYOFR[ab]
[ab]	cde	native	1	-	-	ANYOFR[ab]
[\x{100}-\x{11F}]	a\x{100}\x{11F}\x{120}	utf8	1	1-2,2-3	-	^ANYOFRb\[0100-011F\]	ANYOFRb: one lead byte in UTF-8 and in UTF-EBCDIC
[\x{100}-\x{11F}]	\x{120}\N{U+FF}	utf8	1	-	-	^ANYOFRb\[0100-011F\]
[^ac]	acb	native	1	2-3	-	NANYOFM[ac]	NANYOFM
[^ac]	ca\x{100}	utf8	1	2-3	-	NANYOFM[ac]
[^ac]	caca	native	1	-	-	NANYOFM[ac]
[\s!]	a\N{U+A0}!b	native	1	2-3	-	^ANYOFD\[	ANYOFD; /d rules: NBSP is \s only in UTF-8
[\s!]	a\N{U+A0}!b	utf8	1	1-2,2-3	-	^ANYOFD\[
[\s!]	x\x{3000} y	utf8	1	1-2,2-3	-	^ANYOFD\[
[\s!]	a\tb	native	1	1-2	-	^ANYOFD\[
# Single character POSIX* and derivatives
\d	ab1c22	native	1	2-3,4-5,5-6	-	POSIXU[\d]
\d	\x{100}\x{663}5	utf8	1	1-2,2-3	-	POSIXU[\d]
\w	a\N{U+E9}	native	1	0-1	-	POSIXD[\w]	/d rules: \xE9 is not a word character
\w	a\N{U+E9}	utf8	1	0-1,1-2	-	POSIXD[\w]
\w	\x{100} b	utf8	1	0-1,2-3	-	POSIXD[\w]
\v	a\x{0B}b\N{U+85}	native	1	1-2,3-4	-	POSIXU[\v]
\v	a\x{0B}b\N{U+85}	utf8	1	1-2,3-4	-	POSIXU[\v]
\v	\x{2028}x\n	utf8	1	0-1,2-3	-	POSIXU[\v]
(?a)\w	a\N{U+E9}	native	1	0-1	-	POSIXA[\w]	/a: \N{U+E9} is not a word character
(?a)\w	a\N{U+E9}	utf8	1	0-1	-	POSIXA[\w]
(?a)\w	\x{100}1	utf8	1	1-2	-	POSIXA[\w]
(?a)\W	ab\N{U+E9}c	native	1	2-3	-	NPOSIXA[\w]
(?a)\W	ab\N{U+E9}c	utf8	1	2-3	-	NPOSIXA[\w]
(?a)\W	a\x{100}b	utf8	1	1-2	-	NPOSIXA[\w]
\W	ab\N{U+E9}c	native	1	2-3	-	NPOSIXD[\w]	/d rules: \N{U+E9} is a word character only in UTF-8
\W	ab\N{U+E9}c	utf8	1	-	-	NPOSIXD[\w]
\W	a!b	utf8	1	1-2	-	NPOSIXD[\w]
\D	1a2\x{663}b	utf8	1	1-2,4-5	-	NPOSIXU[\d]
\D	1\N{U+E9}2	native	1	1-2	-	NPOSIXU[\d]
\D	1	native	1	-	-	NPOSIXU[\d]
# LNBREAK
\R	a\r\nb\rc\nd\x{0B}e\N{U+85}f	native	1	1-3,4-5,6-7,8-9,10-11	-	LNBREAK
\R	a\r\nb\rc\nd\x{0B}e\N{U+85}f\x{2028}	utf8	1	1-3,4-5,6-7,8-9,10-11,12-13	-	LNBREAK
\R	x\r\n	utf8	1	1-3	-	LNBREAK
\R	x\r	native	1	1-2	-	LNBREAK	\r at the end of the subject
\R	\x{2028}\r\n\N{U+85}	utf8	1	0-1,1-3,3-4	-	LNBREAK
\R	\r\n	native	1	1-2	1	LNBREAK	from between \r and \n
\R	\x{100}\r\n	utf8	1	2-3	2	LNBREAK	LNBREAK after wide char
#Folded matches, lengths may vary
(?iu)ss	sS\x{1E9E}	utf8	1	0-2,2-3	-	EXACTFUP <ss>
(?iu)ss	\N{U+DF}xSSy\N{U+DF}	native	1	0-1,2-4,5-6	-	EXACTFUP <ss>
(?iu)ss	\N{U+DF}xSSy\N{U+DF}	utf8	1	0-1,2-4,5-6	-	EXACTFUP <ss>
(?iu)\N{U+DF}	x\x{1E9E}y	utf8	1	1-2	-	EXACTFUP <ss>
(?iu)\N{U+DF}	xSsy\N{U+DF}	native	1	1-3,4-5	-	EXACTFUP <ss>
(?iu)\N{U+DF}	xSsy\N{U+DF}	utf8	1	1-3,4-5	-	EXACTFUP <ss>
(?iu)\x{FB06}	aSTb	native	1	1-3	-	EXACTFU <st>
(?iu)\x{FB06}	aSTb	utf8	1	1-3	-	EXACTFU <st>
(?iu)st	a\x{FB06}bST	utf8	1	1-2,3-5	-	EXACTFU <st>
(?iu)st	\x{FB05}	utf8	1	0-1	-	EXACTFU <st>
(?iu)k	a\x{212A}bK	utf8	1	1-2,3-4	-	EXACTFU <k>
(?i)ss	x\N{U+DF}	native	1	-	-	EXACTF <ss>	/d rules: ss matches \xDF only in UTF-8
(?i)ss	x\N{U+DF}ySS	native	1	3-5	-	EXACTF <ss>
(?i)ss	x\N{U+DF}ySS	utf8	1	1-2,3-5	-	EXACTF <ss>
(?i)abc	abcABC	native	3	0-3,3-6	-	EXACTFU <abc>
(?i)abc	abcABC	utf8	3	0-3,3-6	-	EXACTFU <abc>
(?i)abc	\x{100}xAbCy	utf8	3	2-5	-	EXACTFU <abc>
(?iaa)st	aST\x{FB06}st	utf8	2	1-3,4-6	-	EXACTFAA <st>	/aa: no ASCII/non-ASCII folds
(?iaa)st	\x{17F}t	utf8	2	-	-	EXACTFAA <st>
(?iaa)st	sT	native	2	0-2	-	EXACTFAA <st>
(?iaa)\N{U+DF}	ss\N{U+DF}	native	1	2-3	-	^EXACTFAA_NO_TRIE <
(?iaa)\N{U+DF}	ss\N{U+DF}	utf8	1	2-3	-	^EXACTFAA_NO_TRIE <
(?iaa)\N{U+DF}	x\x{1E9E}	utf8	1	1-2	-	^EXACTFAA_NO_TRIE <
(?iaa)\N{U+DF}	SS	native	1	-	-	^EXACTFAA_NO_TRIE <
(?i)\x{100}	a\x{101}\x{100}	utf8	1	1-2,2-3	-	EXACTFU_REQ8 <\x{101}>	can only match UTF-8
(?i)\x{100}	abc	native	1	-	-	EXACTFU_REQ8 <\x{101}>
# AHO-CORASICK - which needs to capture the correct end position for the match
fooA|barB	AAAAAAAAAbarB	utf8	4	9-13	-	AHOCORASICK-EXACT	AC-EXACT, utf8
fooA|barB	barB	native	4	0-4	-	AHOCORASICK-EXACT	AC-EXACT, native
fooA|barB	barB	utf8	4	0-4	-	AHOCORASICK-EXACT
fooA|barB	\x{100}\x{100}\x{100}\x{100}\x{100}barB	utf8	4	5-9	-	AHOCORASICK-EXACT	wide prefix
fooA|barB	xxfooAyybarB	utf8	4	2-6,8-12	-	AHOCORASICK-EXACT
fooA|barB	ABABABABABABABABABABABABABABABABbarB	native	4	32-36	-	AHOCORASICK-EXACT	after a repeated run
fooA|barB	ABABABABABABABABABABABABABABABABbarB	utf8	4	32-36	-	AHOCORASICK-EXACT
fooA|barB	nothing	native	4	-	-	AHOCORASICK-EXACT
fooA|barB	nothing	utf8	4	-	-	AHOCORASICK-EXACT
bcd|abcdef	xabcdef	native	3	1-7	-	AHOCORASICK-EXACT	a word that starts earlier ends later
bcd|abcdef	xabcdef	utf8	3	1-7	-	AHOCORASICK-EXACT
bcd|abcdef	abcdeabcdef	native	3	1-4,5-11	-	AHOCORASICK-EXACT
bcd|abcdef	\x{100}\x{100}abcdeabcdef	utf8	3	3-6,7-13	-	AHOCORASICK-EXACT
bcd|abcdef	bcbcd	utf8	3	2-5	-	AHOCORASICK-EXACT
bcd|abcdeX	xabcdef	native	3	2-5	-	AHOCORASICK-EXACT
bcd|abcdeX	xabcdef	utf8	3	2-5	-	AHOCORASICK-EXACT
\x{100}\x{101}|\x{102}	a\x{100}\x{101}\x{102}\x{102}	utf8	1	1-3,3-4,4-5	-	AHOCORASICK-EXACT
caf\xB6|na\xB6ve	Un caf\x{B6} na\x{B6}ve	native	4	3-7,8-13	-	AHOCORASICK-EXACT	\xB6 has the same code in Latin-1, CP1047 and CP037
caf\xB6|na\xB6ve	Un caf\x{B6} na\x{B6}ve	utf8	4	3-7,8-13	-	AHOCORASICK-EXACT
