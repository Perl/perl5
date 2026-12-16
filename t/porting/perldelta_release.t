#!perl
use v5.36;

# The release manager's side of the perldelta fragments in "makedelta".
# t/porting/perldelta.t covers assembling them.

BEGIN {
    @INC = '..' if -f '../TestInit.pm';
    unshift @INC, '.' if -f 'TestInit.pm';
}

use TestInit qw(T A);

use Cwd qw(abs_path getcwd);
use Digest::SHA qw(sha256_hex);
use File::Copy qw(copy);
use File::Path qw(make_path);
use File::Temp qw(tempdir);

require './t/test.pl';

skip_all('This test needs a checkout with the perldelta sources')
    unless -d 'pod/perldelta';

require './Porting/pod_lib.pl';

my $perl = abs_path($^X);
my $root = getcwd();
my @include = ("-I$root/lib");

my $scratch = tempdir(CLEANUP => 1);
END { chdir $root if defined $root }

# Run code with stderr redirected to a file, and return what it wrote there.
sub capture_stderr ($code) {
    my $stderr_file_spec = "$scratch/stderr";

    open my $saved_fh, '>&', \*STDERR or die "Failed to save stderr: $!\n";
    open STDERR, '>', $stderr_file_spec
        or die "Failed to open '$stderr_file_spec' for write: $!\n";

    my $completed = eval { $code->(); 1 };
    my $error = $@;

    open STDERR, '>&', $saved_fh or die "Failed to restore stderr: $!\n";
    die $error unless $completed;

    return slurp_or_die($stderr_file_spec) =~ s/\r\n/\n/gr;
}

# Run a release tool and return what it printed, whether it succeeded, and what
# it wrote to stderr.
sub run_script ($file_spec, @args) {
    my ($output, $ok);

    my $errors = capture_stderr(sub {
        open my $in_fh, '-|', $perl, @include, $file_spec, @args
            or die "Failed to start '$file_spec': $!\n";
        binmode $in_fh;

        local $/;
        $output = <$in_fh> // '';
        $output =~ s/\r\n/\n/g unless grep { $_ eq '--stdout' } @args;
        $ok = close $in_fh;
    });

    return ($output, $ok, $errors);
}

sub run_tool (@args) {
    return run_script('Porting/makedelta', @args);
}

# The tool succeeds and has nothing to complain about.
sub tool_ok ($name, @args) {
    my ($output, $ok, $errors) = run_tool(@args);
    ok($ok && !length $errors, $name) or diag($errors);
    return $output;
}

# The tool fails and explains why.
sub tool_fails ($want, $name, @args) {
    my ($output, $ok, $errors) = run_tool(@args);
    ok(scalar(!$ok && $errors =~ $want), $name) or diag($errors);
    return $output;
}

sub git (@args) {
    my $output;
    capture_stderr(sub {
        open my $in_fh, '-|', 'git', @args or die "Failed to start 'git @args': $!\n";
        $output = do { local $/; <$in_fh> // '' };
        close $in_fh or die "'git @args' failed with status $?\n$output";
    });

    $output =~ s/\r?\n\z//;
    return $output;
}

sub commit ($message) {
    git('add', '-A', '--', 'pod');
    git('commit', '-q', '--allow-empty', '-m', $message);
    return git('rev-parse', 'HEAD');
}

sub remove (@file_specs) {
    for my $file_spec (@file_specs) {
        unlink $file_spec or die "Failed to unlink '$file_spec': $!\n";
    }
}

# Write the draft that the fragments assemble to, for the release manager
# to work on.
sub write_draft (@args) {
    my ($draft, $ok, $errors) = run_tool('assemble', '--stdout', @args);
    die "Failed to assemble the draft: $errors\n" unless $ok;
    write_or_die('pod/perldelta.pod', $draft);
    return $draft;
}

# The fixture is a repository of its own, so all it needs from the host is
# the program.
skip_all('This test needs git') if $ENV{PERL_BUILD_PACKAGING}
    || !eval { git('--version') =~ /\Agit version/ };

delete @ENV{grep { /^GIT_/ } keys %ENV};
$ENV{GIT_CONFIG_NOSYSTEM} = 1;
$ENV{GIT_CONFIG_GLOBAL} = "$scratch/gitconfig";
write_or_die($ENV{GIT_CONFIG_GLOBAL}, '');
$ENV{$_} = 'Perldelta fixture' for qw(GIT_AUTHOR_NAME GIT_COMMITTER_NAME);
$ENV{$_} = 'fixture@example.invalid' for qw(GIT_AUTHOR_EMAIL GIT_COMMITTER_EMAIL);

my $work = "$scratch/work";
make_path("$work/Porting", "$work/pod/perldelta/bug-fixes");
chdir $work or die "Failed to enter '$work': $!\n";

for my $file_spec (qw(Porting/makedelta Porting/pod_lib.pl Porting/perldelta_template.pod
                      pod/perldelta/base.pod.in)) {
    copy("$root/$file_spec", $file_spec)
        or die "Failed to copy '$root/$file_spec' to '$file_spec': $!\n";
}

# The fixture has its own version, so that it does not follow the checkout's.
write_or_die('patchlevel.h', <<'HEADER');
#define PERL_REVISION       5
#define PERL_VERSION        45
#define PERL_SUBVERSION     12
HEADER

write_or_die('pod/.gitignore', "/perl54512delta.pod\n");
git('init', '-q');

write_or_die('MANIFEST', "pod/perlold.pod\tAn old page\n");
write_or_die('pod/perlold.pod', "=head1 NAME\n\nperlold - An old page\n");
git('add', '--', 'MANIFEST');
commit('Start');
git('tag', 'v5.45.11');

# New documentation can be drafted before its MANIFEST change is committed.
write_or_die('pod/perlguide.pod', "=head1 NAME\n\nperlnew - A new guide\nthat spans two lines\n\n=cut\n");
remove('pod/perlold.pod');
commit('Add a new guide');
{
    local $ENV{GIT_AUTHOR_NAME} = 'Page mover';
    git('mv', 'pod/perlguide.pod', 'pod/perlnew.pod');
    commit('Rename the guide');
}
write_or_die('pod/perlexample.pod', "=head1 DESCRIPTION\n\nA page without a NAME section\n");
my $manifest = "pod/perl54511delta.pod\tArchived notes\n"
             . "pod/perlnew.pod\tThe manifest description\n"
             . "pod/perlexample.pod\tA second new guide\n"
             . "pod/perldelta/bug-fixes/issue.pod\tA fragment\n";
write_or_die('MANIFEST', $manifest);
my $before_new_docs = git('status', '--porcelain');
my ($new_docs, $new_docs_ok, $new_docs_warnings) = run_tool('new-docs');
ok($new_docs_ok, 'drafts new documentation entries against the previous release tag');
is($new_docs, <<'POD', 'uses the NAME summary and original Git author, falling back to MANIFEST');
=head3 L<perlexample>

A second new guide

=head3 L<perlnew>

A new guide
that spans two lines

Written by Perldelta fixture.

POD
is($new_docs_warnings, "Documentation removed from MANIFEST: pod/perlold.pod\n",
    'reports a removed page without putting it in the draft');
is(git('status', '--porcelain'), $before_new_docs, 'new-docs leaves the checkout state alone');
is(slurp_or_die('MANIFEST'), $manifest, 'new-docs leaves MANIFEST contents alone');

git('add', '--', 'MANIFEST');
commit('List both new guides in MANIFEST');
is(tool_ok('accepts a commit as the comparison point', 'new-docs', 'HEAD'), '',
    'prints nothing when the manifest lists no new pages');

my @version = ('--version', '5.45.12');
my @next = ('--version', '5.45.13');

# The release manager turns issue references into links. One in a code
# example has to stay as it is.
my $issue_path = 'pod/perldelta/bug-fixes/issue.pod';
write_or_die($issue_path,
    "A fix.  [GH #12345]\n\n    # See GH #12345 for the details.\n    fixed();\n\n"
    . "=begin html\n\n<pre>See GH #12346.</pre>\n\n=end html\n");
write_draft(@version);

like(tool_ok('links the issue references', 'link-issues'),
    qr/\ALinked 1 issue reference in 'pod\/perldelta\.pod'\.\n\z/,
    'says how many references it linked');

my $linked = slurp_or_die('pod/perldelta.pod');
unlike($linked, qr/\A=for comment makedelta/, 'finalizing removes the draft digest');
like($linked, qr/^A fix\.  \[L<GH #12345\|https:\/\/github\.com\/Perl\/perl5\/issues\/12345>\]$/m,
    'links a reference in the text');
like($linked, qr/^    # See GH #12345 for the details\.$/m,
    'leaves a reference in a code example alone');
like($linked, qr/^<pre>See GH #12346\.<\/pre>$/m,
    'leaves a reference in a raw POD target alone');

like(tool_ok('links the issue references again', 'link-issues'),
    qr/\ALinked 0 issue references /, 'a linked reference is not linked twice');
is(slurp_or_die('pod/perldelta.pod'), $linked, 'the second pass changes nothing');

my $kept = 'pod/perldelta/bug-fixes/later.pod';
my $reworded = 'pod/perldelta/bug-fixes/reworded.pod';
write_or_die($kept, "A later fix.\n");
write_or_die($reworded, "The original wording.\n");
write_draft(@version);
my $parent = commit('Prepare the release draft');

tool_fails(qr/run link-issues first/, 'requires a finished draft', 'finalize-release');
tool_ok('prepares the issue links for the release', 'link-issues');
tool_fails(qr/kept fragments still appear.*\Q$kept\E/s,
    'refuses a kept fragment whose text is still in the draft',
    'finalize-release', '--keep-fragment', $kept);

my $finished = slurp_or_die('pod/perldelta.pod') =~
    s/=item \*\n\nA later fix\.\n\n//r =~ s/The original wording\./The final wording./r;
write_or_die('pod/perldelta.pod', $finished);
tool_fails(qr/fragments were not found.*\Q$reworded\E/s,
    'refuses an unconfirmed change to the original wording',
    'finalize-release', '--keep-fragment', $kept);
is(git('rev-parse', 'HEAD'), $parent, 'failed preflight leaves HEAD alone');
is(git('diff', '--cached', '--name-only'), '', 'failed preflight leaves the index alone');
ok(-f $issue_path && -f $kept && -f $reworded, 'failed preflight keeps all fragments');

git('add', '--', 'pod/perldelta.pod');
tool_fails(qr/Commit or unstage other changes/,
    'refuses a release with a dirty index', 'finalize-release');
git('restore', '--staged', '--', 'pod/perldelta.pod');

tool_ok('commits only the finished draft and the shipped fragment deletions',
    'finalize-release', '--keep-fragment', $kept, '--edited-fragment', $reworded);
is(git('rev-parse', 'HEAD^'), $parent, 'creates one commit');
is(git('diff', '--name-status', '--no-renames', $parent, 'HEAD'),
    "M\tpod/perldelta.pod\nD\t$issue_path\nD\t$reworded",
    'the release commit itself identifies the shipped fragments');
is(git('show', 'HEAD:pod/perldelta.pod'), $finished =~ s/\r?\n\z//r,
    'the commit contains the checked POD');
ok(-f $kept, 'the future fragment stays in place');
like(git('show', '-s', '--format=%B', 'HEAD'), qr/\Q$reworded\E/,
    'records the editorial confirmation in the same commit');
my $finished_guidance = qr/finished release document.*add a fragment for a new note.*correct the released text in .*directly/is;
tool_fails($finished_guidance,
    'does not use a historical draft to import the finished release',
    'import', '--baseline', 'HEAD^');
tool_fails($finished_guidance,
    'convert explains how to work with a finished release',
    'convert');
tool_fails($finished_guidance,
    'assemble explains how to work with a finished release',
    'assemble');
tool_ok('still previews pending notes after finalization', 'assemble', '--stdout');
is(slurp_or_die('pod/perldelta.pod'), $finished,
    'refusal and preview leave the finished draft alone');
is(tool_ok('a later candidate can leave the final draft in place',
        'finalize-release', '--keep-fragment', $kept),
    "Perldelta is already finalized.\n", 'does not create an empty release commit');

my $release_branch = git('rev-parse', '--abbrev-ref', 'HEAD');
git('checkout', '-q', '-b', 'refreshed-blead', $parent);
write_or_die('pod/perldelta/bug-fixes/blead-only.pod', "A new note for blead.\n");
write_draft(@version);
commit('Refresh the draft on blead');
ok(!eval { git('merge', '--no-edit', $release_branch); 1 },
    'merging the finalized release conflicts with the refreshed draft');
my $merge_status = git('status', '--porcelain', '--untracked-files=all');
tool_fails(qr/finished release document.*git checkout --theirs -- pod\/perldelta\.pod.*git add -- pod\/perldelta\.pod/s,
    'port tells the release manager to keep the released POD', 'port');
is(git('status', '--porcelain', '--untracked-files=all'), $merge_status,
    'port leaves the release merge untouched');
git('merge', '--abort');
git('checkout', '-q', $release_branch);

my $combined = 'pod/perldelta/bug-fixes/combined.pod';
write_or_die($combined, "A new fix.\n\nA later fix.\n");
my $with_combined = write_draft(@version);
commit('Prepare another candidate');
write_or_die('pod/perldelta.pod',
    $with_combined =~ s/=item \*\n\nA later fix\.\n\n//r);
tool_ok('prepares links before checking distinct entries', 'link-issues');
tool_fails(qr/not found in the final perldelta:.*\Q$kept\E/s,
    'one paragraph inside a bullet does not also consume a separate fragment',
    'finalize-release');
ok(-f $kept && -f $combined, 'neither fragment is removed on a failed check');

chdir $root or die "Failed to enter '$root': $!\n";

done_testing();
