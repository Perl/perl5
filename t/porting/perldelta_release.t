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

for my $file_spec (qw(Porting/makedelta Porting/pod_lib.pl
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

chdir $root or die "Failed to enter '$root': $!\n";

done_testing();
