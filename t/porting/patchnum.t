#!./perl -w

BEGIN {
    @INC = '..' if -f '../TestInit.pm';
}
use TestInit qw(T A);
use strict;
use File::Spec;
use File::Temp ();

require './t/test.pl';

find_git_or_skip('all');
my $gitdir = `git rev-parse --git-dir`;
chomp $gitdir;
my $head = `git rev-parse HEAD`;
chomp $head;

# A linked worktree points to its Git directory through a file.
# Run the generator elsewhere so it cannot overwrite the build's files.
my $dir = File::Temp->newdir;
mkdir "$dir/lib" or die $!;
open my $source, '>', "$dir/perl.c" or die $!;
close $source or die $!;
open my $git, '>', "$dir/.git" or die $!;
print {$git} "gitdir: ", File::Spec->rel2abs($gitdir), "\n";
close $git or die $!;

delete @ENV{qw(GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE)};
my $output = runperl(
    switches => ['-I' . File::Spec->rel2abs('lib')],
    prog => 'chdir shift or die $!; do $ARGV[0]; die $@ if $@',
    args => ["$dir", File::Spec->rel2abs('make_patchnum.pl')],
    stderr => 1,
);
open my $config, '<', "$dir/lib/Config_git.pl" or die "$output: $!";
my $data = do { local $/; <$config> };
our $TODO;
local $TODO = "make_patchnum.pl skips worktrees with a .git file";
like($data, qr/^git_commit_id='\Q$head\E'$/m, 'commit id from a linked worktree');
done_testing();
