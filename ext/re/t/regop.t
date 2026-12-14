#!./perl

BEGIN {
    require Config;
    if (($Config::Config{'extensions'} !~ /\bre\b/) ){
        print "1..0 # Skip -- Perl configured without re module\n";
        exit 0;
    }
}

use strict;
BEGIN { require "../../t/test.pl"; }
our $NUM_SECTS;
chomp(my @strs= grep { !/^\s*\#/ } <DATA>);
my $out = runperl(progfile => "t/regop.pl", stderr => 1 );
# VMS currently embeds linefeeds in the output.
$out =~ s/\cJ//g if $^O eq 'VMS';
my @tests = grep { /\S/ } split /(?=Compiling REx)/, $out;
# on debug builds we get an EXECUTING... message in there at the top
shift @tests
    if $tests[0] =~ /EXECUTING.../;

plan( @tests + 7 + ( @strs - grep { !$_ or /^---/ } @strs ));

is( scalar @tests, $NUM_SECTS,
    "Expecting output for $NUM_SECTS patterns, got ". scalar(@tests) );
ok( defined $out, 'regop.pl returned something defined' );

$out ||= "";
my $test= 1;
foreach my $testout ( @tests ) {
    my ( $pattern )= $testout=~/Compiling REx "([^"]+)"/;
    ok( $pattern, "Pattern for test " . ($test++) );
    my $diaged;
    while (@strs) {
        local $_= shift @strs;
        last if !$_
            or /^---/;
        next if /^\s*#/;
        s/^\s+//;
        s/\s+$//;
        local $::TODO = $1 if s/^TODO:\s*(.*?)\s*:\s*//;
        my $absent = s/^!\s*//;
        my $found = $testout=~/\Q$_\E/;
        ok( $absent ? !$found : $found,
            ($absent ? "no " : "") . "$_: /$pattern/" )
            or do {
                !$diaged++ and diag("PATTERN: /$pattern/\n\n"
                    . ($absent ? "NOT EXPECTED:" : "EXPECTED:") . "\n$_\n\n"
                    . "WITHIN GOT:\n$testout");
            };
    }
}

{
    my $trace_for = sub {
        my ($pattern) = @_;
        my $prog = <<'PROG';
use re qw(debug);
my $s = qq(    foo\n) x 3 . qq(    foo long_string\n    bar long_string\n);
print qq(matched at $-[0]\n) if $s =~ PATTERN;
PROG
        $prog =~ s/PATTERN/$pattern/;
        return scalar runperl(prog => $prog, stderr => 1);
    };

    for my $pattern (q{/^[ \t]*bar\s+long_string/m}, q{/.*bar\s+long_string/}) {
        my $trace = $trace_for->($pattern);
        like($trace, qr/matched at 44/,
             "$pattern matches after the first floating substring");
        is(scalar(() = $trace =~ /Found floating substr "long_string"/g), 2,
           "$pattern finds each occurrence of the floating substring once");
    }

    my $trace = $trace_for->(q{/^(?{})[ \t]*bar\s+long_string/m});
    cmp_ok(scalar(() = $trace =~ /Found floating substr "long_string" at offset 32/g),
           '>', 1, 'search again when the pattern contains embedded code');
}

# The format below is simple. Each line is an exact
# string that must be found in the output.
# Lines starting the # are comments.
# Lines starting with --- are separators indicating
# that the tests for this result set are finished.
# A line starting with ! must not be found in the output.
# A line starting with "TODO: reason:" is checked as a TODO test.  The
# reason ends at its first colon, so it cannot contain one.
# If you add a test make sure you update $NUM_SECTS
# the commented output is just for legacy/debugging purposes
BEGIN{ $NUM_SECTS= 27 }

__END__
#Compiling REx "X(A|[B]Q||C|D)Y"
#size 34
#first at 1
#   1: EXACT <X>(3)
#   3: OPEN1(5)
#   5:   TRIE-EXACT(21)
#        [Words:5 Chars:5 Unique:5 States:6 Start-Class:A-D]
#          <A>
#          <BQ>
#          <>
#          <C>
#          <D>
#  21: CLOSE1(23)
#  23: EXACT <Y>(25)
#  25: END(0)
#anchored "X" at 0 floating "Y" at 1..3 (checking floating) minlen 2
#Guessing start of match, REx "X(A|[B]Q||C|D)Y" against "XY"...
#Found floating substr "Y" at offset 1...
#Found anchored substr "X" at offset 0...
#Guessed: match at offset 0
#Matching REx "X(A|[B]Q||C|D)Y" against "XY"
#  Setting an EVAL scope, savestack=140
#   0 <> <XY>              |  1:  EXACT <X>
#   1 <X> <Y>              |  3:  OPEN1
#   1 <X> <Y>              |  5:  TRIE-EXACT
#                                 matched empty string...
#   1 <X> <Y>              | 21:  CLOSE1
#   1 <X> <Y>              | 23:  EXACT <Y>
#   2 <XY> <>              | 25:  END
#Match successful!
#%MATCHED%
#Freeing REx: "X(A|[B]Q||C|D)Y"
Compiling REx "X(A|[B]Q||C|D)Y"
TRIE-EXACT
<BQ>
Match successful!
Found floating substr "Y" at offset 1 (rx_origin now 0)...
Found anchored substr "X" at offset 0 (rx_origin now 0)...
Successfully guessed: match at offset 0
checking floating
minlen 2
S:1/6   
W:5
L:0/2
C:5
%MATCHED%
---
#Compiling REx "[f][o][o][b][a][r]"
#size 67
#first at 1
#   1: EXACT <foobar>(13)
#  13: END(0)
#anchored "foobar" at 0 (checking anchored isall) minlen 6
#Guessing start of match, REx "[f][o][o][b][a][r]" against "foobar"...
#Found anchored substr "foobar" at offset 0...
#Guessed: match at offset 0
#Freeing REx: "[f][o][o][b][a][r]"
foobar
checking anchored isall
minlen 6
anchored "foobar" at 0
Successfully guessed: match at offset 0
Compiling REx "[f][o][o][b][a][r]"
Freeing REx: "[f][o][o][b][a][r]"
%MATCHED%
---
#Compiling REx ".[XY]."
#size 14
#first at 1
#   1: REG_ANY(2)
#   2: ANYOF[XY](13)
#  13: REG_ANY(14)
#  14: END(0)
#minlen 3
#%FAILED%
#Freeing REx: ".[XY]."
%FAILED%
minlen 3
---
# Compiling REx "(?:ABCP|ABCG|ABCE|ABCB|ABCA|ABCD)"
#     TRIE(NATIVE): W:6 C:24 Uq:7 Min:4 Max:4
#       Char : Match Base  Ofs     A   B   C   P   G   E   D
#       State|---------------------------------------------------
#       #   1|       @   7 + 0[    2   .   .   .   .   .   .]
#       #   2|       @   7 + 1[    .   3   .   .   .   .   .]
#       #   3|       @   7 + 2[    .   .   4   .   .   .   .]
#       #   4|       @   A + 0[    9   8   0   5   6   7   A]
#       #   5| W   1 @   0 
#       #   6| W   2 @   0 
#       #   7| W   3 @   0 
#       #   8| W   4 @   0 
#       #   9| W   5 @   0 
#       #   A| W   6 @   0 
#     word_info N:(prev,char)= 1:(0,1) 2:(0,1) 3:(0,1) 4:(0,1) 5:(0,1) 6:(0,1)
# Final program:
#    1: EXACT <ABC> (3)
#    3: TRIE-EXACT<S:4/10 W:6 L:1/1 C:24>[A-EGP] (20)
#       <P> 
#       <G> 
#       <E> 
#       <B> 
#       <A> 
#       <D> 
#   20: END (0)
# anchored "ABC" at 0 (checking anchored) minlen 4 
# Guessing start of match in sv for REx "(?:ABCP|ABCG|ABCE|ABCB|ABCA|ABCD)" against "ABCD"
# Found anchored substr "ABC" at offset 0...
# Guessed: match at offset 0
# Matching REx "(?:ABCP|ABCG|ABCE|ABCB|ABCA|ABCD)" against "ABCD"
#    0 <> <ABCD>               |  1:EXACT <ABC>(3)
#    3 <ABC> <D>               |  3:TRIE-EXACT<S:4/10 W:6 L:1/1 C:24>[A-EGP](20)
#    3 <ABC> <D>               |    State:    4 Accepted:    0 Charid:  7 CP:  44 After State:    a
#    4 <ABCD> <>               |    State:    a Accepted:    1 Charid:  7 CP:   0 After State:    0
#                                   got 1 possible matches
#                                   TRIE matched word #6, continuing
#    4 <ABCD> <>               | 20:  END(0)
# Match successful!
# %MATCHED%
# Freeing REx: "(?:ABCP|ABCG|ABCE|ABCB|ABCA|ABCD)"
%MATCHED%
EXACT <ABC>
TRIE-EXACT
S:4/10
W:6
L:1/1
C:24
minlen 4
(checking anchored)
anchored "ABC" at 0
---
#Compiling REx "(\.COM|\.EXE|\.BAT|\.CMD|\.VBS|\.VBE|\.JS|\.JSE|\.WSF|\.WSH|\.pyo|\.pyc|\.pyw|\.py)$"
#size 48 nodes first at 3
#first at 3
#rarest char
# at 0
#   1: OPEN1(3)
#   3:   EXACTF <.>(5)
#   5:   TRIE-EXACTF(45)
#        [Start:2 Words:14 Chars:54 Unique:18 States:29 Minlen:2 Maxlen:3 Start-Class:BCEJPVWbcejpvw]
#          <.COM>
#          ...  yada yada ... (dmq)
#          <.py>
#  45: CLOSE1(47)
#  47: EOL(48)
#  48: END(0)
#floating ""$ at 3..4 (checking floating) stclass "EXACTF <.>" minlen 3
#Guessing start of match, REx "(\.COM|\.EXE|\.BAT|\.CMD|\.VBS|\.VBE|\.JS|\.JSE|\.WSF|\.WSH|..." against "D:dev/perl/ver/28321_/perl.exe"...
#Found floating substr ""$ at offset 30...
#Starting position does not contradict /^/m...
#Does not contradict STCLASS...
#Guessed: match at offset 26
#Matching REx "(\.COM|\.EXE|\.BAT|\.CMD|\.VBS|\.VBE|\.JS|\.JSE|\.WSF|\.WSH|\.pyo|\.pyc|\.pyw|\.py)$..." against ".exe"
#Matching stclass "EXACTF <.>" against ".exe"
#  Setting an EVAL scope, savestack=140
#  26 <21_/perl> <.exe>    |  1:  OPEN1
#  26 <21_/perl> <.exe>    |  3:  EXACTF <.>
#  27 <21_/perl.> <exe>    |  5:  TRIE-EXACTF
#                                 only one match : #2 <.EXE>
#  30 <21_/perl.exe> <>    | 45:    CLOSE1
#  30 <21_/perl.exe> <>    | 47:    EOL
#  30 <21_/perl.exe> <>    | 48:    END
#Match successful!
#POP STATE(1)
#%MATCHED%
#Freeing REx: "(\\.COM|\\.EXE|\\.BAT|\\.CMD|\\.VBS|\\.VBE|\\.JS|\\.JSE|\\."......
%MATCHED%
floating ""$ at 3..4 (checking floating)
#stclass EXACTF <.> minlen 3
#Found floating substr ""$ at offset 30...
#Does not contradict STCLASS...
#Guessed: match at offset 26
#Matching stclass EXACTF <.> against ".exe"
---
#Compiling REx "[q]"
#first at 1
#Final program:
#   1: EXACT <q>(3)
#   3: END(0)
#anchored "q" at 0 (checking anchored isall) minlen 1
#Guessing start of match, REx "[q]" against "q"...
#Found anchored substr "q" at offset 0...
#Guessed: match at offset 0
#%MATCHED%
#Freeing REx: "[q]"
%MATCHED%        
Freeing REx: "[q]"
---
#Compiling REx "^(\S{1,9}):\s*(\d+)$"
#Final program:
#   1: SBOL (2)
#   2: OPEN1 (4)
#   4:   CURLY {1,9} (7)
#   6:     NPOSIXD[\s] (0)
#   7: CLOSE1 (9)
#   9: EXACT <:> (11)
#  11: STAR (13)
#  12:   POSIXD[\s] (0)
#  13: OPEN2 (15)
#  15:   PLUS (17)
#  16:     POSIXD[\d] (0)
#  17: CLOSE2 (19)
#  19: EOL (20)
#  20: END (0)
#Freeing REx: "^(\S{1,9}):\s*(\d+)$"
%MATCHED%
Freeing REx: "^(\S{1,9}):\s*(\d+)$"
---
#Compiling REx "(?(DEFINE)(?<foo>foo))(?(DEFINE)(?<bar>(?&foo)bar))(?(DEFINE"...
study_chunk_recursed_count: 5
#Final program:
#   1: DEFINEP (3)
#   3: IFTHEN (14)
#   5:   OPEN1 'foo' (7)
#   7:     EXACT <foo> (9)
#   9:   CLOSE1 'foo' (14)
#  11:   LONGJMP (13)
#  13:   TAIL (14)
#  14: DEFINEP (16)
#  16: IFTHEN (30)
#  18:   OPEN2 'bar' (20)
#  20:     GOSUB1[-15] (23)
#  23:     EXACT <bar> (25)
#  25:   CLOSE2 'bar' (30)
#  27:   LONGJMP (29)
#  29:   TAIL (30)
#  30: DEFINEP (32)
#  32: IFTHEN (46)
#  34:   OPEN3 'baz' (36)
#  36:     GOSUB2[-18] (39)
#  39:     EXACT <baz> (41)
#  41:   CLOSE3 'baz' (46)
#  43:   LONGJMP (45)
#  45:   TAIL (46)
#  46: DEFINEP (48)
#  48: IFTHEN (62)
#  50:   OPEN4 'bop' (52)
#  52:     GOSUB3[-18] (55)
#  55:     EXACT <bop> (57)
#  57:   CLOSE4 'bop' (62)
#  59:   LONGJMP (61)
#  61:   TAIL (62)
#  62: END (0)
minlen 0
#Matching REx "(?(DEFINE)(?<foo>foo))(?(DEFINE)(?<bar>(?&foo)bar))(?(DEFINE"... against ""
#   0 <> <>                   |  1:DEFINEP(3)
#   0 <> <>                   |  3:IFTHEN(14)
#   0 <> <>                   | 14:DEFINEP(16)
#   0 <> <>                   | 16:IFTHEN(30)
#   0 <> <>                   | 30:DEFINEP(32)
#   0 <> <>                   | 32:IFTHEN(46)
#   0 <> <>                   | 46:DEFINEP(48)
#   0 <> <>                   | 48:IFTHEN(62)
#   0 <> <>                   | 62:END(0)
#Match successful!
%MATCHED%
#Freeing REx: "(?(DEFINE)(?<foo>foo))(?(DEFINE)(?<bar>(?&foo)bar))(?(DEFINE"...
---
#Compiling REx "x(?:foo_bar_baz|bloop_er)foo_bar_baz"
TRIE-EXACTFU
<foo_bar_baz>
<bloop_er>
EXACTFU <foo_bar_baz>
%MATCHED%
---
#Compiling REx "x(?:foo_bar_baz|bloop_er)foo_bar_baz"
EXACT <x>
TRIE-EXACT
<foo_bar_baz>
<bloop_er>
EXACT <foo_bar_baz>
%MATCHED%
---
#Compiling REx "foo|bar|a_word|_qux"
TRIE-EXACTFU
<foo>
<bar>
<a_word>
<_qux>
stclass AHOCORASICK-EXACTFU
%MATCHED%
---
#Compiling REx "_|#"
TRIE-EXACT
<_>
<#>
%MATCHED%
---
#Compiling REx "(?a:[\x{1E9E}_]_)"
TRIE-EXACTFU
<ss>
<_>
EXACT_NF <_>
%MATCHED%
---
#Compiling REx "_a|_b"
TRIE-EXACTFU
<_a>
<_b>
%MATCHED%
---
# An empty atomic group compiles to nothing, like (?:)
#Compiling REx "a(?>)b"
#   1: EXACT <ab> (6)
#   6: END (0)
TODO: empty atomic group keeps its SUSPEND: EXACT <ab>
TODO: empty atomic group keeps its SUSPEND: ! SUSPEND
%MATCHED%
---
#Compiling REx "a(?>|)b"
TODO: empty atomic group keeps its SUSPEND: EXACT <ab>
TODO: empty atomic group keeps its SUSPEND: ! SUSPEND
%MATCHED%
---
#Compiling REx "a(?>(?:))b"
TODO: empty atomic group keeps its SUSPEND: EXACT <ab>
TODO: empty atomic group keeps its SUSPEND: ! SUSPEND
%MATCHED%
---
#Compiling REx "a(?> (?#c) )b"
TODO: empty atomic group keeps its SUSPEND: EXACT <ab>
TODO: empty atomic group keeps its SUSPEND: ! SUSPEND
%MATCHED%
---
#Compiling REx "a(*atomic:)b"
TODO: empty atomic group keeps its SUSPEND: EXACT <ab>
TODO: empty atomic group keeps its SUSPEND: ! SUSPEND
TODO: empty atomic group keeps its SUSPEND: checking anchored isall
%MATCHED%
---
# A quantified empty atomic group compiles like (?:)*
#Compiling REx "a(?>)*b"
#   1: EXACT <a> (3)
#   3: CURLYX[0]{0,1} (9)
#   7:   NOTHING (8)
#   8: WHILEM (0)
#   9: NOTHING (10)
#  10: EXACT <b> (12)
#  12: END (0)
CURLYX[0]{0,1}
TODO: empty atomic group keeps its SUSPEND: ! SUSPEND
%MATCHED%
---
#Compiling REx "a(*atomic:|)b"
TODO: empty atomic group keeps its SUSPEND: EXACT <ab>
TODO: empty atomic group keeps its SUSPEND: ! SUSPEND
TODO: empty atomic group keeps its SUSPEND: checking anchored isall
%MATCHED%
---
#Compiling REx "a(*atomic: (?#c) )b"
TODO: empty atomic group keeps its SUSPEND: EXACT <ab>
TODO: empty atomic group keeps its SUSPEND: ! SUSPEND
TODO: empty atomic group keeps its SUSPEND: checking anchored isall
%MATCHED%
---
# The body is NOTHING from the empty lookaround shortcuts
#Compiling REx "a(?>(?=))b"
TODO: empty atomic group keeps its SUSPEND: EXACT <ab>
TODO: empty atomic group keeps its SUSPEND: ! SUSPEND
%MATCHED%
---
#Compiling REx "a(?>(?<=))b"
TODO: empty atomic group keeps its SUSPEND: EXACT <ab>
TODO: empty atomic group keeps its SUSPEND: ! SUSPEND
%MATCHED%
---
# The atomic part of an atomic script run is a (?>...) group
#Compiling REx "a(*asr:)b"
#   1: EXACT <a> (3)
#   3: SROPEN (5)
#   4:   NOTHING (5)
#   5: SRCLOSE (6)
#   6: EXACT <b> (8)
#   8: END (0)
SROPEN
TODO: empty atomic group keeps its SUSPEND: ! SUSPEND
%MATCHED%
---
# Nested, it is compiled as (?>...) directly
#Compiling REx "a(*sr:(*asr:))b"
SROPEN
TODO: empty atomic group keeps its SUSPEND: ! SUSPEND
%MATCHED%
---
# With BRANCHJ the empty alternation is not reduced to NOTHING, so the
# atomic group keeps its wrapper.
#Compiling REx "^xxxxxxxx..."
#75006: SUSPEND (75020)
#75008:   BRANCHJ (buf:0/0) (75014)
#75011:     NOTHING (75018)
#75012:     LONGJMP (75018)
#75014:   BRANCHJ (buf:0/0) (75018)
#75017:     NOTHING (75018)
#75018:   SUCCEED (0)
#75019: TAIL (75020)
BRANCHJ
SUSPEND
%MATCHED%
