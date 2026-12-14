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

    return slurp_or_die($stderr_file_spec);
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

# The tool succeeds, and says something on the way.
sub tool_warns ($want, $name, @args) {
    my ($output, $ok, $errors) = run_tool(@args);
    ok($ok && $errors =~ $want, $name) or diag($errors);
    return $output;
}

# The tool fails and explains why.
sub tool_fails ($want, $name, @args) {
    my ($output, $ok, $errors) = run_tool(@args);
    ok(!$ok && $errors =~ $want, $name) or diag($errors);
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
    my ($draft, $ok, $errors) = run_tool('--stdout', @args);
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

for my $file_spec (qw(Porting/makedelta Porting/makerel Porting/pod_lib.pl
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
commit('Start');

my @version = ('--version', '5.45.12');
my @next = ('--version', '5.45.13');

# The release manager turns issue references into links. One in a code
# example has to stay as it is.
my $issue_path = 'pod/perldelta/bug-fixes/issue.pod';
write_or_die($issue_path,
    "A fix.  [GH #12345]\n\n    # See GH #12345 for the details.\n    fixed();\n\n"
    . "=begin html\n\n<pre>See GH #12346.</pre>\n\n=end html\n");
write_draft(@version);

like(tool_ok('links the issue references', '--link-issues'),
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

like(tool_ok('links the issue references again', '--link-issues'),
    qr/\ALinked 0 issue references /, 'a linked reference is not linked twice');
is(slurp_or_die('pod/perldelta.pod'), $linked, 'the second pass changes nothing');

# Recording compares the fragments with the linked text.
my $record = 'pod/perldelta/releases/5.45.12.txt';
my $header = qr/(?:#[^\n]*\n)+perldelta 5\.45\.12\n/;

is(tool_ok('records a note whose code example names an issue', '--record', @version),
    "$issue_path\n", 'lists the recorded fragment');
like(slurp_or_die($record), qr/\A${header}included [0-9a-f]{64} \Q$issue_path\E\n\z/,
    'writes the record of the release');
is(slurp_or_die('pod/perldelta.pod'), $linked, 'recording leaves the POD alone');
is(git('status', '--porcelain', '--', $record), "A  $record", 'stages the record');

git('reset', '-q');
remove($record);

write_or_die('pod/perldelta.pod', $linked =~ s{/issues/12345}{/issues/54321}r);
tool_fails(qr/Text missing from 'pod\/perldelta\.pod' for:\s+\Q$issue_path\E/,
    'a link to a different issue requires confirmation', '--record', @version);
ok(!-e $record, 'failed recording writes no record');

remove($issue_path, 'pod/perldelta.pod');

# The release manager rewrites one note of the draft.
my $first = 'pod/perldelta/bug-fixes/first.pod';
my $picked = "The picked fix.\n\nDetails also shipped.\n";
write_or_die($first, $picked);

my $release_draft = write_draft(@version)
    =~ s/The picked fix\./A release editor rewrote the picked fix./r;
write_or_die('pod/perldelta.pod', $release_draft);

tool_fails(qr/Text missing from 'pod\/perldelta\.pod' for:\s+\Q$first\E/,
    'an editorial rewrite requires explicit confirmation', '--record', @version);

my ($recorded_paths, $recorded_ok, $confirmation) =
    run_tool('--record', '--edited', $first, @version);

ok($recorded_ok, 'records the original fragment after a confirmed rewrite');
like($confirmation, qr/\AConfirming the edited note for '\Q$first\E'/,
    'shows the fragment whose rewrite was confirmed');
is($recorded_paths, "$first\n", 'lists the confirmed fragment');
like(slurp_or_die($record), qr/\A${header}edited   [0-9a-f]{64} \Q$first\E\n\z/,
    'records the editorial confirmation');

is(tool_ok('lists the fragments', '--list'), "$first\n",
    'a release record is not taken for a fragment');

remove($first);
commit('Record 5.45.12');

# A release without notes is recorded too.
my @empty = ('--version', '5.45.14');
my $empty_record = 'pod/perldelta/releases/5.45.14.txt';
write_draft(@empty);

is(tool_ok('records a release without notes', '--record', @empty), '',
    'has no fragments to list');
like(slurp_or_die($empty_record), qr/\A(?:#[^\n]*\n)+perldelta 5\.45\.14\n\z/,
    'the record names the release and nothing else');

write_or_die($empty_record, "perldelta 5.45.14\nincluded nonsense\n");
tool_fails(qr/\AMalformed release record '\Q$empty_record\E': included nonsense\n\z/,
    'refuses a record that it cannot read', '--record', @empty);

git('reset', '-q');
remove($empty_record);
write_or_die('pod/perldelta.pod', $release_draft);

# A fragment that outlives its release would be published a second time.
write_or_die($first, $picked);

tool_fails(qr/'\Q$first\E' matches a record in '\Q$record\E', and that release has no tag here/,
    'does not prune on the word of a record that has not shipped',
    '--prune-shipped', @version);
ok(-f $first, 'the fragment is kept');

git('tag', 'v5.45.12');
tool_fails(qr/'\Q$first\E' was recorded in v5\.45\.12\. Run --prune-shipped/,
    'a release tag shows that the record has shipped', '--check-shipped', @version);
remove($record);
write_draft(@next);
tool_fails(qr/'\Q$first\E' was recorded in v5\.45\.12\. Run --prune-shipped/,
    'finds an older reachable tag even if its ledger is absent from the checkout', '--check-shipped', @next);
git('checkout', '--', $record);
write_or_die('pod/perldelta.pod', $release_draft);
git('tag', '-d', 'v5.45.12');

# An archive and its committed record also identify a shipped note.
my $archive = 'pod/perl54512delta.pod';
write_or_die($archive, $release_draft =~ s/^perldelta -/perl54512delta -/mr);
write_or_die('pod/.gitignore', "/perl54513delta.pod\n");
git('add', '--', $archive, 'pod/.gitignore');
git('commit', '-qm', 'Archive 5.45.12');
remove('pod/perldelta.pod');

tool_fails(qr/'\Q$first\E' was recorded in v5\.45\.12\. Run --prune-shipped/,
    'finds a cherry-picked fragment even after its release text changed',
    '--check-shipped', @next);
tool_fails(qr/'\Q$first\E' was recorded in v5\.45\.12/,
    'does not assemble a note that has shipped', @next);
tool_ok('a preview does not consult the release records', '--stdout', @next);

# The same text under another path can be a new note, so it is only
# pointed out.
my $copy = 'pod/perldelta/bug-fixes/second.pod';
write_or_die($copy, $picked);

my $same_text = qr/\A'\Q$copy\E' has the text of '\Q$first\E', which v5\.45\.12 recorded\. If it is that note under a new name, remove it with --prune-shipped --renamed \Q$copy\E\.\n\z/;

tool_fails(qr/Unknown pending fragment in --renamed: pod\/perldelta\/bug-fixes\/none\.pod/,
    '--renamed has to name a pending fragment',
    '--prune-shipped', '--renamed', 'pod/perldelta/bug-fixes/none.pod', @next);

is(tool_warns($same_text, 'asks before pruning the same text under another path',
    '--prune-shipped', @next), "$first\n", 'prunes the fragment whose path matches too');
ok(!-e $first && -f $copy, 'the fragment under the other path remains');

tool_warns($same_text, 'the check points the copy out and passes', '--check-shipped', @next);

is(tool_ok('prunes a copy that was confirmed as renamed',
    '--prune-shipped', '--renamed', $copy, @next), "$copy\n", 'lists the renamed fragment');
ok(!-e $copy, 'the renamed fragment has gone');

# Notes that differ only in the release they expand to have the same text.
my $versioned = "This is new in {{DELTA_VERSION}}.\n";
my $earlier_record = 'pod/perldelta/releases/5.45.11.txt';
write_or_die($earlier_record, "perldelta 5.45.11\nincluded "
    . sha256_hex($versioned =~ s/\n\z//r) . " pod/perldelta/bug-fixes/versioned.pod\n");
git('add', '--', $earlier_record);
git('commit', '-qm', 'Record 5.45.11');
git('tag', 'v5.45.11');

my $again = 'pod/perldelta/bug-fixes/versioned-again.pod';
write_or_die($again, $versioned);
is(tool_warns(qr/\A'\Q$again\E' has the text of 'pod\/perldelta\/bug-fixes\/versioned\.pod', which v5\.45\.11 recorded/,
    'a new note with the text of an older one is not pruned', '--prune-shipped', @next),
    '', 'nothing was removed');
ok(-f $again, 'the new note remains');

tool_fails(qr/'\Q$again\E' in --renamed does not have the text of a note that was recorded under another name/,
    '--renamed is refused for a fragment that needs no confirmation',
    '--prune-shipped', '--renamed', $again, '--version', '5.44.3');
remove($again, $earlier_record);

# A development release's record does not account for a maint backport.
write_or_die($first, $picked);
tool_ok('development records do not block a maint point release',
    '--check-shipped', '--version', '5.44.3');

# The fragment that v5.45.12 recorded is corrected after it shipped.
commit('Add a note');
write_or_die($first, "The picked fix.\n\nA correction to the details.\n");
commit('Correct the note');

tool_warns(qr/'\Q$first\E' is a later version of the note that v5\.45\.12 recorded/,
    'points out a changed copy of a shipped note', '--check-shipped', @next);

my $unchanged = tool_warns(qr/is a later version of the note/,
    'prune leaves a changed fragment alone', '--prune-shipped', @next);
ok(!length $unchanged && -f $first, 'the changed fragment remains');

# Once the note has gone, its path is free for an unrelated one.
remove($first);
commit('Remove the shipped note');

write_or_die($first, "An unrelated note using the same path.\n");
tool_ok('an uncommitted note can reuse the path of a shipped one',
    '--check-shipped', @next);

commit('Add an unrelated note');
tool_ok('a committed note can reuse the path of a shipped one',
    '--check-shipped', @next);

# The record from 5.45.12 still applies to a later development series.
my @later = ('--version', '5.47.2');
write_draft(@later);
tool_ok('a note at a reused path can be recorded for a later release',
    '--record', @later);
git('reset', '-q');
remove('pod/perldelta.pod', 'pod/perldelta/releases/5.47.2.txt');

# Git can be missing, or it can refuse to read the checkout.
{
    local $ENV{GIT_DIR} = "$scratch/no-such-repository";

    tool_ok('a preview does not need Git', '--stdout', @next);
    tool_warns(qr/\AGit is not usable here/,
        'assembly carries on without the release tags', @next);
    tool_fails(qr/'git tag [^']+' failed/,
        'the release checks need the release tags', '--check-shipped', @next);
}

remove($first, 'pod/perldelta.pod');
commit('Start again');

# Before packaging, the release has to have a committed record.
my @audit = ('--version', '5.45.15');
my $audit_record = 'pod/perldelta/releases/5.45.15.txt';
my $audit_path = 'pod/perldelta/bug-fixes/audit.pod';
my $note = "C<audit_probe()> accepts a defined input value.\n";

write_or_die($audit_path, $note);
commit('Add a note');
write_draft(@audit);

tool_fails(qr/\Av5\.45\.15 has no release record '\Q$audit_record\E'\. Run --record/,
    'a release that was never recorded is refused', '--check-release', @audit);

tool_ok('records the release', '--record', @audit);
remove($audit_path);
tool_fails(qr/\ACommit '\Q$audit_record\E' before running the release checks\.\n\z/,
    'a record that is not committed is refused', '--check-release', @audit);
git('reset', '-q', '--', $audit_record);
git('config', 'status.showUntrackedFiles', 'no');
tool_fails(qr/\ACommit '\Q$audit_record\E' before running the release checks\.\n\z/,
    'an untracked ledger is refused even when Git status hides it', '--check-release', @audit);
git('config', '--unset', 'status.showUntrackedFiles');

my $recorded = commit('Record 5.45.15');
tool_ok('accepts a recorded release', '--check-release', @audit);

# Dropping a note together with its record must not go unnoticed.
my $final = slurp_or_die('pod/perldelta.pod');
write_or_die('pod/perldelta.pod', $final =~ s/^=item \*\n\nC<audit_probe\(\)>[^\n]*\n\n//mr);
write_or_die($audit_record, "perldelta 5.45.15\n");
commit('Lose a note and its record');

tool_fails(qr/\A'\Q$audit_path\E' was recorded for this release and its record has since been removed from '\Q$audit_record\E'\. Restore the record from commit [0-9a-f]{40}\.\n/,
    'finds a note that was dropped together with its record',
    '--check-release', @audit);

remove($audit_record);
commit('Lose the record');
tool_fails(qr/\Av5\.45\.15 has no release record/,
    'finds a record that was removed', '--check-release', @audit);

git('checkout', '-q', $recorded, '--', 'pod');
commit('Restore the release notes');
tool_ok('accepts the restored record', '--check-release', @audit);

# A recorded note can still be reworded, if that is confirmed.
write_or_die('pod/perldelta.pod', $final =~ s/a defined input value/an argument/r);
tool_fails(qr/The text of '\Q$audit_path\E' has changed since it was recorded/,
    'finds a recorded note that was changed', '--check-release', @audit);

tool_ok('a note can be confirmed after its fragment has gone',
    '--record', '--edited', $audit_path, @audit);
commit('Confirm the edit');
tool_ok('accepts the confirmed change', '--check-release', @audit);

git('tag', 'v5.45.15-RC1');
write_draft(@audit);
tool_ok('withdraws a previously recorded note', '--record', '--withdrawn', $audit_path, @audit);
like(slurp_or_die($audit_record), qr/^withdrawn [0-9a-f]{64} \Q$audit_path\E$/m,
    'the release keeps the withdrawn entry');
commit('Withdraw the note');
git('tag', 'v5.45.15');
tool_ok('accepts the committed withdrawal', '--check-release', @audit);
write_or_die($audit_path, $note);
tool_ok('the final tag takes precedence over the release candidate',
    '--check-shipped', '--version', '5.45.16');
remove($audit_path);

# A release without notes passes once its empty record is committed.
my @quiet = ('--version', '5.45.16');
write_draft(@quiet);
tool_ok('records a release without notes', '--record', @quiet);
commit('Record 5.45.16');
tool_ok('accepts a release without notes', '--check-release', @quiet);

# One change is reverted before the release, together with its note.
my @release = ('--version', '5.45.17');
my $reverted_path = 'pod/perldelta/bug-fixes/reverted.pod';
my $extra_path = 'pod/perldelta/bug-fixes/extra.pod';
my $kept_path = 'pod/perldelta/bug-fixes/kept.pod';

write_or_die($kept_path, "This change was kept.\n");
write_or_die($reverted_path, "This change was reverted.\n");
commit('Add two notes');

remove($reverted_path);
commit('Revert a change');

# Another note arrives after the draft was assembled, and is removed with
# the recorded one.
write_draft(@release);
tool_ok('records the assembled note', '--record', @release);

write_or_die($extra_path, "This note was missed.\n");
commit('Add a late note');

remove($kept_path, $extra_path);
my $unrecorded = qr/\A'\Q$extra_path\E' was removed with the notes for this release, but has no release record\. Restore it from Git blob [0-9a-f]{40}\.\n\z/;

tool_fails($unrecorded, 'finds an unrecorded note that is being removed',
    '--check-release', @release);

commit('Remove the fragments');
tool_fails($unrecorded,
    'finds an unrecorded note in the commit that removed the fragments, '
        . 'and does not question the reverted one',
    '--check-release', @release);

write_or_die($extra_path, "This note was missed.\n");
commit('Restore the late note');
tool_ok('accepts the release once the missed fragment is back',
    '--check-release', @release);

remove($extra_path);
commit('Withdraw the pending note before the next release');

my @maint = ('--version', '5.44.3');
my $previous_maint_record = 'pod/perldelta/releases/5.44.2.txt';
write_or_die($first, $picked);
write_or_die($previous_maint_record, "perldelta 5.44.2\nincluded "
    . sha256_hex($picked =~ s/\n\z//r) . " $first\n");
commit('Backport the note alongside a record of the unfinished release');
is(tool_ok('an older unshipped record does not permit pruning', '--prune-shipped', @maint),
    '', 'the backport remains pending');
write_draft('--empty', @maint);
write_or_die('pod/perldelta/releases/5.44.3.txt', "perldelta 5.44.3\n");
remove($first);
commit('Omit the backport while recording maint');
tool_fails(qr/'\Q$first\E' was removed with the notes for this release, but has no release record/,
    'the audit requires a maint record even when development published the note', '--check-release', @maint);
git('tag', 'v5.44.2');
tool_ok('a shipped record from this maint line accounts for the note', '--check-release', @maint);

my @merge = ('--version', '5.45.18');
my $merge_path = 'pod/perldelta/bug-fixes/merge.pod';
write_draft(@merge);
tool_ok('records an empty release on the first parent', '--record', @merge);
my $empty = commit('Record an empty release');
my $empty_tree = git('rev-parse', "${empty}^{tree}");

write_or_die($merge_path, "The release branch fixes a late problem.\n");
commit('Add a note on the release branch');
write_draft(@merge);
tool_ok('records the late note on the release branch', '--record', @merge);
remove($merge_path);
my $released_side = commit('Consume the late note');
my $other = git('commit-tree', $empty_tree, '-p', $empty, '-m', 'Advance first parent');
git('reset', '-q', '--hard', git('commit-tree', $empty_tree,
    '-p', $other, '-p', $released_side, '-m', 'Merge using the first parent record'));
tool_fails(qr/'\Q$merge_path\E' was recorded for this release and its record has since been removed/,
    'finds a recorded note lost when a merge keeps the first parent record', '--check-release', @merge);

my @resolution = ('--version', '5.45.19');
write_or_die($merge_path, "This fragment is still pending on both sides.\n");
my $both = commit('Add a pending note before the merge');
my $both_tree = git('rev-parse', "${both}^{tree}");
my $left = git('commit-tree', $both_tree, '-p', $both, '-m', 'One side');
my $right = git('commit-tree', $both_tree, '-p', $both, '-m', 'Other side');
write_draft('--empty', @resolution);
write_or_die('pod/perldelta/releases/5.45.19.txt', "perldelta 5.45.19\n");
remove($merge_path);
git('add', '-A', '--', 'pod');
git('reset', '-q', '--hard', git('commit-tree', git('write-tree'),
    '-p', $left, '-p', $right, '-m', 'Drop a note while recording in a merge'));
tool_fails(qr/'\Q$merge_path\E' was removed with the notes for this release, but has no release record/,
    'finds a fragment deleted by the merge itself', '--check-release', @resolution);

my @side_resolution = ('--version', '5.45.20');
my $before_add = git('rev-parse', 'HEAD');
my $before_tree = git('rev-parse', 'HEAD^{tree}');
my $first_parent = git('commit-tree', $before_tree, '-p', $before_add, '-m', 'Advance first parent');
write_or_die($merge_path, "Only the second parent has this late note.\n");
my $second_parent = commit('Add a note on the second parent');
git('reset', '-q', '--hard', $first_parent);
write_draft('--empty', @side_resolution);
write_or_die('pod/perldelta/releases/5.45.20.txt', "perldelta 5.45.20\n");
git('add', '-A', '--', 'pod');
git('reset', '-q', '--hard', git('commit-tree', git('write-tree'),
    '-p', $first_parent, '-p', $second_parent, '-m', 'Drop a note from the second parent'));
tool_fails(qr/'\Q$merge_path\E' was removed with the notes for this release, but has no release record/,
    'finds a note introduced on the second parent and dropped in the merge', '--check-release', @side_resolution);

my @updated_resolution = ('--version', '5.45.21');
make_path('pod/perldelta/bug-fixes');
write_or_die($merge_path, "The original note was incomplete.\n");
my $before_update = commit('Add the original note');
my $unchanged_parent = git('commit-tree', git('rev-parse', "${before_update}^{tree}"),
    '-p', $before_update, '-m', 'Keep the original note');
write_or_die($merge_path, "The revised note includes the full explanation.\n");
my $updated_parent = commit('Revise the original note');
write_draft(@updated_resolution);
tool_ok('records the updated note brought in by the merge', '--record', @updated_resolution);
remove($merge_path);
git('add', '-A', '--', 'pod');
git('reset', '-q', '--hard', git('commit-tree', git('write-tree'),
    '-p', $unchanged_parent, '-p', $updated_parent, '-m', 'Release the updated note in a merge'));
tool_ok('the merge consumes the revision without requiring the original text',
    '--check-release', @updated_resolution);

my @replacement_resolution = ('--version', '5.45.22');
make_path('pod/perldelta/bug-fixes');
write_or_die($merge_path, "A note was present before the two branches.\n");
my $before_replacement = commit('Add the note that one side removes');
remove($merge_path);
my $removed_parent = commit('Remove the note on the first parent');
git('reset', '-q', '--hard', $before_replacement);
write_or_die($merge_path, "A replacement note was written on the second parent.\n");
my $replaced_parent = commit('Replace the note on the second parent');
git('reset', '-q', '--hard', $removed_parent);
write_draft('--empty', @replacement_resolution);
write_or_die('pod/perldelta/releases/5.45.22.txt', "perldelta 5.45.22\n");
git('add', '-A', '--', 'pod');
git('reset', '-q', '--hard', git('commit-tree', git('write-tree'),
    '-p', $removed_parent, '-p', $replaced_parent, '-m', 'Drop the replacement while recording'));
tool_fails(qr/'\Q$merge_path\E' was removed with the notes for this release, but has no release record/,
    'finds a replacement dropped in the merge even if the original was deleted earlier',
    '--check-release', @replacement_resolution);

# A deliberately incomplete MANIFEST stops makerel right after the perldelta
# gate. The fixture never reaches the code that copies files for packaging.
my $release_dir = "$scratch/packages";
my @makerel = ('Porting/makerel', '-n', '-r', $release_dir);
write_or_die('MANIFEST', "missing-release-input\tStop after the release gate\n");
write_or_die('patchlevel.h', <<'HEADER');
#define PERL_REVISION       5
#define PERL_VERSION        45
#define PERL_SUBVERSION     23
HEADER

my $final_pod = <<'POD';
=head1 NAME

perldelta - what is new for perl v5.45.23

=head1 Acknowledgements

Thanks to the contributors.

=cut
POD
write_or_die('pod/perldelta/releases/5.45.23.txt', "perldelta 5.45.23\n");
my $final_file = 'pod/perldelta.pod';
write_or_die($final_file, $final_pod);
commit('Record the finished release');

my (undef, $packaged, $packaging_errors) = run_script(@makerel);
ok(!$packaged, 'the missing manifest input prevents packaging');
like($packaging_errors, qr/Can't make a release with MANIFEST files missing/,
    'a finalized perldelta reaches the manifest check');
unlike($packaging_errors, qr/Finish the perldelta/, 'the release gate accepts the finalized POD');

my $draft_marker = '=for comment makedelta ' . sha256_hex($final_pod) . "\n\n";
write_or_die($final_file, $draft_marker . $final_pod);
(undef, $packaged, $packaging_errors) = run_script(@makerel);
ok(!$packaged && $packaging_errors =~ /The perldelta has a draft digest/,
    'the release gate refuses to package a draft digest') or diag($packaging_errors);
tool_ok('finalizes a draft even when there are no issue references', '--link-issues');
is(slurp_or_die($final_file), $final_pod, 'finalizing a draft without links removes only the digest');

make_path('pod/perldelta/bug-fixes');
write_or_die($merge_path, "A pending note.\n");
git('add', '--', $merge_path);
my $unfinished = $final_pod =~ s/5\.45\.23/5.45.22/r;
$unfinished =~ s/Thanks to the contributors\./XXX/;
write_or_die($final_file, $unfinished);
(undef, $packaged, $packaging_errors) = run_script(@makerel);
ok(!$packaged && $packaging_errors =~ /Finish the perldelta before packaging/,
    'the release gate refuses to package an unfinished perldelta') or diag($packaging_errors);
like($packaging_errors, qr/Porting\/makedelta --check-release failed/,
    'reports a failure from the release audit');
like($packaging_errors, qr/Release-note fragments are still pending/, 'reports a pending fragment');
like($packaging_errors, qr/The perldelta NAME must describe version 5\.45\.23/,
    'reports the wrong NAME');
like($packaging_errors, qr/The perldelta contains template placeholders/, 'reports the placeholder');
unlike($packaging_errors, qr/The perldelta has no acknowledgements/,
    'recognizes a paragraph in Acknowledgements even when it is a placeholder');
write_or_die($final_file, $unfinished =~ s/\nXXX\n/\n/r);
(undef, $packaged, $packaging_errors) = run_script(@makerel, '--allow-draft');
ok(!$packaged && $packaging_errors =~ /Packaging a draft perldelta for testing/,
    '--allow-draft allows progress past the release gate') or diag($packaging_errors);
like($packaging_errors, qr/The perldelta has no acknowledgements\./, 'reports missing acknowledgements');
like($packaging_errors, qr/Can't make a release with MANIFEST files missing/,
    'a permitted draft reaches the manifest check');

# The source tags are on a branch that the maint checkout has not merged.
my $backports = "$scratch/backports";
make_path("$backports/Porting", "$backports/pod/perldelta/bug-fixes",
    "$backports/pod/perldelta/releases");
chdir $backports or die "Failed to enter '$backports': $!\n";
for my $file_spec (qw(Porting/makedelta Porting/pod_lib.pl pod/perldelta/base.pod.in)) {
    copy("$work/$file_spec", $file_spec)
        or die "Failed to copy '$work/$file_spec' to '$file_spec': $!\n";
}

write_or_die('pod/.gitignore', "/perl5443delta.pod\n");
write_or_die('patchlevel.h', <<'HEADER');
#define PERL_REVISION       5
#define PERL_VERSION        44
#define PERL_SUBVERSION     3
HEADER
git('init', '-q');
my $branch_point = commit('Start the backport fixture');

my $exact_path = 'pod/perldelta/bug-fixes/exact.pod';
my $adjusted_path = 'pod/perldelta/bug-fixes/adjusted.pod';
my $moved_from = 'pod/perldelta/bug-fixes/original-name.pod';
my $moved_to = 'pod/perldelta/bug-fixes/renamed.pod';
my $stable_path = 'pod/perldelta/bug-fixes/stable.pod';
my $maint_path = 'pod/perldelta/bug-fixes/maint-only.pod';
my $exact_text = 'An exact backport.';
my $original_text = 'A fix that uses the new API.';
my $adjusted_text = 'A fix adapted to the old API.';
my $moved_text = 'A fix whose file has a new name.';
my $stable_text = 'A fix first shipped in a stable release.';
my $maint_text = 'A note for this maint release.';
write_or_die($exact_path, "$exact_text\n");
write_or_die($adjusted_path, "$original_text\n");
write_or_die($moved_from, "$moved_text\n");
write_or_die($stable_path, "$stable_text\n");
my $source = commit('Add the notes on the source branch');

sub tag_record ($tag, @notes) {
    my ($release) = $tag =~ /\Av(\d+\.\d+\.\d+)/;
    write_or_die("pod/perldelta/releases/$release.txt", "perldelta $release\n"
        . join('', map { 'included ' . sha256_hex($_->[1]) . " $_->[0]\n" } @notes));
    commit("Record $tag");
    git('tag', $tag);
}

tag_record('v5.45.6', [$exact_path, $exact_text], [$adjusted_path, $original_text],
    [$moved_from, $moved_text]);
tag_record('v5.45.10', [$exact_path, $exact_text], [$adjusted_path, $adjusted_text]);
tag_record('v5.46.0', [$stable_path, $stable_text]);
tag_record('v5.42.2', [$maint_path, $maint_text]);
tag_record('v5.47.0-RC1', [$maint_path, $maint_text]);
git('checkout', '-q', '-b', 'fixture-maint', $branch_point);
git('cherry-pick', $source);
write_or_die($adjusted_path, "$adjusted_text\n");
git('mv', $moved_from, $moved_to);
write_or_die($maint_path, "$maint_text\n");
commit('Adapt the notes for maint');

my $preview = tool_warns(qr/renamed\.pod.*original-name\.pod.*--renamed/s,
    'warns when the source recorded the text under another name', '--stdout');
like($preview, qr/\Q$exact_text\E\n\nBackported from Perl 5\.45\.6\./,
    'names the earliest tagged release with the path and text');
like($preview, qr/\Q$adjusted_text\E\n\nBackported from Perl 5\.45\.6\./,
    'finds the earlier version in the backport history before the exact match');
like($preview, qr/\Q$stable_text\E\n\nBackported from Perl 5\.46\.0\./,
    'attributes a backport from a stable release');
unlike($preview, qr/\Q$moved_text\E\n\nBackported/, 'leaves a possible rename unannotated');
unlike($preview, qr/\Q$maint_text\E\n\nBackported/, 'ignores another maint line and release candidates');
my @confirm_rename = ('--renamed', $moved_to);
my $confirmed_preview = tool_ok('confirms the rename explicitly', '--stdout', @confirm_rename);
like($confirmed_preview, qr/\Q$moved_text\E\n\nBackported from Perl 5\.45\.6\./,
    'attributes the confirmed rename');
tool_fails(qr/does not have the text of a note that was recorded under another name/,
    'a note with no recorded source cannot be confirmed', '--stdout', '--renamed', $maint_path);

for my $version ('5.45.11', '5.46.0') {
    my $non_maint = tool_ok("previews $version with no backport lookup",
        '--stdout', '--version', $version);
    unlike($non_maint, qr/Backported from Perl/, "does not annotate $version");
}

git('checkout', '-q', '--detach', 'HEAD');
is(tool_ok('the target version identifies maint with a detached HEAD',
        '--stdout', @confirm_rename),
    $confirmed_preview, 'a detached preview uses the same source releases');
git('checkout', '-q', '-b', 'maint-5.44');
my $mismatch = qr/Branch 'maint-5\.44' is for Perl 5\.44, but the draft targets Perl 5\.45\.7/;
my $development = tool_warns($mismatch, 'warns about a mismatched maint branch and target',
    '--stdout', '--version', '5.45.7');
unlike($development, qr/Backported from Perl/, 'a maint branch does not annotate a development target');

my $upstream = "$scratch/perl5-tags.git";
git('clone', '-q', '--bare', '.', $upstream);
git('tag', '-d', qw(v5.45.6 v5.45.10 v5.46.0));
my $without_tags = tool_ok('previews silently without development and stable tags', '--stdout');
unlike($without_tags, qr/Backported from Perl/, 'leaves the preview unannotated when tags are absent');
git('remote', 'add', 'origin', "$scratch/missing-upstream.git");
tool_fails(qr/Fetching release tags from 'origin'.*Cannot check for backported release notes.*git fetch --tags origin/s,
    'reports the fetch failure and gives the retry command', @confirm_rename);
tool_fails(qr/$mismatch.*Fetching release tags from 'origin'.*git fetch --tags origin/s,
    'a maint branch refreshes tags even with a mismatched target', '--version', '5.45.7');
ok(!-e 'pod/perldelta.pod', 'a failed fetch leaves the draft alone');
git('fetch', '-q', '--no-tags', $upstream, 'refs/tags/v5.45.6:refs/tags/v5.45.6');
my $stale_preview = tool_ok('previews from the older local tag without fetching',
    '--stdout', @confirm_rename);
unlike($stale_preview, qr/\Q$stable_text\E\n\nBackported/, 'the stable source tag is still missing');
git('remote', 'set-url', 'origin', $upstream);
tool_warns(qr/Fetching release tags from 'origin'/,
    'in-place assembly refreshes release tags even when older tags exist', @confirm_rename);
is(slurp_or_die('pod/perldelta.pod'), $confirmed_preview,
    'the fetched tags give the same result as the local preview');
tool_ok('records the fragments with the annotations still in the draft', '--record');

chdir $root or die "Failed to enter '$root': $!\n";

done_testing();
