#!/usr/bin/perl
use v5.36;
use Getopt::Long qw(GetOptions);

# Run this with an installed Perl 5.36 or later, in a Git checkout that has
# the tag of the release being archived.

require './Porting/pod_lib.pl';

sub command_output (@args) {
    open my $in_fh, '-|', @args or die "Failed to start '@args': $!\n";
    local $/;
    binmode $in_fh or die "Failed to set binary mode for '@args': $!\n";
    my $output = <$in_fh>;
    close $in_fh or die "'@args' failed with status $?\n";
    return $output;
}

my $usage = <<'USAGE';
Usage: perl Porting/new-perldelta.pl [--next-version X.Y.Z] [--help]

Requires Perl 5.36 or later and a local tag for the released delta.
Use --next-version to start a new development series after a stable release.
USAGE

my ($next_version, $help);
GetOptions('next-version=s' => \$next_version, 'help' => \$help) or die $usage;
die $usage if @ARGV;

if ($help) {
    print $usage;
    exit;
}

die "Porting/makedelta is required to rotate the perldelta\n"
    unless -f 'Porting/makedelta';

die "pod/perldelta.pod has uncommitted edits. Commit them or save them "
    . "elsewhere before rotating the delta.\n"
    if command_output('git', 'status', '--porcelain=v1', '--', 'pod/perldelta.pod');

my $state = get_pod_metadata(1);
my ($revision, $series, $point) = @{$state->{delta_version}};
my $release = join '.', $revision, $series, $point;
$next_version //= join '.', $revision, $series, $point + 1;
die "Invalid next release '$next_version'\n"
    unless $next_version =~ /\A\d+\.\d+\.\d+\z/ && $next_version ne $release;

my $newdelta_filename = 'perl' . join('', split /\./, $next_version) . 'delta.pod';
my $archive_filename = $state->{delta_target};
my ($page) = $archive_filename =~ /\A(.*)\.pod\z/;

# Use the tagged text so the archive matches what readers got in the release.
eval { command_output('git', 'rev-parse', '--verify', "refs/tags/v$release") }
    or die "The release tag v$release is missing. Check whether the delta "
        . "has already been rotated before retrying.\n";

my $tagged_delta = command_output('git', 'show', "refs/tags/v$release:pod/perldelta.pod");
my $olddelta = $tagged_delta;
$olddelta =~ s/\A=for comment makedelta [0-9a-f]{64}\r?\n\r?\n//;
$olddelta =~ s{^perldelta(?= - what is new for perl v\Q$release\E\r?$)}
              {$page}m
    or die "Can't find expected NAME contents in the v$release delta\n";

{
    # For now, just tell the user what to add, as it's safer.
    my %add;

    sub git_add_new {
        push @{$add{new}}, shift;
    }

    sub git_add_modified {
        push @{$add{modified}}, @_;
    }

    sub notify_success {
        return unless %add;
        print "Please run:\n";
        foreach (qw(new modified)) {
            print "    git add @{$add{$_}}\n" if $add{$_};
        }
        print "\nBefore committing please check that the build works and make test_porting passes\n";
    }
}

# Prepare both index updates and the new draft before changing checkout files.
my $gitignore_file_spec = 'pod/.gitignore';
my $gitignore = slurp_or_die($gitignore_file_spec);

my $updated = $gitignore =~ s{^/perl\d+delta\.pod(?=\r?$)}
                             {/$newdelta_filename}mg;
die "Expected a single current delta entry in '$gitignore_file_spec'\n"
    unless $updated == 1;

my $index_file_spec = 'pod/perl.pod';
my $pod_master = slurp_or_die($index_file_spec);
die "'$index_file_spec' already lists $page\n"
    if $pod_master =~ /^\h+\Q$page\E\h/m;
$pod_master =~ s{^(\h+)perldelta\h+Perl changes since previous version(\r?\n)}
    {$& . sprintf "%s%-20sPerl changes in version %s%s", $1, $page, $release, $2}me
    or die "Can't find the perldelta entry in '$index_file_spec'\n";

# A correction can land after the release is tagged.
warn "pod/perldelta.pod has changed since v$release was tagged. The archive uses "
    . "the tagged text.\nApply any corrections to pod/$archive_filename. To see them, run:\n"
    . "    git diff v$release HEAD -- pod/perldelta.pod\n"
    if command_output('git', 'show', 'HEAD:pod/perldelta.pod') ne $tagged_delta;

# The old delta supplies the comparison link in the new skeleton.
my ($earlier) = $olddelta =~
    /^This document describes differences between the (\d+\.\d+\.\d+) release/m;
my @skeleton = ('--empty', '--stdout', '--version', $next_version,
    '--previous', $release);
push @skeleton, '--earlier', $earlier if defined $earlier;
my $newdelta = command_output($^X, 'Porting/makedelta', 'assemble', @skeleton);

my $archive_file_spec = "pod/$archive_filename";

# Unlink the generated alias before writing the archive so the write
# cannot follow a symlink to the current draft.
if (-e $archive_file_spec || -l $archive_file_spec) {
    unlink $archive_file_spec
        or die "Failed to unlink '$archive_file_spec': $!\n";
}

write_or_die($archive_file_spec, $olddelta);
git_add_new($archive_file_spec);

write_or_die($gitignore_file_spec, $gitignore);
git_add_modified($gitignore_file_spec);

write_or_die('pod/perldelta.pod', $newdelta);
git_add_modified('pod/perldelta.pod');

write_or_die($index_file_spec, $pod_master);
git_add_modified($index_file_spec);

# The new draft and archive determine the POD rules for the next build.
system($^X, 'Porting/pod_rules.pl') == 0
    or die "POD metadata regeneration failed. Review the partial rotation "
        . "in git status before retrying.\n";
git_add_modified(split ' ', command_output($^X, 'Porting/pod_rules.pl', '--showfiles'));

notify_success();

# ex: set ts=8 sts=4 sw=4 et:
