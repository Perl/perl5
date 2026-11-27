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
# This test will be enabled shortly
#ok($o->{stclass_match}, "stclass_match: enabled by default");

# Test that only single regnode patterns are eligible
foreach my ($pat, $thing) (
    # "more than one regnode" should cover most ineligible patterns, but
    # a few examples are still explicitly tested below just in case...
    '\S+[ab]',       "more than one regnode",
    '(?l)\w',        "locale classes",
    '(?{1})',        "eval",
    #'(*{1})',        "optimistic eval", # currently panics, see GH#25199
    '(??{1})',       "logical eval",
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

# Test UTF8CACHE invalidation
foreach my ($pat, $str) (
   () # Tests will be added alongside eligible start classes in subsequent commits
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
    () # Tests will be added alongside eligible start classes in subsequent commits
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
    () # Tests will be added alongside eligible start classes in subsequent commits
) {
    my @got;
    foreach my $str ($match, $nomatch) {
        push @got, ($str =~ /$pat/ ? "match" : "nomatch").":$&:$-[0]:$+[0]";
    }
    is("@got", "match:$want nomatch:$want", "$pat: preserves \$&, \@-, \@+");
}

done_testing();

__END__
# Tests will be added alongside eligible start classes in subsequent commits
