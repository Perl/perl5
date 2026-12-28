#!./perl

BEGIN {
    ${^RE_TRIE_MAXBUF} = 65536;
    chdir 't' if -d 't';
    require './test.pl';
    require './charset_tools.pl';
    set_up_inc('../lib');
    require './loc_tools.pl';
}

use strict;
use warnings;

my $trie = qr/(?:ab|ac|ad|ae)/;

ok('ab' =~ $trie, 'ASCII trie matches a native target');
ok('ac' =~ $trie, 'ASCII trie matches another native alternative');
ok('ae' =~ $trie, 'ASCII trie matches the final native alternative');

# These alternations straddle the 16-bit next-offset limit.  Check every
# word so an incorrect continuation cannot hide behind a successful compile.
{
    my @all_words = ('aaa' .. 'zzz');
    for my $count (16383, 16384) {
        my @words = @all_words[0 .. $count - 1];
        my $source = join '|', @words;
        my $jump_source = join '|', map { "$_(?=!)" } @words;
        my @cases = (
            [qr/$source/, '', '', 'unanchored'],
            [qr/\A(?:$source)!\z/, '', '!', 'with continuation'],
            [qr/\Aprefix(?:$source)!\z/, 'prefix', '!', 'after prefix'],
            [qr/\A(?:$jump_source)!\z/, '', '!', 'with branch jumps'],
            [qr/\A(?:$source)!\z/i, '', '!', 'case insensitive'],
        );
        for my $case (@cases) {
            my ($re, $prefix, $suffix, $label) = @$case;
            my $matched = grep { "$prefix$_$suffix" =~ $re } @words;
            is($matched, $count, "$count alternatives $label all match");
        }
    }
}

my $utf8 = 'ad';
utf8::upgrade($utf8);
ok($utf8 =~ $trie, 'ASCII trie matches an UTF-8 target');

my $nonmatch = 'af';
ok($nonmatch !~ $trie, 'ASCII trie rejects a non-matching native target');

my $native_utf8_looking = byte_utf8a_to_utf8n("\xc3\xa9");
my $native_utf8_looking_trie = qr/(?:\Q$native_utf8_looking\E|abc)/;
ok($native_utf8_looking =~ $native_utf8_looking_trie,
   'native octets that look like UTF-8 remain separate trie characters');

my $latin1 = uni_to_native("\xe9");
my $unicode_trie = qr/(?:\Q$latin1\E|\x{3a9}|abc)/;
ok($latin1 =~ $unicode_trie, 'UTF-8 byte trie accepts a native Latin-1 byte');

my $wide = "\x{3a9}";
utf8::upgrade($wide);
ok($wide =~ $unicode_trie, 'UTF-8 byte trie accepts a wide UTF-8 character');

ok('abc' =~ $unicode_trie, 'UTF-8 byte trie retains ASCII alternatives');

my $fold_trie = qr/(?:foo|bar|baz)/i;
ok('BAR' =~ $fold_trie, 'folded ASCII trie matches a native target');
my $fold_utf8 = "\x{3a9}";
ok($fold_utf8 =~ qr/(?:\x{3b1}|\x{3c9}|abc)/i,
   'folded UTF-8 trie matches a Unicode target');

my $sharp_s = uni_to_native("\xdf");
utf8::upgrade($sharp_s);
ok("ba$sharp_s" =~ qr/(?:foo|Ba$sharp_s|bar)/i,
   'folded trie preserves multi-character sharp-s folds');

ok('abd' =~ qr/(?:abc|abd|abe)/,
   'ASCII-safe common prefixes remain valid in byte tries');

# Keep several byte tries alive at once, then execute them repeatedly.  This
# mirrors the benchmark workload and exercises trie ownership as well as the
# transition path.
my $wide_alphabet = qr/(?:alpha|alpine|altar|algebra|almanac|aloe|alter|altruist)/;
my $omega = chr 0x3A9;
my $mu = chr 0x3BC;
my $capital_mu = chr 0x39C;
my $grinning = chr 0x1F600;
my $han = chr 0x4E2D;
my $country = chr 0x56FD;
my $micro_sign = uni_to_native("\xB5");
my $angstrom = uni_to_native("\xC5");
my $e_acute = uni_to_native("\xE9");
my $kelvin = chr 0x212A;
my $wide_sharp_s = uni_to_native("\xDF");

# A locale literal that is not folded is stored in the encoding of the
# pattern, like any other. The trie is run by different code when the match
# is anchored and when the start has to be searched for.
{
    my $e_grave = uni_to_native("\xE8");
    my $y_diaeresis = uni_to_native("\xFF");
    my $lower = uni_to_native("\xE5");
    my $two_bytes = byte_utf8a_to_utf8n("\xC3\xA9");
    my $two_bytes_too = byte_utf8a_to_utf8n("\xC3\xA8");

    # The words, then strings that none of them match.
    my @cases = (
        [ 'two characters',     [$angstrom, $e_acute],        [$lower, 'x'] ],
        [ 'highest character',  [$angstrom, $y_diaeresis],    [$lower, 'x'] ],
        [ 'bytes that look like UTF-8',
                                [$two_bytes, $two_bytes_too], [$e_acute, $e_grave] ],
        [ 'ASCII and not',      ['abc', $e_acute],            ['abd', $lower] ],
        [ 'mixed words',        ["a${e_acute}b", "a${e_grave}b"],
                                                              ['ab', "a${lower}b"] ],
        [ 'ASCII only',         ['abc', 'abd'],               ['abe', $e_acute] ],
    );

    my @locales = ('');
    if (locales_enabled('LC_CTYPE')) {
        my $utf8_locale = find_utf8_ctype_locale();
        push @locales, 'C', grep { defined } $utf8_locale;
    }

    # Some locales are reported as not fully supported.
    no warnings 'locale';

    for my $locale (@locales) {
        my $old_locale;
        if ($locale ne '') {
            $old_locale = POSIX::setlocale(&POSIX::LC_CTYPE);
            POSIX::setlocale(&POSIX::LC_CTYPE, $locale);
        }
        my $where = $locale eq '' ? 'initial locale' : "locale $locale";

        for my $case (@cases) {
            my ($name, $words, $others) = @$case;
            for my $pattern_utf8 (0, 1) {
                my $source = join '|', @$words;
                utf8::upgrade($source) if $pattern_utf8;
                my @patterns = (
                    [ '/l',                   qr/$source/l ],
                    [ 'anchored /l',          qr/\A(?:$source)/l ],
                    [ 'use locale',           do { use locale; qr/$source/ } ],
                    [ 'anchored, use locale', do { use locale; qr/\A(?:$source)/ } ],
                );
                for my $subject_utf8 (0, 1) {
                    for my $pattern (@patterns) {
                        my ($how, $re) = @$pattern;
                        my (@missed, @wrong);
                        for my $word (@$words) {
                            utf8::upgrade(my $subject = $word);
                            utf8::downgrade($subject) unless $subject_utf8;
                            push @missed, $word unless $subject =~ $re;
                        }
                        for my $other (@$others) {
                            utf8::upgrade(my $subject = $other);
                            utf8::downgrade($subject) unless $subject_utf8;
                            push @wrong, $other if $subject =~ $re;
                        }
                        my $desc = "$name, $how, $where, UTF-8 pattern"
                                 . " $pattern_utf8, subject $subject_utf8";
                        {
                            local $::TODO = 'GH #25343'
                                if !$pattern_utf8 && $name ne 'ASCII only';
                            is(join(" ", display(@missed)), '', "$desc: every word matches");
                        }
                        {
                            local $::TODO = 'GH #25343'
                                if !$pattern_utf8 && $name eq 'bytes that look like UTF-8'
                                && ($subject_utf8 || $how !~ /anchored/);
                            is(join(" ", display(@wrong)), '', "$desc: nothing else does");
                        }
                    }
                }
            }
        }

        POSIX::setlocale(&POSIX::LC_CTYPE, $old_locale) if defined $old_locale;
    }
}

my $utf8_prefix = qr/(?:\Q$omega\Ex|\Q$omega\Ey)/u;
my $han_country = $han . $country;
my $wide_codepoints = qr/(?:\Q$omega\Emega|\Q$mu\Eicro|\Q$grinning\Eface|\Q$han_country\E|cafe)/u;
my $mixed = qr/(?:abc|\Q$e_acute\Eclair|\Q$omega\Emega|abacus|\Q$han_country\E)/u;
my $unicode_fold = qr/(?:\Q$capital_mu\Eu|\Q$mu\Eu|\Q$kelvin\Eelvin|kelvin|Stra\Q$wide_sharp_s\Ee)/iu;
my $latin1_fold = qr/(?:\Q$micro_sign\Eunit|\Q$capital_mu\Eunit|\Q$angstrom\Engstrom|\x{212B}ngstrom)/iu;

ok(($omega . 'mega') =~ qr/\Q$omega\Emega/u,
   'control exact matches a two-byte UTF-8 character');
ok(($grinning . 'face') =~ qr/\Q$grinning\Eface/u,
   'control exact matches a supplementary UTF-8 character');
ok(($omega . 'x') =~ $utf8_prefix,
   'UTF-8 prefix extraction matches its first alternative');
ok(($omega . 'y') =~ $utf8_prefix,
   'UTF-8 prefix extraction matches its second alternative');

my $wide_hits = 0;
my $mixed_hits = 0;
my $unicode_fold_hits = 0;
my $latin1_fold_hits = 0;
for (1 .. 1000) {
    $wide_hits += ($_ =~ $wide_alphabet) for qw(alpine altar almanac alter absent);
    for my $s ($omega . 'mega', $mu . 'icro', $grinning . 'face', 'nope') {
        $wide_hits += ($s =~ $wide_codepoints);
    }
    for my $s ('abc', 'abacus', $e_acute . 'clair', $omega . 'mega', 'none') {
        $mixed_hits += ($s =~ $mixed);
    }
    for my $s ($mu . 'u', $capital_mu . 'u', 'KELVIN', 'strasse', 'nothing') {
        $unicode_fold_hits += ($s =~ $unicode_fold);
    }
    for my $s ($micro_sign . 'unit', $capital_mu . 'unit', $angstrom . 'ngstrom', 'nothing') {
        $latin1_fold_hits += ($s =~ $latin1_fold);
    }
}

ok($wide_hits == 7000, 'wide trie survives repeated execution');
ok($mixed_hits == 4000, 'mixed byte trie survives repeated execution');
ok($unicode_fold_hits == 4000, 'Unicode folded trie survives repeated execution');
ok($latin1_fold_hits == 3000, 'Latin-1 folded trie survives repeated execution');

ok(($omega . 'mega') =~ $wide_codepoints,
   'wide-codepoint trie matches after other tries execute');
ok('strasse' =~ $unicode_fold,
   'Unicode folded trie matches after repeated execution');
ok(($angstrom . 'ngstrom') =~ $latin1_fold,
   'Latin-1 folded trie matches after repeated execution');
ok('altruist' =~ $wide_alphabet,
   'wide ASCII trie retains its final alternative');
ok('abacus' =~ $mixed,
   'mixed trie retains its ASCII alternative');
ok(($grinning . 'face') =~ $wide_codepoints,
   'wide trie retains its supplementary-plane alternative');

ok(($omega . 'mega') =~ $wide_codepoints,
   'wide trie matches the Greek capital omega alternative');
ok(($mu . 'icro') =~ $wide_codepoints,
   'wide trie matches the Greek small mu alternative');
ok(($e_acute . 'clair') =~ $mixed,
   'mixed trie matches the Latin-1 alternative');
ok(($omega . 'mega') =~ $mixed,
   'mixed trie matches the Greek alternative');
ok(($mu . 'u') =~ $unicode_fold,
   'Unicode fold trie matches the small-mu alternative');
ok(($capital_mu . 'u') =~ $unicode_fold,
   'Unicode fold trie matches the capital-mu alternative');
ok('KELVIN' =~ $unicode_fold,
   'Unicode fold trie matches the Kelvin alternative');
ok('strasse' =~ $unicode_fold,
   'Unicode fold trie matches the sharp-s expansion alternative');

# Compare match positions with trie compilation disabled.  Vary the rejected
# prefix and its length so skipping cannot hide a later match or read past
# a short target.  Include periods which span several machine words.
for my $folded (0, 1) {
    for my $upgraded (0, 1) {
        my $failure = '';
        CASE:
        for my $distance (0 .. 6) {
            my $word = ('C' x (7 - $distance)) . 'A' . ('C' x $distance);
            my $source = "$word|DDDDDDDD";
            $source = "(?i:$source)" if $folded;
            my ($with_trie, $without_trie);
            {
                local ${^RE_TRIE_MAXBUF} = 65536;
                $with_trie = qr/$source/;
            }
            {
                local ${^RE_TRIE_MAXBUF} = -1;
                $without_trie = qr/$source/;
            }
            for my $length (0 .. 80) {
                for my $repeat ('A', 'AB', 'Aab', 'Aabef', 'Aabefg',
                                'Aabefgh', chr(0x2000)) {
                    next if !$upgraded && $repeat eq chr(0x2000);
                    my $head = substr($repeat x ($length + 1), 0, $length);
                    for my $tail ('', $word, "${word}xDDDDDDDD", "A$word") {
                        my $target = $head . $tail;
                        $target = lc $target if $folded;
                        utf8::upgrade($target) if $upgraded;
                        my @positions;
                        for my $re ($with_trie, $without_trie) {
                            my @spans;
                            while ($target =~ /$re/g) {
                                push @spans, "$-[0]:$+[0]";
                            }
                            push @positions, join ',', @spans;
                        }
                        if ($positions[0] ne $positions[1]) {
                            $failure = "distance=$distance length=$length: "
                                     . "$positions[0] versus $positions[1]";
                            last CASE;
                        }
                    }
                }
            }
        }
        is($failure, '',
           "AC skips preserve match positions: folded=$folded UTF-8=$upgraded");
    }
}

done_testing();
