#!./perl
#
# ex: set ts=8 sts=4 sw=4 et:
#
# Here we test for optimizations in the regexp engine.
# We try to distinguish between "nice to have" optimizations and those
# we consider essential: failure of the latter should be considered bugs,
# while failure of the former should at worst be TODO.
#
# Format of data lines is tab-separated: pattern, minlen, anchored, floating,
# other-options, comment.
# - pattern will be subject to string eval as "qr{$pattern}".
# - minlen is a non-negative integer.
# - anchored/floating are of the form "u23:45+string". If initial "u" is
#   present we expect a utf8 substring, else a byte substring; subsequent
#   digits are the min offset; optional /:\d+/ is the max offset (not
#   supported for anchored; assumed undef if not present for floating);
#   subsequent '-' or '+' indicates if this is the substring being checked;
#   "string" is the substring to expect. Use "-" for the whole entry to
#   indicate no substring of this type.
# - other-options is a comma-separated list of bare flags or option=value
#   strings. Those with an initial "T" mark the corresponding test TODO.
#   Booleans (noscan, isall, skip, implicit, anchor SBOL, anchor MBOL,
#   anchor GPOS) are expected false if not mentioned, expected true if
#   supplied as bare flags. stclass may be supplied as a pattern match
#   as eg "stclass=~^ANYOF".
# - as a special-case, minlenret is expected to be the same as minlen
#   unless specified in other-options.
#

use strict;
use warnings;
use 5.010;

$| = 1;

BEGIN {
    chdir 't' if -d 't';
    require './test.pl';
    set_up_inc('../lib');
    skip_all_if_miniperl("no dynamic loading on miniperl, no re::optimization");
}

no warnings qw{ experimental };
use feature qw{ refaliasing declared_refs };
our \$TODO = \$::TODO;

use re ();

while (<DATA>) {
    chomp;
    if (m{^\s*(?:#|\z)}) {
        # skip blank/comment lines
        next;
    }
    my($pat, $minlen, $anchored, $floating, $other, $comment) = split /\t/;
    my %todo;
    my %opt = map {
        my($k, $v) = split /=/, $_, 2;
        ($k =~ s/^T//) ? do { $todo{$k} = $v; () } : ($k => $v);
    } split /,/, $other // '';
    $comment = (defined $comment && length $comment)
        ? "$pat ($comment):"
        : "$pat:";

    my $o = re::optimization(eval "qr{$pat}");
    ok($o, "$comment compiled ok");

    my $skip = $o ? undef : "could not get info for qr{$pat}";
    my $test = 0;

    my($got, $expect) = ($o->{minlen}, $minlen);
    if (exists $todo{minlen}) {
        ++$test;
        $skip || ok($got >= $expect, "$comment minlen $got >= $expect");
        my $todo = $todo{minlen};
        local $TODO = 1;
        $skip || is($got, $todo, "$comment minlen $got = $todo");
    } else {
        ++$test;
        $skip || is($got, $expect, "$comment minlen $got = $expect");
    }

    ($got, $expect) = ($o->{minlenret}, $opt{minlenret} // $minlen);
    if (exists $todo{minlenret}) {
        ++$test;
        $skip || ok($got >= $expect, "$comment minlenret $got >= $expect");
        my $todo = $todo{minlenret};
        local $TODO = 1;
        $skip || is($got, $todo, "$comment minlenret $got = $todo");
    } else {
        ++$test;
        $skip || is($got, $expect, "$comment minlenret $got = $expect");
    }

    my($autf, $aoff, $acheck, $astr) = ($anchored =~ m{
        ^ (u?) (\d*) ([-+]) (.*) \z
    }sx) or die "Can't parse anchored test '$anchored'";
    if ($autf eq 'u') {
        ++$test;
        $skip || is($o->{anchored}, undef, "$comment no anchored");
        ++$test;
        local $TODO = 1 if exists $todo{'anchored utf8'};
        $skip || is($o->{'anchored utf8'}, $astr, "$comment got anchored utf8");
    } elsif (length $astr) {
        ++$test;
        $skip || is($o->{'anchored utf8'}, undef, "$comment no anchored utf8");
        ++$test;
        local $TODO = 1 if exists $todo{anchored};
        $skip || is($o->{anchored}, $astr, "$comment got anchored");
    } else {
        ++$test;
        $skip || is($o->{anchored}, undef, "$comment no anchored");
        ++$test;
        $skip || is($o->{'anchored utf8'}, undef, "$comment no anchored utf8");
    }
    # skip offset checks if we failed to find a string
    my $local_skip = (
        !$skip && !defined($o->{anchored} // $o->{'anchored utf8'})
    ) ? 'no anchored string' : undef;
    if (length $aoff) {
        ++$test;
        SKIP: {
            skip($local_skip) if $local_skip;
            local $TODO = 1 if exists $todo{'anchored min offset'};
            $skip || is($o->{'anchored min offset'}, $aoff,
                    "$comment anchored min offset");
        }
        # we don't care about anchored max: it may be set same as min or 0
    }

    my($futf, $fmin, $fmax, $fcheck, $fstr) = ($floating =~ m{
        ^ (u?) (\d*) (?: : (\d*) )? ([-+]) (.*) \z
    }sx) or die "Can't parse floating test '$floating'";
    if ($futf eq 'u') {
        ++$test;
        $skip || is($o->{floating}, undef, "$comment no floating");
        ++$test;
        local $TODO = 1 if exists $todo{'floating utf8'};
        $skip || is($o->{'floating utf8'}, $fstr, "$comment got floating utf8");
    } elsif (length $fstr) {
        ++$test;
        $skip || is($o->{'floating utf8'}, undef, "$comment no floating utf8");
        ++$test;
        local $TODO = 1 if exists $todo{floating};
        $skip || is($o->{floating}, $fstr, "$comment got floating");
    } else {
        ++$test;
        $skip || is($o->{floating}, undef, "$comment no floating");
        ++$test;
        $skip || is($o->{'floating utf8'}, undef, "$comment no floating utf8");
    }
    # skip offset checks if we failed to find a string
    $local_skip = (
        !$skip && !defined($o->{floating} // $o->{'floating utf8'})
    ) ? 'no floating string' : undef;
    if (length $fmin) {
        ++$test;
        SKIP: {
            skip($local_skip) if $local_skip;
            local $TODO = 1 if exists $todo{'floating min offset'};
            $skip || is($o->{'floating min offset'}, $fmin,
                    "$comment floating min offset");
        }
    }
    if (defined $fmax) {
        ++$test;
        SKIP: {
            skip($local_skip) if $local_skip;
            local $TODO = 1 if exists $todo{'floating max offset'};
            $skip || is($o->{'floating max offset'}, $fmax,
                    "$comment floating max offset");
        }
    }

    my $check = ($acheck eq '+') ? 'anchored'
            : ($fcheck eq '+') ? 'floating'
            : ($acheck eq '-') ? undef
            : 'none';
    $local_skip = (
        !$skip && $check && (
            ($check eq 'anchored'
                    && !defined($o->{anchored} // $o->{'anchored utf8'}))
            || ($check eq 'floating'
                    && !defined($o->{floating} // $o->{'floating utf8'}))
        )
    ) ? "$check not found" : undef;
    if (defined $check) {
        ++$test;
        SKIP: {
            skip($local_skip) if $local_skip;
            local $TODO = 1 if exists $todo{checking};
            $skip || is($o->{checking}, $check, "$comment checking $check");
        }
    }

    # booleans
    for (qw{ noscan isall skip implicit },
        'anchor SBOL', 'anchor MBOL', 'anchor GPOS'
    ) {
        my $got = $o->{$_};
        my $expect = exists($opt{$_}) ? ($opt{$_} // 1) : 0;
        ++$test;
        local $TODO = 1 if exists $todo{"T$_"};
        $skip || is($got, $expect ? 1 : 0, "$comment $_");
    }

    # integer
    for (qw{ gofs }, 'float class min', 'float class max') {
        my $got = $o->{$_};
        my $expect = $opt{$_} // 0;
        ++$test;
        local $TODO = 1 if exists $todo{"T$_"};
        $skip || is($got, $expect || 0, "$comment $_");
    }

    # string
    for (qw{ stclass }, 'float class') {
        my $got = $o->{$_};
        my $expect = $opt{$_};
        my $qr = (defined($expect) && ($expect =~ s{^~}{})) ? 1 : 0;
        ++$test;
        local $TODO = 1 if exists $todo{"T$_"};
        $skip || ($qr
            ? like($got, qr{$expect}, "$comment $_")
            : is($got, $expect, "$comment $_")
        );
    }

    skip($skip, $test) if $skip;
}
done_testing();
__END__
(?:)	0	-	-	Tisall

# various forms of anchored substring
abc	3	0+abc	-	isall
.{10}abc	13	10+abc	-	-
(?i:)abc	3	0+abc	-	isall
a(?:)bc	3	0+abc	-	isall
a()bc	3	0+abc	-	-
a(?i:)bc	3	0+abc	-	isall
a(b)c	3	0+abc	-	-
a((?i:b))c	3	0+abc	-	Tanchored
a[bB]c	3	0+abc	-	Tanchored
(?=abc)	0	0+abc	-	Tanchored,Tminlen=3,minlenret=0
abc|abc	3	0+abc	-	isall
abcd|abce	4	0+abc	-	-
acde|bcde	4	1+cde	-	Tanchored,stclass=AHOCORASICK-EXACT
acdef|bcdeg	5	1+cde	-	Tanchored,stclass=AHOCORASICK-EXACT

# same as above, floating
.?abc	3	-	0:1+abc	-
.?.{10}abc	13	-	10:11+abc	-
.?(?i:)abc	3	-	0:1+abc	-
.?a(?:)bc	3	-	0:1+abc	-
.?a()bc	3	-	0:1+abc	-
.?a(?i:)bc	3	-	0:1+abc	-
.?a(b)c	3	-	0+abc	-
.?a((?i:b))c	3	-	0+abc	Tfloating
.?a[bB]c	3	-	0:1+abc	Tfloating
.?(?=abc)	0	-	0:1+abc	Tfloating,Tminlen=3,minlenret=0
.?(?:abc|abc)	3	-	0:1+abc	-
.?(?:abcd|abce)	4	-	0:1+abc	-
.?(?:acde|bcde)	4	-	1:2+cde	Tfloating,float class=AHOCORASICK-EXACT,float class max=1
.?(?:acdef|bcdeg)	5	-	1:2+cde	Tfloating,float class=AHOCORASICK-EXACT,float class max=1

a(b){2,3}c	4	-abb	1+bbc
a(b|bb)c	3	-ab	1-bc	Tfloating,Tfloating min offset
a(b|bb){2}c	4	-abb	1-bbc	Tanchored,Tfloating,Tfloating min offset

abc(*COMMIT)xyz	6	0+abc	-	-
aa(*SKIP)bc	4	0+aa	-	-	keep literal before skip only
aa(*PRUNE)bc	4	0+aa	-	-	keep literal before prune only
aa(*MARK:cut)bc	4	0+aa	-	-	keep literal before mark only
aa(*THEN)bc	4	0+aa	-	-	keep literal before then only
(?:ab(*COMMIT))?xyz	3	-	-	-	optional commit blocks later literal
(?:ab(*COMMIT)){0,2}xyz	3	-	-	-	bounded optional commit blocks later literal
(?:ab(*COMMIT)|cd)xyz	5	-	-	stclass=AHOCORASICK-EXACT	branch commit preserves prefixes before the verb
(*COMMIT)ab	2	-	-	-	commit blocks later start class
(?iu)(?1)(ss)	2	-	-	-	forward call includes folded minimum
(?iu)(ss)(?1)	2	-	-	stclass=EXACTFUP <ss>	backward call includes folded minimum
(?iu)(?1)(ss){2}	3	-	-	-	quantified group includes folded minimum
(?iu)(?1)(\x{17F}\x{17F})	2	-	-	-	UTF-8 group includes folded minimum
(?iu)(?1)(\x{FB00})	2	-	-	-	ligature group includes folded minimum
(?iu)(?1)((?:s)s)	1	-	-	-	forward call into a fold split across two literals
(?iu)((?:s)s)(?1)	2	-	-	stclass=EXACTFUP <ss>	backward call sees the joined fold
abc(*ACCEPT)xyz	3	0+abc	-	-
# Must not have stclass=[x]
(*ACCEPT)xyz	0	-	-	-
(a(*ACCEPT)){2}	1	0+a	-	-
ab(*ACCEPT)(?:\d(*ACCEPT)|xy)zzzzzz	2	0+ab	-	-	an (*ACCEPT) in a later branch must not raise the minimum length
ab(?:c(*ACCEPT)|defg)(?:\d\d(*ACCEPT)|xy)zzzzzz	3	0+ab	-	-	the shortest of several (*ACCEPT) paths sets the minimum length

# Nested branches that should be flattened
# GH #25059: retain a synthetic start class when an extracted prefix keeps
# the outer alternation from becoming a trie.
(?:abx|aby)\d|efgcd	4	-	-	stclass=ANYOFM[ae]	extracted prefix with a digit continuation
efgcd|(?:abx|aby)\d	4	-	-	stclass=ANYOFM[ae]	extracted prefix in the final branch
(?:abx|aby)\d|efgcd|z\w	2	-	-	stclass=ANYOF[aez]	extracted prefix with additional alternatives
(?:abx|aby)\d|	0	-	-	-	empty alternative has no mandatory start class
(*COMMIT)(?:abx|aby)\d|efgcd	4	-	-	-	start-class filtering must not skip an early COMMIT

(?:mat3|mat4)|mat1|mat2	4	0+mat	-	-	flattened single nested branch
^(?:mat1|mat2|(?:mat3|mat4)|mat5|(?:mat6|mat7))$	4	0+mat	-	noscan,anchor SBOL	flattened multiple, simple branches
(?:foo|bar|(?:baz|bop|bing)|zoop)	3	-	-	stclass=AHOCORASICK-EXACT	flattened multiple branches
(?:(?:frog|fan)|fog)|(?:farce|(?:forge|flambe))	3	0+f	-	-	flattened multiple, deeper branches

(?:(?:cat|dog|fish)|bird)x	4	-	3:4+x	stclass=AHOCORASICK-EXACT	flattened trie, trailing literal floats
(?:(?:(?:a|b)|(?:c|d))|(?:(?:e|f)|(?:g|h)))z	2	1+z	-	stclass=AHOCORASICK-EXACT	single-char trie, trailing literal anchored
(?:(?:(?:aa|ab|ac)|(?:ba|bb|bc))|(?:(?:ca|cb|cc)|(?:da|db|dc)))e	3	2+e	-	stclass=AHOCORASICK-EXACT	two-char trie, trailing literal anchored

# Nested branches that should not be flattened
(?:(?:(?:|x)|(?:|y))|(?:(?:|z)|w))q	1	-	0:1+q	-	empty alternatives; prefix is zero-width, literal floats

# LNBREAK does get its own start class
\R	1	-	-	stclass=LNBREAK	\R start class
\Rfoo	4	-	1:2+foo	stclass=LNBREAK	\R start class with floating substr
\R+foo	4	-	1+foo	skip,stclass=LNBREAK	\R+ start class with PLUS and floating substr

\A(?=a*)[0-9]a	2	1+a	-	noscan,anchor SBOL,stclass=~^ANYOF\[0-9\]	nullable lookahead does not restrict the start class

# Synthetic start classes can be optimized
[01]*[23]	1	-	-	stclass=ANYOFM[0-3]	ANYOF can become an ANYOFM
[01]*[24]	1	-	-	stclass=ANYOF[0124]	ANYOF remains when ANYOFM unviable
(?l)[[:digit:]]?x	1	-	0:1+x	stclass=ANYOFPOSIXL[x\d][0100-INFTY]	No ANYOFM when locale matters

# In the absence of anchors or start classes, there may be a float(ing) class
(?i).{0,2}sherlock	8	-	-	float class=EXACTFU <sherlock>,float class max=2	folded literal (0..2)
.{2,4}[#@]	3	-	-	float class=ANYOF[#@],float class min=2,float class max=4	rare ANYOF (2..4)
.{0,2}(?:Tom|Finn)	3	-	-	float class=AHOCORASICK-EXACT,float class max=2	TRIE (0..2)
.{0,200}.{0,55}(?:Tom|Finn)	3	-	-	float class=AHOCORASICK-EXACT,float class max=255	float class at maximum offset
.{0,200}.{0,56}(?:Tom|Finn)	3	-	-	-	float class offset limit exceeded
.{0,2}(?:Tom|Finn)(*COMMIT)	3	-	-	-	no verbs with float classes
.\N(?:Tom|Finn)	5	-	-	float class=AHOCORASICK-EXACT,float class min=2,float class max=2	\N is not a float class
(.){0,2}(?:Tom|Finn)	3	-	-	float class=AHOCORASICK-EXACT (buf:1/1),float class max=2	float class within a CURLYN
.{0,2}?(?:Tom|Finn)	3	-	-	float class=AHOCORASICK-EXACT,float class max=2	float class with non-greedy quantifier
.{0,2}+(?:Tom|Finn)	3	-	-	float class=AHOCORASICK-EXACT,float class max=2	float class with possessive quantifier
(?=.{3}).{0,2}(?:Tom|Finn)	3	-	-	float class=AHOCORASICK-EXACT,float class max=2	float class with lookahead
(*sr:.{0,2})(?:Tom|Finn)	3	-	-	float class=AHOCORASICK-EXACT,float class max=2	float class with script run
(?:a|.b)(?:Tom|Finn)	4	-	-	float class=AHOCORASICK-EXACT,float class min=1,float class max=2	float class with alternation in the prefix
(?:Tom|Finn){0,2}.{2}[#@]	3	-	-	float class=ANYOF[#@],float class min=2,float class max=10	float class trie in a quantified group (CURLYX)
(?:Tom|Finn|).{2}[#@]	3	-	-	float class=ANYOF[#@],float class min=2,float class max=6	float class trie with an empty word
.{0,2}(?:Tom|Finn|)[#@]	1	-	-	float class=ANYOF[#@],float class max=6	float class not a trie with an empty word
(?:Tom|Finn)?.{0,2}(?:Ann|Eve)	3	-	-	float class=AHOCORASICK-EXACT,float class max=6	optional trie
(?:T.m|F.nn|).{2}[#@]	3	-	-	float class=ANYOF[#@],float class min=2,float class max=6	trie with tails in the prefix
(?i)(?:Tom|Finn|).{2}[#@]	3	-	-	float class=ANYOF[#@],float class min=2,float class max=6	folded trie in the prefix
(?i).\x{428}(?:Tom|Finn)	5	-	-	float class=EXACTFU_REQ8 <\x{448}>,float class min=1,float class max=1	folded character
.?(?:xy|x){2}(?:bc|Huck)	4	-	-	float class=AHOCORASICK-EXACT,float class min=2,float class max=5	trie with a prefix taken out, in the prefix
.{0,2}(?:Tom|Finn){1,2}	3	-	-	float class=AHOCORASICK-EXACT,float class max=2	trie as the first repeat of a group
(?>.{0,2}(?:Tom|Finn))	3	-	-	float class=AHOCORASICK-EXACT,float class max=2	trie in an atomic group
.?x*[#@]	1	-	-	-	not after an unbounded quantifier
..?x*[#@]	2	-	-	-	not after an unbounded quantifier, past the start class
..?x*[#@]+	2	-	-	-	not the first repeat of + after an unbounded quantifier
..?x*(?:Tom|Finn)	4	-	-	-	not a trie after an unbounded quantifier
\R{0,2}(?:Tom|Finn)	3	-	-	float class=AHOCORASICK-EXACT,float class max=4	\R is 1 or 2 characters
.?\R(?:Tom|Finn)	4	-	-	float class=LNBREAK,float class max=1	\R
x{0,2}.{2}[#@]	3	-	-	float class=ANYOF[#@],float class min=2,float class max=4	quantified literal character
.{0,2}[#@]+	1	-	-	float class=ANYOF[#@],float class max=2	first repeat of +
(?i).{0,2}x+[#@]	2	-	-	float class=ANYOFM[Xx],float class max=2	first repeat of + of a folded character
.[#@]+	2	-	-	float class=ANYOF[#@],float class min=1,float class max=1	first repeat of +, past the start class
..{0,2}[#@]+	2	-	-	float class=ANYOF[#@],float class min=1,float class max=3	first repeat of +, past the start class
.{2,4}[#@]{2,}	4	-	-	float class=ANYOF[#@],float class min=2,float class max=4	first repeat of {2,}
.{2,4}\R	3	-	-	float class=LNBREAK,float class min=2,float class max=4	\R as the start class
