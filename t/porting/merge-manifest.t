#!./perl -w

# Test Porting/merge_manifest, the git merge driver for MANIFEST, on
# synthetic versions of the file. Each case gives a base, ours and theirs
# and checks whether the driver merges them, and to what.

BEGIN {
    @INC = '..' if -f '../TestInit.pm';
}
use TestInit qw(T); # T is chdir to the top level
use strict;
use warnings;
use Config;
use File::Temp ();

require './t/test.pl';

skip_all("Sorting order is different under EBCDIC") if $::IS_EBCDIC || $::IS_EBCDIC;
skip_all("Cross-compiling, the entire source might not be available")
    if $Config{usecrosscompile};

require './Porting/manifest_lib.pl';

my $DRIVER = 'Porting/merge_manifest';
my $tmpdir = File::Temp->newdir();

my $have_git = do {
    my $v = `git --version 2>&1`;
    $? == 0 && $v =~ /^git version/;
};

sub spew {
    my ($file, $text) = @_;
    open my $fh, '>:raw', $file or die "Can't write $file: $!";
    print {$fh} $text;
    close $fh or die "Can't close $file: $!";
}

sub slurp {
    my ($file) = @_;
    open my $fh, '<:raw', $file or die "Can't read $file: $!";
    local $/;
    return scalar <$fh>;
}

# A MANIFEST as Porting/manisort would write it.
sub mani {
    return join '', map { "$_\n" } sort_manifest(@_);
}

# Run the driver. Returns its exit status and the merged file.
sub run_driver {
    my ($base, $ours, $theirs, @opt) = @_;

    my %file;
    for (['base', $base], ['ours', $ours], ['theirs', $theirs]) {
        $file{$_->[0]} = "$tmpdir/$_->[0]";
        spew($file{$_->[0]}, $_->[1]);
    }

    system $^X, '-Ilib', $DRIVER, '--quiet', @opt,
        @file{qw(base ours theirs)}, 'MANIFEST';

    return ($? >> 8, slurp($file{ours}));
}

sub merges {
    my ($name, $base, $ours, $theirs, $want) = @_;

    my ($rc, $got) = run_driver($base, $ours, $theirs, '--no-fallback');
    is($rc, 0, "$name: merged");
    is($got, $want, "$name: result");
}

sub declines {
    my ($name, $base, $ours, $theirs) = @_;

    my ($rc, $got) = run_driver($base, $ours, $theirs, '--no-fallback');
    is($rc, 1, "$name: declined");
    is($got, $ours, "$name: ours left alone");
}

my @base = (
    "Porting/alpha.pl\tAlpha",
    "Porting/beta.pl\tBeta",
    "Porting/gamma.pl\tGamma",
    "README\tRead me",
    "t/op/a.t\tTest a",
    "t/op/c.t\tTest c",
);
my $base = mani(@base);

sub without { my $re = shift; return grep { !/$re/ } @_ }

# Additions

merges('added on one side',
       $base, mani(@base, "t/op/b.t\tTest b"), $base,
       mani(@base, "t/op/b.t\tTest b"));

merges('added on both sides, next to each other',
       $base,
       mani(@base, "t/op/b.t\tTest b"),
       mani(@base, "t/op/bb.t\tTest bb"),
       mani(@base, "t/op/b.t\tTest b", "t/op/bb.t\tTest bb"));

merges('added identically on both sides',
       $base,
       mani(@base, "t/op/b.t\tTest b"),
       mani(@base, "t/op/b.t\tTest b"),
       mani(@base, "t/op/b.t\tTest b"));

declines('added on both sides with different descriptions',
         $base,
         mani(@base, "t/op/b.t\tTest b"),
         mani(@base, "t/op/b.t\tAnother b"));

# Removals

merges('removed on one side',
       $base, $base, mani(without(qr/beta/, @base)),
       mani(without(qr/beta/, @base)));

merges('removed on both sides',
       $base,
       mani(without(qr/beta/, @base)),
       mani(without(qr/beta/, @base)),
       mani(without(qr/beta/, @base)));

declines('removed on one side, changed on the other',
         $base,
         mani(without(qr/beta/, @base)),
         mani(without(qr/beta/, @base), "Porting/beta.pl\tNew beta"));

declines('changed on one side, removed on the other',
         $base,
         mani(without(qr/beta/, @base), "Porting/beta.pl\tNew beta"),
         mani(without(qr/beta/, @base)));

# Changes

merges('changed on one side',
       $base,
       $base,
       mani(without(qr/beta/, @base), "Porting/beta.pl\tNew beta"),
       mani(without(qr/beta/, @base), "Porting/beta.pl\tNew beta"));

merges('changed identically on both sides',
       $base,
       mani(without(qr/beta/, @base), "Porting/beta.pl\tNew beta"),
       mani(without(qr/beta/, @base), "Porting/beta.pl\tNew beta"),
       mani(without(qr/beta/, @base), "Porting/beta.pl\tNew beta"));

declines('changed differently on both sides',
         $base,
         mani(without(qr/beta/, @base), "Porting/beta.pl\tNew beta"),
         mani(without(qr/beta/, @base), "Porting/beta.pl\tOther beta"));

merges('changes, additions and removals on both sides',
       $base,
       mani(without(qr/alpha/, @base), "t/op/b.t\tTest b"),
       mani(without(qr/beta|gamma|README/, @base),
            "Porting/beta.pl\tNew beta", "t/op/d.t\tTest d",
            "README\tRead me"),
       mani(without(qr/alpha|beta|gamma/, @base),
            "Porting/beta.pl\tNew beta", "t/op/b.t\tTest b",
            "t/op/d.t\tTest d"));

# A long new name widens the alignment of its whole section in manisort's
# output, so every line in the section changes on that side. When all
# three versions are in manisort's layout that isn't a conflict.
{
    my $long = 'Porting/a-name-long-enough-to-realign-the-section.pl';
    merges('realignment by a long name is not a change',
           $base,
           mani(@base, "$long\tLong"),
           mani(without(qr/gamma/, @base), "Porting/gamma.pl\tNew gamma"),
           mani(without(qr/gamma/, @base), "Porting/gamma.pl\tNew gamma",
                "$long\tLong"));
}

# Versions not in manisort's layout are compared line by line, and
# untouched lines are kept exactly.
{
    my $b = "README\tRead me\nPorting/alpha.pl\tAlpha\n"
          . "Porting/beta.pl\tBeta\n";
    my $o = "README\tRead me\nPorting/alpha.pl\tAlpha\n"
          . "Porting/beta.pl\tBeta\nPorting/delta.pl\tDelta\n";
    my $t = "README\tRead me\nPorting/alpha.pl\tAlpha\n"
          . "Porting/beta.pl\t\tBeta\n";

    merges('hand-aligned lines are kept as they are',
           $b, $o, $t,
           "README\tRead me\nPorting/alpha.pl\tAlpha\n"
           . "Porting/beta.pl\t\tBeta\nPorting/delta.pl\tDelta\n");

    declines('a spacing change counts as a change',
             $b,
             "README\tRead me\nPorting/alpha.pl\tAlpha\n",
             $t);
}

# Layout of the file

{
    (my $crlf = $base) =~ s/\n/\r\n/g;
    my $o = mani(@base, "t/op/b.t\tTest b");
    (my $o_crlf = $o) =~ s/\n/\r\n/g;
    my $t = mani(without(qr/alpha/, @base));
    (my $t_crlf = $t) =~ s/\n/\r\n/g;
    (my $want = mani(without(qr/alpha/, @base), "t/op/b.t\tTest b"))
        =~ s/\n/\r\n/g;

    merges('CRLF line endings are kept', $crlf, $o_crlf, $t_crlf, $want);

    (my $mixed = $o_crlf) =~ s/\r\n/\n/;
    declines('mixed line endings', $crlf, $mixed, $t_crlf);
}

{
    my $o = mani(@base, "t/op/b.t\tTest b");
    my $t = mani(without(qr/alpha/, @base));
    my $want = mani(without(qr/alpha/, @base), "t/op/b.t\tTest b");
    chop for $base, $o, $t, $want;

    merges('a missing final newline stays missing',
           $base, $o, $t, $want);

    $base .= "\n";
}

# Input we don't understand

{
    my $t = mani(@base, "t/op/b.t\tTest b");

    declines('unsorted input',
             $base, join('', reverse split /^/, $base), $t);

    declines('duplicate entries',
             $base, $base . "t/op/c.t\tTest c\n", $t);

    declines('a comment line',
             $base, "# comment\n" . $base, $t);

    declines('a blank line',
             $base, $base . "\n", $t);

    declines('trailing whitespace',
             $base, $base =~ s/Beta$/Beta /mr, $t);
}

# Declining hands over to git merge-file, so the result and exit status
# are what git's own merge would have given.

SKIP: {
    skip("git is not available", 4) unless $have_git;

    my ($rc, $got) = run_driver(
        $base,
        mani(without(qr/beta/, @base), "Porting/beta.pl\tNew beta"),
        mani(without(qr/beta/, @base), "Porting/beta.pl\tOther beta"),
        '--marker-size=9',
    );
    is($rc, 1, 'conflicting changes leave a conflict');
    like($got, qr/^<{9} ours\n.*New beta\n={9}\n.*Other beta\n>{9} theirs$/sm,
         'with the usual conflict markers');

    # Unsorted, but the text merge has no trouble with it.
    my $b = "README\tRead me\nPorting/alpha.pl\tAlpha\nt/op/c.t\tTest c\n"
          . "t/op/a.t\tTest a\n";
    my $o = $b =~ s/Read me/New read me/r;
    my $t = $b =~ s/Test a/New a/r;

    ($rc, $got) = run_driver($b, $o, $t);
    is($rc, 0, 'a declined merge can still merge as text');
    is($got, $o =~ s/Test a/New a/r, 'with the text merge result');
}

done_testing();
