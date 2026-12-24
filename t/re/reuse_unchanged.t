#!./perl

# A run-time pattern whose text has not changed reuses its compiled
# program, and a match against a bare qr// object reuses the op's copy of
# it.  Both take shortcuts for the plain cases; these check that the
# shortcuts still see every change that matters.  t/re/recompile.t counts
# compilations, but it does so through regex debugging, which turns the
# shortcuts off.

BEGIN {
    chdir 't' if -d 't';
    require './test.pl';
    set_up_inc('../lib');
}

use strict;
use warnings;

# The same bytes, read as characters or as UTF-8, are different patterns
{
    my $wide  = "\x{100}";
    my $bytes = $wide;
    utf8::encode($bytes);

    my @got;
    for my $pat ($wide, $wide, $bytes, $bytes, $wide) {
        push @got, join ",", map { /^$pat\z/ ? 1 : 0 } $wide, $bytes;
    }
    is("@got", "1,0 1,0 0,1 0,1 1,0",
       "a pattern switching between characters and their UTF-8 bytes");
}

# Parts of mixed UTF-8ness are upgraded before they are compared
{
    my $latin = chr utf8::unicode_to_native(0xE9);
    my $wide  = "\x{100}";
    my $latin_utf8 = $latin;
    utf8::upgrade($latin_utf8);

    my @got;
    for my $part ($latin, $latin, $latin_utf8, $latin) {
        push @got, ($latin . $wide) =~ /^$part$wide\z/ ? 1 : 0;
    }
    is("@got", "1 1 1 1", "mixed byte and UTF-8 parts");

    # A byte part whose bytes are another part's UTF-8 encoding gives the
    # same raw bytes but a different pattern once it is upgraded
    my $encoded = $latin;
    utf8::encode($encoded);

    @got = ();
    for my $part ($latin_utf8, $encoded, $latin_utf8, $encoded) {
        push @got, join ",", map { /^$part$wide\z/ ? 1 : 0 }
                                 $latin . $wide, $encoded . $wide;
    }
    is("@got", "1,0 0,1 1,0 0,1",
       "a byte part matching the UTF-8 bytes of the previous part");
}

# A qr// object's flags are part of the text it interpolates
{
    my @got;
    for my $qr (qr/a/, qr/a/i, qr/a/, qr/a/i) {
        push @got, "A" =~ /^$qr\z/ ? 1 : 0;
    }
    is("@got", "0 1 0 1", "interpolated qr// objects with different flags");
}

# Get-magic runs on every match, and its value is used
{
    package Counter {
        sub TIESCALAR { my $n = 0; bless \$n }
        sub FETCH     { my $self = shift; $$self++ % 2 ? "b" : "a" }
    }
    tie my $tied, "Counter";

    my @got;
    push @got, "a" =~ /^$tied\z/ ? 1 : 0 for 1 .. 4;
    is("@got", "1 0 1 0", "a tied variable is fetched for every match");
}

# Overloaded stringification is called for every match
{
    package Flipper {
        use overload '""' => sub { $_[0]{n}++ % 2 ? "b" : "a" };
    }
    my $obj = bless { n => 0 }, "Flipper";

    my @got;
    push @got, "a" =~ /^$obj\z/ ? 1 : 0 for 1 .. 4;
    is("@got", "1 0 1 0", "an overloaded object is stringified for every match");
}

# Numbers, and a variable that changes between string and number
{
    my @got;
    for my $val (12, 12, "12", 13, "13") {
        push @got, "12" =~ /^$val\z/ ? 1 : 0;
    }
    is("@got", "1 1 1 0 0", "numeric and string values");
}

# The same text split differently between the parts
{
    my @got;
    for my $split (["ab", "c"], ["a", "bc"], ["", "abc"], ["abc", ""]) {
        my ($x, $y) = @$split;
        push @got, "abc" =~ /^$x$y\z/ ? 1 : 0;
    }
    is("@got", "1 1 1 1", "the same text split differently");
}

# Captures and the empty pattern behave as when the pattern is recompiled
{
    my $x = "(b)";
    my @got;
    for my $subject ("abc", "xbz") {
        push @got, $subject =~ /$x/ ? $1 : "none";
    }
    is("@got", "b b", "captures from a reused pattern");

    my $empty = "";
    "abc" =~ /c/;
    ok("xcx" =~ /$empty/, "an empty pattern still means the last pattern");
    ok("xcx" =~ /$empty/, "... and still does when reused");
}

# Matching a bare qr// object reuses the op's copy of the regexp when the
# object shares its compiled program and code-block closure
{
    my @got;
    for my $qr (qr/a/, qr/b/, qr/b/, qr/a/) {
        push @got, join ",", map { $_ =~ $qr ? 1 : 0 } "a", "b";
    }
    is("@got", "1,0 0,1 0,1 1,0", "bare qr// objects of different patterns");

    my @qrs = map { qr/(\w)(\d)?/ } 1 .. 3;
    @got = ();
    for my $i (0 .. $#qrs) {
        my $subject = ("x1", "y", "z3")[$i];
        push @got, $subject =~ $qrs[$i]
                       ? join(":", $1, $2 // "undef") : "none";
    }
    is("@got", "x:1 y:undef z:3", "captures from qr// objects sharing a program");

    my @closures;
    for my $n (1, 2) {
        push @closures, qr/a(?{ $n })/;
    }
    @got = ();
    for my $qr (@closures, @closures) {
        "a" =~ $qr;
        push @got, $^R;
    }
    is("@got", "1 2 1 2", "qr// closures sharing a program keep their own code");

    my @changing;
    for my $text ("a", "b") {
        push @changing, qr/$text/;
    }
    @got = ();
    for my $qr (@changing, @changing) {
        push @got, "a" =~ $qr ? 1 : 0;
    }
    is("@got", "1 0 1 0", "qr// objects from one op compiled twice");
}

# The target's get-magic is called for every match, and only once
{
    package TargetCounter {
        sub TIESCALAR { my $count = 0; bless \$count }
        sub FETCH { my $self = shift; "v" . ++$$self }
    }

    my $qr = qr/(\w+)/;
    my @got;

    tie my $lexical, "TargetCounter";
    for (1 .. 3) {
        push @got, $1 if $lexical =~ $qr;
    }
    is("@got", "v1 v2 v3", "a tied lexical matched against a bare qr//");

    @got = ();
    my %hash;
    tie $hash{key}, "TargetCounter";
    for (1 .. 3) {
        push @got, $1 if $hash{key} =~ $qr;
    }
    is("@got", "v1 v2 v3", "... and a tied hash element");

    @got = ();
    tie our $global, "TargetCounter";
    for (1 .. 3) {
        for ($global) {
            push @got, $1 if /$qr/;
        }
    }
    is("@got", "v1 v2 v3", "... and \$_ aliased to a tied variable");

    @got = ();
    for my $string (qw(x1 y2 z3)) {
        $string =~ /(\w\d)/;
        push @got, $1 =~ $qr ? $1 : "none";
    }
    is("@got", "x1 y2 z3", "... and a capture variable");

    @got = ();
    for my $string ("a-1", "b-2", "c-3") {
        $string =~ /-/;
        push @got, $' =~ $qr ? $1 : "none";
    }
    is("@got", "1 2 3", "... and the text after a match");

    # A plain target between magical ones can still reuse the copy
    @got = ();
    for my $target ("plain", $lexical, "again") {
        push @got, $target =~ $qr ? $1 : "none";
    }
    is("@got", "plain v4 again", "... and a mixture of targets");
}

# Parts with the same text may be different closures
{
    my @closure = map { my $n = $_; qr/a(?{ $n })/ } 1 .. 3;

    my @got;
    for my $qr (@closure) {
        push @got, $^R if "xa" =~ /x$qr/;
    }
    is("@got", "1 2 3", "an embedded qr// with a code block");

    @got = ();
    for my $qr (@closure) {
        push @got, $^R if "xa" =~ /x$$qr/;
    }
    is("@got", "1 2 3", "... and a dereferenced one");

    @got = ();
    for my $qr (@closure) {
        my $copy = $$qr;
        push @got, $^R if "xa" =~ /x$copy/;
    }
    is("@got", "1 2 3", "... and a copy of a dereferenced one");
}

done_testing();
