#!./perl -w

# Install Porting/merge_manifest and Porting/merge_maintainers into a
# scratch repository and check that git uses them for real merges,
# cherry-picks and rebases, from the top level, a subdirectory and a
# second worktree.

BEGIN {
    @INC = '..' if -f '../TestInit.pm';
}
use TestInit qw(T); # T is chdir to the top level
use strict;
use warnings;
use Config;
use Cwd ();
use File::Path ();
use File::Spec ();
use File::Temp ();

require './t/test.pl';

skip_all("Sorting order is different under EBCDIC") if $::IS_EBCDIC || $::IS_EBCDIC;
skip_all("Cross-compiling, the entire source might not be available")
    if $Config{usecrosscompile};

# --install asks git for absolute paths with --path-format, which needs
# git 2.31.
{
    my $v = `git --version 2>&1`;
    skip_all("git is not available")
        unless $? == 0 && $v =~ /^git version (\d+)\.(\d+)/;
    skip_all("git $1.$2 is older than 2.31")
        if $1 < 2 || $1 == 2 && $2 < 31;
}

require './Porting/manifest_lib.pl';

my $top    = Cwd::getcwd();
my $perl   = File::Spec->rel2abs($^X);
my $lib    = File::Spec->rel2abs('lib');
my $tmpdir = File::Temp->newdir();
my $repo   = "$tmpdir/repo";

# Keep the user's and the system's git configuration, and any repository
# the test harness runs in, out of the scratch repository.
delete @ENV{ grep { /^GIT_/ } keys %ENV };
$ENV{HOME}                = "$tmpdir";
$ENV{XDG_CONFIG_HOME}     = "$tmpdir/.config";
$ENV{GIT_CONFIG_NOSYSTEM} = 1;
$ENV{GIT_AUTHOR_NAME}     = $ENV{GIT_COMMITTER_NAME}  = 'A U Thor';
$ENV{GIT_AUTHOR_EMAIL}    = $ENV{GIT_COMMITTER_EMAIL} = 'author@example.com';
$ENV{GIT_EDITOR}          = 'true';
delete $ENV{LANG}; # otherwise git outputs translated text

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

# Run a command in $dir. Returns its exit status and its output, with
# its error output after the rest. The command runs through a list-form
# piped open, which unlike an open of "-|" without a command also works
# on Windows, so the directory and STDERR are switched here around it.
sub run_in {
    my ($dir, @cmd) = @_;

    my $cwd = Cwd::getcwd();
    my $err = File::Temp->new;
    open my $saved_err, '>&', \*STDERR or die "Can't dup STDERR: $!";
    chdir $dir or die "Can't chdir to $dir: $!";
    open STDERR, '>&', $err or die "Can't redirect STDERR: $!";

    my $pid = open my $fh, '-|', @cmd;
    my $open_error = $!;

    open STDERR, '>&', $saved_err or die "Can't restore STDERR: $!";
    chdir $cwd or die "Can't chdir back to $cwd: $!";
    die "Can't run @cmd: $open_error" unless $pid;

    local $/;
    my $out = <$fh> // '';
    close $fh;
    my $rc = $? >> 8;

    seek $err, 0, 0;
    $out .= <$err> // '';

    return ($rc, $out);
}

sub git {
    my ($dir, @args) = @_;
    my ($rc, $out) = run_in($dir, 'git', @args);
    die "git @args failed in $dir:\n$out" if $rc;
    return $out;
}

sub mani { join '', map { "$_\n" } sort_manifest(@_) }

sub maintainers {
    my $text = "package Maintainers;\n\nour %Modules = (\n";
    for my $e (@_) {
        my ($name, @fields) = @$e;
        $text .= "\n    '$name' => {\n";
        $text .= "        $_\n" for "'FILES' => q[lib/$name.pm],", @fields;
        $text .= "    },\n";
    }
    return "$text\n);\n\n1;\n";
}

sub commit_files {
    my ($dir, $msg, %files) = @_;
    for my $f (sort keys %files) {
        spew("$dir/$f", $files{$f});
        git($dir, 'add', $f);
    }
    git($dir, 'commit', '-q', '-m', $msg);
}

# Set up a history in which each pair of branches makes changes right
# next to each other in both files.

my @mani = ("MANIFEST\tThis list", "Porting/Maintainers.pl\tMaintainers",
            "t/op/a.t\tTest a", "t/op/c.t\tTest c");
my @mods = (['A'], ['B'], ['C']);

mkdir $repo or die "Can't mkdir $repo: $!";
git($repo, 'init', '-q');
git($repo, 'symbolic-ref', 'HEAD', 'refs/heads/main');
mkdir "$repo/Porting";
mkdir "$repo/sub";
spew("$repo/sub/keep", "x\n");
git($repo, 'add', 'sub/keep');
commit_files($repo, 'base',
    'MANIFEST'               => mani(@mani),
    'Porting/Maintainers.pl' => maintainers(@mods));

git($repo, 'checkout', '-q', '-b', 'one');
commit_files($repo, 'one',
    'MANIFEST'               => mani(@mani, "t/op/b.t\tTest b"),
    'Porting/Maintainers.pl' => maintainers(['A'], ['AB'], ['B'], ['C']));

git($repo, 'checkout', '-q', '-b', 'two', 'main');
commit_files($repo, 'two',
    'MANIFEST'               => mani(@mani, "t/op/bb.t\tTest bb"),
    'Porting/Maintainers.pl' =>
        maintainers(['A'], ['AA'], ['B'], ['C']));

my $want_mani  = mani(@mani, "t/op/b.t\tTest b", "t/op/bb.t\tTest bb");
my $want_maint = maintainers(['A'], ['AA'], ['AB'], ['B'], ['C']);

# Two changes to the same entry, which must still conflict.
git($repo, 'checkout', '-q', '-b', 'three', 'main');
commit_files($repo, 'three',
    'MANIFEST' => mani(grep({ !/a\.t/ } @mani), "t/op/a.t\tNew a"));
git($repo, 'checkout', '-q', '-b', 'four', 'main');
commit_files($repo, 'four',
    'MANIFEST' => mani(grep({ !/a\.t/ } @mani), "t/op/a.t\tOther a"));

sub reset_to {
    my ($dir, $branch) = @_;
    run_in($dir, qw(git merge --abort));
    run_in($dir, qw(git cherry-pick --abort));
    run_in($dir, qw(git rebase --abort));
    git($dir, 'checkout', '-q', '-f', $branch);
    git($dir, 'reset', '-q', '--hard', $branch);
}

sub check_tree {
    my ($dir, $what) = @_;
    is(slurp("$dir/MANIFEST"), $want_mani, "$what: MANIFEST merged");
    is(slurp("$dir/Porting/Maintainers.pl"), $want_maint,
       "$what: Porting/Maintainers.pl merged");
    is(git($dir, 'status', '--porcelain'), '', "$what: tree is clean");
}

# Without the drivers these changes conflict.
{
    git($repo, 'checkout', '-q', '-b', 'scratch', 'one');
    my ($rc, $out) = run_in($repo, qw(git merge -q --no-edit two));
    isnt($rc, 0, 'without the drivers the merge conflicts');
    like($out, qr/CONFLICT.*MANIFEST/, 'in MANIFEST');
    like($out, qr/CONFLICT.*Maintainers\.pl/, 'and in Maintainers.pl');
}

# Install

my $installer = "$top/Porting/merge_manifest";
my $common = git($repo, qw(rev-parse --path-format=absolute
                           --git-common-dir));
chomp $common;
my $unrelated_attr = "/README -text\n";
spew("$common/info/attributes", $unrelated_attr);
git($repo, 'config', 'merge.perl-manifest.recursive', 'binary');
git($repo, 'config', 'test.preserved', 'keep');

for my $round (1, 2) {
    my ($rc, $out) = run_in($repo, $perl, "-I$lib", $installer, '--install');
    is($rc, 0, "--install, round $round") or diag($out);
}

my $attr = slurp("$common/info/attributes");
is($attr, $unrelated_attr . "/Porting/Maintainers.pl merge=perl-maintainers\n"
        . "/MANIFEST merge=perl-manifest\n",
   'attributes added once');
like(git($repo, qw(check-attr merge MANIFEST Porting/Maintainers.pl
                   sub/MANIFEST)),
     qr{\AMANIFEST:\ merge:\ perl-manifest\n
         Porting/Maintainers\.pl:\ merge:\ perl-maintainers\n
         sub/MANIFEST:\ merge:\ unspecified\n\z}x,
     'only the top-level files use the drivers');
ok(-f "$common/perl-merge-drivers/$_", "$_ installed")
    for qw(merge_manifest merge_maintainers merge_driver_lib.pl
           manifest_lib.pl);

for my $drv (qw(perl-manifest perl-maintainers)) {
    my $cmd = git($repo, 'config', "merge.$drv.driver");
    chomp $cmd;
    like($cmd, qr{\Aperl\ '\Q$common\E/perl-merge-drivers/merge_\w+'
                  \ --marker-size=%L\ %O\ %A\ %B\ %P\z}x,
         "merge.$drv.driver");

    # The installed command runs whichever perl is first in PATH. Use
    # the perl under test instead.
    $cmd =~ s/\Aperl /'$perl' '-I$lib' /;
    git($repo, 'config', "merge.$drv.driver", $cmd);
}

# Merge, cherry-pick and rebase now go through cleanly.

reset_to($repo, 'scratch');
git($repo, qw(reset -q --hard one));
{
    my ($rc, $out) = run_in($repo, qw(git merge -q --no-edit two));
    is($rc, 0, 'merge succeeds') or diag($out);
    check_tree($repo, 'merge');
}

reset_to($repo, 'scratch');
git($repo, qw(reset -q --hard one));
{
    my ($rc, $out) = run_in($repo, qw(git cherry-pick two));
    is($rc, 0, 'cherry-pick succeeds') or diag($out);
    check_tree($repo, 'cherry-pick');
}

reset_to($repo, 'scratch');
git($repo, qw(reset -q --hard two));
{
    # Git runs the driver from the top of the worktree, wherever it was
    # started.
    my ($rc, $out) = run_in("$repo/sub", qw(git rebase -q one));
    is($rc, 0, 'rebase from a subdirectory succeeds') or diag($out);
    check_tree($repo, 'rebase');
}

# The drivers are installed for every worktree of the repository.
{
    my $wt = "$tmpdir/wt";
    git($repo, 'worktree', 'add', '-q', '--detach', $wt, 'one');
    my ($rc, $out) = run_in($wt, qw(git merge -q --no-edit two));
    is($rc, 0, 'merge in another worktree succeeds') or diag($out);
    check_tree($wt, 'worktree merge');
    git($repo, 'worktree', 'remove', '--force', $wt);
}

# Conflicting changes still conflict, with the usual markers.

reset_to($repo, 'scratch');
git($repo, qw(reset -q --hard three));
{
    my ($rc, $out) = run_in($repo, qw(git merge -q --no-edit four));
    isnt($rc, 0, 'conflicting merge fails');
    like($out, qr/CONFLICT.*MANIFEST/, 'with a conflict in MANIFEST');
    like(slurp("$repo/MANIFEST"),
         qr/^<{7} ours\n.*New a\n={7}\n.*Other a\n>{7} theirs$/sm,
         'and conflict markers');
    like(git($repo, qw(status --porcelain)), qr/^UU MANIFEST$/m,
         'MANIFEST is unmerged');
}
reset_to($repo, 'scratch');

# Uninstall

{
    my ($rc, $out) = run_in($repo, $perl, "-I$lib", $installer,
                            '--uninstall');
    is($rc, 0, '--uninstall') or diag($out);
    is(slurp("$common/info/attributes"), $unrelated_attr,
       'only the driver attributes were removed');
    is(git($repo, 'config', '--get-regexp', '^merge\.perl-'),
       "merge.perl-manifest.recursive binary\n",
       'only the installed driver settings were removed');
    is(git($repo, 'config', 'test.preserved'), "keep\n",
       'unrelated configuration was preserved');
    ok(!-e "$common/perl-merge-drivers", 'installed copies removed');
}

done_testing();
