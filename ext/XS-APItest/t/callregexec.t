#!perl

# test CALLREGEXEC() and pregexec()
# (currently it just checks that it handles non-\0 terminated strings;
# full tests haven't been added yet)

use warnings;
use strict;

use XS::APItest;
*callregexec = *XS::APItest::callregexec;

use Test::More tests => 85;

# Test that the regex engine can handle strings without terminating \0
# XXX This is by no means comprehensive; it doesn't test all ops, nor all
# code paths within those ops (especially not utf8).


# this sub takes a string that has an extraneous char at the end.
# First see if the string (less the last char) matches the regex;
# then see if that string (including the last char) matches when
# calling callregexec(), but with the length arg set to 1 char less than
# the length of the string.
# In theory the result should be the same for both matches, since
# they should both not 'see' the final char.

sub try {
    my ($str, $re, $exp, $desc) = @_;

    my $str1 = substr($str, 0, -1);
    ok !!$exp == !!($str1 =~ $re), "$desc str =~ qr";

    my $bytes = do { use bytes; length $str1 };
    ok  !!$exp == !!callregexec($re, 0, $bytes, 0, $str, 0),
	    "$desc callregexec";
    ok  !!$exp == !!callpregexec($re, 0, $bytes, 0, $str, 0),
	    "$desc callpregexec";
}


{
    try "\nx",         qr/\n^/m,          0, 'MBOL';
    try "ax",          qr/a$/m,           1, 'MEOL';
    try "ax",          qr/a$/s,           1, 'SEOL';
    try "abx",         qr/^(ab|X)./s,     0, 'SANY';
    try "abx",         qr/^(ab|X)./,      0, 'REG_ANY';
    try "abx",         qr/^ab(c|d|e|x)/,  0, 'TRIE/TRIEC';
    try "abx",         qr/^abx/,          0, 'EXACT';
    try "abx",         qr/^ABX/i,         0, 'EXACTF';
    try "abx",         qr/^ab\b/,         1, 'BOUND';
    try "ab-",         qr/^ab\B/,         0, 'NBOUND';
    try "aas",         qr/a[st]/,         0, 'ANYOF';
    try "aas",         qr/a[s\xDF]/i,     0, 'ANYOFV';
    try "ab1",         qr/ab\d/,          0, 'DIGIT';
    try "ab\n",        qr/ab[[:ascii:]]/, 0, 'POSIX';
    try "aP\x{307}",   qr/^a\X/,          1, 'CLUMP 1';
    try "aP\x{307}x",  qr/^a\X/,          1, 'CLUMP 2';
    try "\x{100}\r\n", qr/^\x{100}\X/,    1, 'CLUMP 3';
    try "abb",         qr/^a(b)\1/,       0, 'REF';
    try "ab\n",        qr/^.+\R/,         0, 'LNBREAK';
    try "ab\n",        qr/^.+\v/,         0, 'VERTWS';
    try "abx",         qr/^.+\V/,         1, 'NVERTWS';
    try "ab\t",        qr/^.+\h/,         0, 'HORIZWS';
    try "abx",         qr/^.+\H/,         1, 'NHORIZWS';
    try "abx",         qr/a.*x/,          0, 'CURLY';
    try "",            qr/x?/,            1, 'empty';
}

# With REXEC_UTF8_KNOWN the flags give the encoding of the string, and
# the UTF-8 flag of the scalar is ignored.
{
    my $re = qr/^\x{100}\z/;

    my $bytes = "\xC4\x80";     # U+0100 in UTF-8, without the UTF-8 flag
    my $len = length $bytes;
    ok !callregexec($re, 0, $len, 0, $bytes, 0),
        'UTF-8 bytes without the UTF-8 flag are not U+0100';
    ok callregexec($re, 0, $len, 0, $bytes, REXEC_UTF8_KNOWN | REXEC_UTF8),
        'REXEC_UTF8 matches them as UTF-8';
    {
        use bytes;
        ok !callregexec($re, 0, $len, 0, $bytes, REXEC_UTF8_KNOWN | REXEC_UTF8),
            'under use bytes REXEC_UTF8 still matches them as bytes';
    }

    my $chars = "\x{100}";
    $len = do { use bytes; length $chars };
    ok callregexec($re, 0, $len, 0, $chars, 0),
        'a string with the UTF-8 flag is U+0100';
    ok !callregexec($re, 0, $len, 0, $chars, REXEC_UTF8_KNOWN),
        'REXEC_UTF8_KNOWN without REXEC_UTF8 does not match it as UTF-8';
    ok callregexec(qr/^\xC4\x80\z/, 0, $len, 0, $chars, REXEC_UTF8_KNOWN),
        'REXEC_UTF8_KNOWN without REXEC_UTF8 matches its bytes';
}

# A strend short of the end of the scalar's string: the captures are
# taken from the string from strbeg to strend.
{
    my $re = qr/b(.*)/;
    my $s = "abcdef";
    ok callpregexec($re, 0, 4, 0, $s, 0), 'match with a short strend';
    is regcapture($re, 0), "bcd", '$& with a short strend';
    is regcapture($re, 1), "cd",  '$1 with a short strend';
    is regcapture($re, -1), "",   q{$' with a short strend};
}
