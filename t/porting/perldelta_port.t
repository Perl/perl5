#!perl
use v5.36;

# Moving notes that were written into pod/perldelta.pod to fragments, with
# "makedelta port". t/porting/perldelta.t covers assembling them.

BEGIN {
    @INC = '..' if -f '../TestInit.pm';
    unshift @INC, '.' if -f 'TestInit.pm';
}

use TestInit qw(T A);

use Cwd qw(abs_path getcwd);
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

# Run makedelta and return what it printed, whether it succeeded, and what
# it wrote to stderr.
sub run_tool (@args) {
    my ($output, $ok);

    my $errors = capture_stderr(sub {
        open my $in_fh, '-|', $perl, @include, 'Porting/makedelta', @args
            or die "Failed to start 'Porting/makedelta': $!\n";
        binmode $in_fh;

        local $/;
        $output = <$in_fh> // '';
        $output =~ s/\r\n/\n/g unless grep { $_ eq '--stdout' } @args;
        $ok = close $in_fh;
    });

    return ($output, $ok, $errors);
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
    my $errors = capture_stderr(sub {
        open my $in_fh, '-|', 'git', @args or die "Failed to start 'git @args': $!\n";
        $output = do { local $/; <$in_fh> // '' };
        close $in_fh or die "'git @args' failed with status $?\n$output";
    });

    $output =~ s/\r?\n\z//;
    return $output;
}

sub commit ($message) {
    git('add', '-A');
    git('commit', '-q', '-m', $message);
    return git('rev-parse', 'HEAD');
}

# Edit the document by hand, the way a change did before the fragments.
sub edit_delta ($code) {
    local $_ = slurp_or_die('pod/perldelta.pod');
    $code->();
    write_or_die('pod/perldelta.pod', $_);
}

sub fragment_is ($file_spec, $want, $name) {
    is(-f $file_spec ? slurp_or_die($file_spec) : undef, $want, $name);
}

# The fixtures create their own repository, so all they need from the host
# is the program.
skip_all('This test needs git') if $ENV{PERL_BUILD_PACKAGING}
    || !eval { git('--version') =~ /\Agit version/ };

delete @ENV{grep { /^GIT_/ } keys %ENV};
$ENV{GIT_CONFIG_NOSYSTEM} = 1;
$ENV{GIT_CONFIG_GLOBAL} = "$scratch/gitconfig";
write_or_die($ENV{GIT_CONFIG_GLOBAL}, '');
$ENV{$_} = 'Perldelta fixture' for qw(GIT_AUTHOR_NAME GIT_COMMITTER_NAME);
$ENV{$_} = 'fixture@example.invalid' for qw(GIT_AUTHOR_EMAIL GIT_COMMITTER_EMAIL);
$ENV{GIT_EDITOR} = 'true';

my $work = "$scratch/work";
make_path("$work/pod");
chdir $work or die "Failed to enter '$work': $!\n";

git('init', '-q');
git('symbolic-ref', 'HEAD', 'refs/heads/blead');

# Blead starts with a perldelta that was written by hand from the old
# template, placeholders included.
write_or_die('pod/perldelta.pod', <<'POD');
=encoding utf8

=head1 NAME

perldelta - what is new for perl v5.45.12

=head1 DESCRIPTION

This document describes differences between the 5.45.11 release and the 5.45.12
release.

=head1 Core Enhancements

XXX New core language features go here.

[ List each enhancement as a =head2 entry ]

=head1 Documentation

=head2 Changes to Existing Documentation

XXX Changes which significantly change existing files in F<pod/> go here.

=head3 L<XXX>

=over 4

=item *

XXX Description of the change here

=back

=head3 L<perlfunc>

=over 4

=item *

A perlfunc change.

=back

=head1 Configuration and Compilation

XXX Changes to F<Configure> go here.

=over 4

=item *

XXX

=back

=head1 Platform Support

=head2 Platform-Specific Notes

=over 4

=item XXX-some-platform

XXX

=item Windows

A Windows change.

=back

=head1 Selected Bug Fixes

=over 4

=item *

An existing fix.

=item *

XXX

=back

=head1 Acknowledgements

XXX Generate this with:

  perl Porting/acknowledgements.pl v5.45.11..HEAD

=cut
POD

write_or_die('patchlevel.h', <<'HEADER');
#define PERL_REVISION       5
#define PERL_VERSION        45
#define PERL_SUBVERSION     12
HEADER

my $by_hand = commit('The perldelta before the fragments');

# A branch from that time adds its notes to the document.
git('checkout', '-q', '-b', 'old-topic');
edit_delta(sub {
    s/^An existing fix\.\n\n\K/=item *\n\nA ported fix for C<foo()>.  [GH #4321]\n\n/m or die;
    s/^=item \*\n\nXXX\n\n\K(?==back\n\n=head1 Platform)/F<Configure> probes for the new thing.\n\n/m
        or die;
});
my $old_notes = commit('Fix things (#777)');

edit_delta(sub { s/^An existing fix\./An existing fix, corrected./m or die });
my $old_correction = commit('Correct a note');

# Blead moves to fragments in the meantime.
git('checkout', '-q', 'blead');
make_path('Porting', map { "pod/perldelta/$_" } qw(
    bug-fixes configuration core-enhancements documentation-updated
    platforms-changed
));

for my $file_spec (qw(Porting/makedelta Porting/pod_lib.pl
                      Porting/perldelta_template.pod pod/perldelta/base.pod.in)) {
    copy("$root/$file_spec", $file_spec)
        or die "Failed to copy '$root/$file_spec' to '$file_spec': $!\n";
}

write_or_die('pod/.gitignore', "/perl54512delta.pod\n");
write_or_die('pod/perldelta/bug-fixes/existing.pod', "An existing fix.\n");
write_or_die('pod/perldelta/documentation-updated/perlfunc.pod',
    "=head3 L<perlfunc>\n\nA perlfunc change.\n");
write_or_die('pod/perldelta/platforms-changed/windows.pod',
    "=item Windows\n\nA Windows change.\n");

unlink 'pod/perldelta.pod' or die "Failed to unlink 'pod/perldelta.pod': $!\n";
tool_ok('assembles the converted document', 'assemble');
my $assembled = slurp_or_die('pod/perldelta.pod');

{
    my $delta = slurp_or_die('pod/perldelta.pod');
    my $fragment_only = 'pod/perldelta/bug-fixes/arbitrary-name.pod';
    my $duplicate = 'pod/perldelta/bug-fixes/another-name.pod';
    write_or_die($fragment_only, "A fix added only as a fragment.\n");
    write_or_die($duplicate, "A fix added only\nas a fragment.\n");
    edit_delta(sub {
        s/\A=for comment makedelta \w+\n\n// or die "missing draft marker";
        s/An existing fix\./An existing\nfix.\n\n=item *\n\nA fix added only to the draft./
            or die "missing draft note";
    });
    my $edited = slurp_or_die('pod/perldelta.pod');
    my $report = tool_ok('previews the union of draft and fragments', 'convert', '--dry-run');
    like($report, qr/^duplicate .*arbitrary-name\.pod \(same as .*another-name\.pod\)$/m,
        'reports duplicates even when filenames and prose wrapping differ');
    my ($added) = $report =~ /^add (.+\.pod)$/m;
    ok(defined($added), 'suggests a path for the draft-only note');
    my @additions = $report =~ /^add /mg;
    is(scalar @additions, 1, 'does not import the rewrapped existing note');
    is(slurp_or_die('pod/perldelta.pod'), $edited, 'preview leaves the draft alone');
    ok(defined($added) && !-e $added, 'preview leaves the fragment directory alone');
    is(tool_ok('previews the same inputs again', 'convert', '--dry-run'), $report,
        'suggests the same filename on repeat');

    tool_ok('imports the union without a confirmation step', 'convert');
    ok(-f $duplicate && !-e $fragment_only, 'keeps one of the arbitrary filenames');
    fragment_is($added, "A fix added only to the draft.\n", 'writes the draft-only note');
    my $assembled = slurp_or_die('pod/perldelta.pod');
    like($assembled, qr/A fix added only\s+as a fragment\./, 'contains the fragment-only note');
    like($assembled, qr/A fix added only to the draft\./, 'contains the draft-only note');
    is(tool_ok('previews the regenerated union', 'convert', '--dry-run'),
        "No new fragments.\n", 'reassembly does not produce further additions');
    is(tool_ok('reimports the regenerated union', 'convert'),
        "No new fragments.\n", 'a second import has no changes');
    is(slurp_or_die('pod/perldelta.pod'), $assembled, 'the draft is unchanged');

    unlink $duplicate, $added or die $!;
    write_or_die('pod/perldelta.pod', $delta);
}

{
    my $delta = slurp_or_die('pod/perldelta.pod');
    edit_delta(sub {
        s/\A=for comment makedelta \w+\n\n// or die "missing draft marker";
        s/A Windows change\./An earlier Windows change.\n\nA Windows change.\n\nAnother Windows change./
            or die "missing platform note";
    });
    my $report = tool_ok('previews an addition under a shared heading', 'convert', '--dry-run');
    like($report, qr/=item Windows\n\nAn earlier Windows change\./,
        'proposes the text before the existing body on its own');
    like($report, qr/=item Windows\n\nAnother Windows change\./,
        'proposes the text after the existing body on its own');
    unlike($report, qr/^A Windows change\./m, 'does not copy the existing body');
    edit_delta(sub {
        s/A Windows change\./An edited Windows change./
            or die "missing platform note";
    });
    tool_fails(qr/Review before importing:.*An edited Windows change\./s,
        'reports a changed shared heading for review', 'convert', '--dry-run');
    write_or_die('pod/perldelta.pod', $delta);
}

my $converted = commit('Move the notes to fragments');

# Edits to a draft saved in a file, compared with that file.
{
    my $delta = slurp_or_die('pod/perldelta.pod');
    my $existing = 'pod/perldelta/bug-fixes/existing.pod';
    my $added = 'pod/perldelta/bug-fixes/added-while-editing.pod';
    my $pending = 'pod/perldelta/bug-fixes/pending-refresh.pod';

    # The saved draft includes a fragment that the checked-in one lacks.
    write_or_die($pending, "Present in the baseline but not yet in the checked-in draft.\n");
    my $baseline = tool_ok('takes a baseline snapshot', 'assemble', '--stdout');
    isnt($baseline, $delta, 'the assembled baseline is newer than the checked-in draft');
    write_or_die('baseline.pod', $baseline);
    write_or_die('pod/perldelta.pod', $baseline);

    # Someone else adds a fragment while the draft is being edited.
    write_or_die($added, "Added independently as a fragment.\n");


    # --- A staged draft is left alone ---

    edit_delta(sub {
        s/An existing fix\./A corrected fix./ or die "missing draft note";
    });
    git('add', '--', 'pod/perldelta.pod');

    tool_fails(qr/has staged changes or conflicts/,
        'refuses a staged draft edit before changing any fragments',
        'import', '--baseline', 'baseline.pod');
    fragment_is($existing, "An existing fix.\n", 'the fragment was not changed');

    git('restore', '--staged', '--', 'pod/perldelta.pod');


    # --- A successful import ---

    tool_ok('imports edits relative to the baseline', 'import', '--baseline', 'baseline.pod');

    fragment_is($existing, "A corrected fix.\n", 'an edit keeps the original filename');
    is(slurp_or_die('pod/perldelta.pod'), $delta, 'restores the checked-in draft');
    is(git('status', '--porcelain', '--', 'pod/perldelta.pod'), '',
        'leaves no draft change to include in a pull request');

    my $preview = tool_ok('assembles the result after restoring the checked-in draft',
        'assemble', '--stdout');
    like($preview, qr/Added independently as a fragment\./,
        'preserves an addition made while the draft was being edited');

    tool_ok('retries the completed import', 'import', '--baseline', 'baseline.pod');


    # --- Edits that no longer match their fragment ---

    write_or_die('pod/perldelta.pod', $baseline);
    edit_delta(sub {
        s/An existing fix\./A different edit from the baseline./ or die "missing draft note";
    });
    my $edited = slurp_or_die('pod/perldelta.pod');
    tool_fails(qr/Cannot identify an unchanged fragment.*An existing fix\./s,
        'reports divergent edits before writing', 'import', '--baseline', 'baseline.pod');
    fragment_is($existing, "A corrected fix.\n", 'does not overwrite a concurrent edit');
    is(slurp_or_die('pod/perldelta.pod'), $edited, 'leaves the edited draft available');


    # --- Drafts that did not start from the baseline, or cannot be placed ---

    my $different_digest = '0' x 64;
    edit_delta(sub {
        s/\A=for comment makedelta \w+/=for comment makedelta $different_digest/
            or die "missing draft marker";
    });
    tool_fails(qr/does not have the marker from 'baseline\.pod'/,
        'requires the baseline for the specific edited snapshot',
        'import', '--baseline', 'baseline.pod');

    write_or_die('pod/perldelta.pod', $baseline);
    edit_delta(sub {
        s/^=back$/=back\nDo not discard this text./m or die "missing list end";
    });
    $edited = slurp_or_die('pod/perldelta.pod');
    tool_fails(qr/Review before importing:.*Do not discard this text\./s,
        'reports prose attached to a POD control line before restoring the draft',
        'import', '--baseline', 'baseline.pod');
    is(slurp_or_die('pod/perldelta.pod'), $edited, 'keeps the misplaced prose');


    # --- A note whose fragment uses a template variable ---

    write_or_die($existing, 'A fix in {{DELTA_VERSION}}.' . "\n");
    $baseline = tool_ok('takes a snapshot with an expanded version', 'assemble', '--stdout');
    write_or_die('baseline.pod', $baseline);
    write_or_die('pod/perldelta.pod', $baseline);
    edit_delta(sub {
        s/A fix in 5\.45\.12\./A corrected fix in 5.45.12./ or die "missing versioned note";
    });
    tool_fails(qr/preserve its template variables/,
        'directs the editor to the source of a versioned note',
        'import', '--baseline', 'baseline.pod');
    fragment_is($existing, 'A fix in {{DELTA_VERSION}}.' . "\n",
        'preserves the unexpanded fragment');


    # Put the fixture back for the later tests.
    write_or_die($existing, "An existing fix.\n");
    unlink $added, $pending, 'baseline.pod' or die $!;
    write_or_die('pod/perldelta.pod', $delta);
}

# Someone who does not know about fragments edits the assembled draft, as
# they did before. The marker line tells import where the edits started.
{
    my $delta = slurp_or_die('pod/perldelta.pod');
    my $existing = 'pod/perldelta/bug-fixes/existing.pod';
    git('checkout', '-q', '-b', 'habit-topic');

    is(tool_ok('accepts an unedited draft', 'import'),
        "'pod/perldelta.pod' has no edits to import.\n", 'has nothing to import');


    # --- Uncommitted edits to the checked-in draft ---

    edit_delta(sub { s/An existing fix\./An existing fix, edited in place./ or die });
    my $edited = slurp_or_die('pod/perldelta.pod');

    my $output = tool_ok('imports uncommitted edits to the checked-in draft', 'import');

    like($output, qr/^Comparing with the draft in [0-9a-f]+\.$/m,
        'finds the starting draft from its marker');
    fragment_is($existing, "An existing fix, edited in place.\n", 'moves the edit to its fragment');
    is(slurp_or_die('pod/perldelta.pod'), $delta, 'restores the checked-in draft');

    # The edited draft survives, outside anything a commit or a clean reaches.
    my ($saved) = $output =~ /^saved the edited draft as (.+)$/m;
    ok(defined $saved && -f $saved && slurp_or_die($saved) eq $edited,
        'keeps a copy of the edited draft');
    is(git('status', '--porcelain', '--untracked-files=all'), ' M ' . $existing,
        'keeps the copy out of the working tree');

    git('checkout', '-q', '--', $existing);


    # --- Edits that went in with a commit before anyone noticed ---

    my $start = git('rev-parse', 'HEAD');
    edit_delta(sub { s/An existing fix\./An existing fix, committed./ or die });
    commit('A change that also edits the draft');

    $output = tool_ok('imports edits that were committed', 'import');

    like($output, qr{^restored pod/perldelta\.pod from [0-9a-f]+ and staged it$}m,
        'restores the draft from before the edits');
    fragment_is($existing, "An existing fix, committed.\n", 'moves the committed edit');
    is(slurp_or_die('pod/perldelta.pod'), $delta, 'puts back the unedited draft');
    is(git('diff', '--cached', '--name-only'), "pod/perldelta.pod\n$existing",
        'stages the restored draft and fragment together');

    commit('Move the note to its fragment');
    is(git('diff', '--name-only', $start, 'HEAD', '--', 'pod/perldelta.pod'), '',
        'the branch no longer changes the draft');

    my $after_edit = git('rev-parse', 'HEAD');
    edit_delta(sub {
        s/An existing fix\.\n\n/An existing fix.\n\n=item *\n\nA new review note.\n\n/
            or die "missing draft note";
    });
    commit('Add a new note directly to the draft');
    $output = tool_ok('imports a new note that was committed', 'import');
    my ($added_path) = $output =~ /^added (pod\/perldelta\/bug-fixes\/[^\n]+)$/m;
    is(git('diff', '--cached', '--name-only'),
        "pod/perldelta.pod\n$added_path", 'stages the new fragment with the draft restoration');
    git('reset', '-q', '--hard', $after_edit);
    git('clean', '-q', '-fd', '--', 'pod/perldelta');


    # --- A fragment that changed after the draft was assembled ---

    # The draft now predates the fragment. An edit to the old text cannot
    # be matched with the fragment, so nothing is written.
    edit_delta(sub { s/An existing fix\./An existing fix, again./ or die });
    $edited = slurp_or_die('pod/perldelta.pod');

    tool_fails(qr/Cannot identify an unchanged fragment/,
        'refuses an edit to a note whose fragment changed since the draft was assembled',
        'import');

    fragment_is($existing, "An existing fix, committed.\n", 'leaves the newer fragment alone');
    is(slurp_or_die('pod/perldelta.pod'), $edited, 'leaves the edited draft in place');

    git('checkout', '-q', '--', 'pod/perldelta.pod');


    # --- A named starting commit ---

    edit_delta(sub { s/A Windows change\./A Windows change, edited./ or die });
    commit('First edit');
    edit_delta(sub { s/^A perlfunc change\./A perlfunc change, edited./m or die });
    commit('Second edit');

    tool_ok('imports edits since a named commit', 'import', '--baseline', 'HEAD~2');

    fragment_is('pod/perldelta/platforms-changed/windows.pod',
        "=item Windows\n\nA Windows change, edited.\n", 'imports the first edit');
    fragment_is('pod/perldelta/documentation-updated/perlfunc.pod',
        "=head3 L<perlfunc>\n\nA perlfunc change, edited.\n", 'imports the second edit');
    is(slurp_or_die('pod/perldelta.pod'), $delta, 'restores the draft of the named commit');

    commit('Move the edits to fragments');


    # --- A draft refreshed in place, then edited ---

    write_or_die('pod/perldelta/bug-fixes/later.pod', "A later fix.\n");
    commit('Add a later fragment');
    tool_ok('refreshes the draft in place', 'assemble');
    edit_delta(sub { s/A later fix\./A later fix, edited./ or die });

    tool_ok('imports edits to a draft refreshed in place', 'import');

    fragment_is('pod/perldelta/bug-fixes/later.pod', "A later fix, edited.\n",
        'imports the edit to the refreshed draft');
    is(slurp_or_die('pod/perldelta.pod'), $delta, 'restores the committed draft, not the refresh');


    # --- Drafts that import cannot place, and convert refuses ---

    edit_delta(sub {
        s/\A=for comment makedelta \w+\n\n// or die "missing draft marker";
        s/A perlfunc change\./A perlfunc change without a marker./ or die;
    });
    tool_fails(qr/no makedelta marker line.*--baseline REV/s,
        'asks for the starting commit when the marker is gone', 'import');
    tool_fails(qr/assembled draft with edits/,
        'convert refuses a draft whose marker was removed', 'convert');

    edit_delta(sub {
        s/A perlfunc change without a marker\./A perlfunc change./ or die;
        s/An existing fix\./An existing fix.\n\n=item *\n\nA new note without a marker./ or die;
    });
    tool_ok('imports a markerless edit against a named commit', 'import', '--baseline', 'HEAD');
    is(slurp_or_die('pod/perldelta.pod'), $delta, 'puts back the draft after importing without a marker');
    my $preview = tool_ok('assembles the recovered note', 'assemble', '--stdout');
    like($preview, qr/A new note without a marker\./, 'preserves the markerless addition');

    edit_delta(sub { s/A perlfunc change\./A converted change./ or die });
    tool_fails(qr/assembled draft with edits.*makedelta import/s,
        'convert refuses an edited assembled draft', 'convert');


    # Leave blead as the later tests expect it.
    git('checkout', '-q', '-f', 'blead');
    git('clean', '-q', '-fd', '--', 'pod/perldelta');
    git('branch', '-q', '-D', 'habit-topic');
}

{
    my $delta = slurp_or_die('pod/perldelta.pod');
    edit_delta(sub {
        s/An existing fix\./An existing fix.\n\n=item *\n\nXXX An unfinished fix./
            or die "missing draft note";
    });
    my $report = tool_fails(qr/Review before importing:.*XXX An unfinished fix\./s,
        'reports a fragment the assembler would reject', 'import', '--dry-run');
    unlike($report, qr/^add /m, 'does not propose the unfinished fragment');
    write_or_die('pod/perldelta.pod', $delta);

    edit_delta(sub {
        s/=head1 Reporting Bugs/=head1 Security\n\n=head2 Heading without a body\n\n=head1 Reporting Bugs/
            or die "missing Reporting Bugs heading";
    });
    my $edited = slurp_or_die('pod/perldelta.pod');
    tool_fails(qr/Review before importing:.*Heading without a body/s,
        'reports an empty heading before rewriting the draft', 'import');
    is(slurp_or_die('pod/perldelta.pod'), $edited, 'keeps the unplaced heading in the draft');
    write_or_die('pod/perldelta.pod', $delta);

    edit_delta(sub {
        s/=head3 L<perlfunc>/=head3 L<perlvar>\n\n=head3 L<perlfunc>/
            or die "missing perlfunc group";
    });
    tool_fails(qr/Review before importing:.*=head3 L<perlvar>/s,
        'reports an empty heading for a group of bullets', 'import');
    write_or_die('pod/perldelta.pod', $delta);

    edit_delta(sub {
        s/An existing fix\./A reworded fix.\n\n=item *\n\nAn unrelated new fix./
            or die "missing draft note";
    });
    $edited = slurp_or_die('pod/perldelta.pod');
    $report = tool_fails(qr/Cannot pair changed bug-fixes notes.*Edit the affected fragments directly/s,
        'explains how to separate an ambiguous edit from a new note', 'import', '--dry-run');
    unlike($report, qr/^(?:add|replace|remove) /m, 'does not print an invalid plan');
    is(slurp_or_die('pod/perldelta.pod'), $edited, 'leaves both draft edits available');
    write_or_die('pod/perldelta.pod', $delta);
}
# From a checkout of blead, a branch name ports what that branch added.
my $ported = tool_ok('ports the notes of an older branch', 'port', 'old-topic');

like($ported, qr/\AComparing old-topic with blead, which it left at [0-9a-f]+\.\n/,
    'says which blead it compared with');
like($ported, qr{^added    pod/perldelta/bug-fixes/4321-ported-fix-foo\.pod$}m,
    'names a fragment after the issue in its text');
like($ported, qr{^added    pod/perldelta/configuration/777-configure-probes-new-thing\.pod$}m,
    'falls back on the issue in the commit message, and drops a placeholder');
like($ported, qr{^changed  pod/perldelta/bug-fixes/existing\.pod$}m,
    'maps an edited note to its fragment');
unlike($ported, qr/^restored/m, 'leaves a document that the branch did not edit');

fragment_is('pod/perldelta/bug-fixes/4321-ported-fix-foo.pod',
    "A ported fix for C<foo()>.  [GH #4321]\n", 'the fragment holds the text of the item');
fragment_is('pod/perldelta/bug-fixes/existing.pod',
    "An existing fix, corrected.\n", 'the existing fragment has the new text');
is(git('status', '--porcelain', '--', 'pod/perldelta'), join("\n",
    'A  pod/perldelta/bug-fixes/4321-ported-fix-foo.pod',
    'M  pod/perldelta/bug-fixes/existing.pod',
    'A  pod/perldelta/configuration/777-configure-probes-new-thing.pod'),
    'the result is staged');

like(tool_ok('porting again finds nothing new', 'port', 'old-topic'),
    qr/^present  .*4321-ported-fix-foo\.pod$/m, 'a ported note is not written twice');

git('reset', '-q', '--hard');
git('clean', '-q', '-fd');

# An explicit revision or range ports just those commits.
tool_fails(qr/\ACannot resolve 'unknown-fixture-revision' to a commit\.\n\z/,
    'reports an invalid revision', 'port', 'unknown-fixture-revision');
like(tool_ok('ports one commit', 'port', $old_correction),
    qr{\Achanged  pod/perldelta/bug-fixes/existing\.pod\n}, 'a revision means its own changes');
git('reset', '-q', '--hard');

like(tool_ok('ports a range', 'port', "$by_hand..$old_notes"),
    qr{\Aadded    [^\n]+\nadded    [^\n]+\nThe changes are staged}, 'a range leaves out later commits');
git('reset', '-q', '--hard');
git('clean', '-q', '-fd');

# A topic branch that edits the assembled document out of habit.
git('checkout', '-q', '-b', 'topic');

my $detailed = join "\n\n", 'A fix with details.', '    my $code = 1;',
    '=over 4', '=item *', 'A nested point.', '=back', 'Treat C<XXX> as a literal tag.';

edit_delta(sub {
    s/^An existing fix\.\n\n\K/=item *\n\n$detailed\n\n/m or die;
    s/^A Windows change\.\n\n\K/A second Windows change.\n\n=item VMS\n\nA VMS change.\n\n/m or die;
    s/^A perlfunc change\.\n\n\K/=item *\n\nAnother perlfunc change.\n\n/m or die;
});
commit('Add notes by hand');

edit_delta(sub {
    s/^(?==head1 Documentation)/=head1 Core Enhancements\n\n=head2 A new feature\n\nIt does things.\n\n/m
        or die;
    s/^(?==head3 L<perlfunc>)/=head3 L<perlop>\n\n=over 4\n\n=item *\n\nA perlop change.\n\n=back\n\n/m
        or die;
});

# With no argument the branch is compared with blead, uncommitted edits
# included.
$ported = tool_ok('ports the notes of the current branch', 'port');

like($ported, qr/\AComparing HEAD with blead, /, 'finds blead by itself');
like($ported, qr/^restored pod\/perldelta\.pod$/m, 'puts the assembled document back');
is(slurp_or_die('pod/perldelta.pod'), $assembled, 'the document is the one from blead');

fragment_is('pod/perldelta/bug-fixes/fix-details.pod', "$detailed\n",
    'keeps the paragraphs, code and nested list of a note');
fragment_is('pod/perldelta/platforms-changed/windows-second-change.pod',
    "=item Windows\n\nA second Windows change.\n",
    'a paragraph added to a platform becomes a fragment for that platform');
fragment_is('pod/perldelta/platforms-changed/vms-change.pod',
    "=item VMS\n\nA VMS change.\n", 'a new platform keeps its name');
fragment_is('pod/perldelta/documentation-updated/perlfunc-another-change.pod',
    "=head3 L<perlfunc>\n\nAnother perlfunc change.\n",
    'a note for a manual page keeps its heading');
fragment_is('pod/perldelta/documentation-updated/perlop-change.pod',
    "=head3 L<perlop>\n\nA perlop change.\n", 'a new manual page gets a heading');
fragment_is('pod/perldelta/core-enhancements/new-feature-things.pod',
    "=head2 A new feature\n\nIt does things.\n", 'a titled note keeps its title');

# Assembling the fragments gives back what was written by hand.
my $reassembled = tool_ok('assembles the ported notes', 'assemble', '--stdout');
like($reassembled, qr/^=item Windows\n\nA second Windows change\.\n\nA Windows change\.\n\n=back/m,
    'the platform notes share an item again');
like($reassembled, qr/^=head3 L<perlfunc>\n\n=over 4\n\n=item \*\n\nA(?:nother)? perlfunc change\.\n\n=item \*\n\nA(?:nother)? perlfunc change\.\n\n=back/m,
    'the notes for a manual page share a list again');
like($reassembled, qr/\Q$detailed\E/, 'the detailed note is assembled whole');

commit('Notes as fragments');

# A removed note takes its fragment with it.
edit_delta(sub { s/^=item \*\n\nAn existing fix\.\n\n//m or die });
like(tool_ok('ports a removal', 'port'),
    qr{^removed  pod/perldelta/bug-fixes/existing\.pod$}m, 'removes the fragment of a removed note');
ok(!-e 'pod/perldelta/bug-fixes/existing.pod', 'the fragment has gone');
git('reset', '-q', '--hard');

# The commit at HEAD can be amended in place.
edit_delta(sub { s/^An existing fix\.\n\n\K/=item *\n\nA fix to amend.\n\n/m or die });
commit('A fix with a note written by hand');

like(tool_ok('amends the commit', 'port', 'HEAD', '--amend'),
    qr/^Amended the commit\.$/m, 'reports the amended commit');
is(git('show', '--format=', '--name-only', 'HEAD'), 'pod/perldelta/bug-fixes/fix-amend.pod',
    'the commit now adds a fragment and leaves the document alone');
is(git('status', '--porcelain'), '', 'nothing is left to commit');

edit_delta(sub { s/^An existing fix\.\n\n\K/=item *\n\nA note already moved by hand.\n\n/m or die });
commit('A fix with a locally ported note');
my $moved = 'pod/perldelta/bug-fixes/already-moved.pod';
write_or_die($moved, "A note already moved by hand.\n");
like(tool_ok('amends with a matching untracked fragment', 'port', 'HEAD', '--amend'),
    qr/^present  \Q$moved\E$/m, 'uses the working copy of the fragment');
is(git('show', '--format=', '--name-only', 'HEAD'), $moved,
    'the matching fragment is part of the amended commit');
is(git('status', '--porcelain'), '', 'the matching fragment is tracked');

my $before_markup = git('rev-parse', 'HEAD');
edit_delta(sub {
    s/^An existing fix\.\n\n/=begin html\n\nAn existing fix.\n\n=end html\n\n/m or die;
});
tool_ok('ports a change in the directives inside a note', 'port');
fragment_is('pod/perldelta/bug-fixes/existing.pod',
    "=begin html\n\nAn existing fix.\n\n=end html\n",
    'the fragment keeps the changed markup');
write_or_die('pod/perldelta.pod', tool_ok('assembles the note with its raw target', 'assemble', '--stdout'));
commit('Assemble the note with the raw target');
edit_delta(sub { s/An existing fix\.\n\n=end html/An  existing fix.\n\n\n=end html/ or die });
commit('Adjust only the raw target whitespace');
tool_ok('ports a whitespace-only change inside a raw target', 'port', 'HEAD');
fragment_is('pod/perldelta/bug-fixes/existing.pod',
    "=begin html\n\nAn  existing fix.\n\n\n=end html\n",
    'spaces and blank lines inside the raw target survive');
git('reset', '-q', '--hard', $before_markup);

edit_delta(sub {
    s/^An existing fix\.\n\n\K/=item *\n\n[List::Util] Preserve input order.\n\n/m or die;
});
tool_ok('ports a note beginning with a bracketed module name', 'port');
fragment_is('pod/perldelta/bug-fixes/list-util-preserve-input.pod',
    "[List::Util] Preserve input order.\n", 'the note is distinct from a legacy placeholder');
git('reset', '-q', '--hard');

edit_delta(sub { s/^An existing fix\.\n\n\K/=item *\n\nAn index-only note.\n\n/m or die });
git('add', '--', 'pod/perldelta.pod');
write_or_die('pod/perldelta.pod', $assembled);
tool_fails(qr/has staged changes that differ from the working copy/,
    'refuses to overwrite a note present only in the index', 'port');
like(git('show', ':pod/perldelta.pod'), qr/^An index-only note\.$/m,
    'the note is still staged');
git('reset', '-q', '--hard');

# A malformed POD control paragraph can still contain a note to preserve.
edit_delta(sub {
    s/^=back$/=back\nDo not discard this text./m or die "missing list end";
});
my $attached_prose = slurp_or_die('pod/perldelta.pod');
tool_fails(qr/Not ported:.*Do not discard this text\./s,
    'reports prose attached to a POD control line before restoring the draft', 'port');
is(slurp_or_die('pod/perldelta.pod'), $attached_prose, 'keeps the misplaced prose');
is(git('diff', '--cached', '--name-only'), '', 'stages nothing for the misplaced prose');
git('reset', '-q', '--hard');

# Text that is not a note of a known section cannot be placed.
edit_delta(sub {
    s/^An existing fix\.\n\n\K/=item *\n\nA fix that can be placed.\n\n/m or die;
    s/^(?==head1 Selected Bug Fixes)/=head1 Surprises\n\nThis belongs to no section.\n\n=for html <p>Extra release information.<\/p>\n\n/m or die;
});
my $edited = slurp_or_die('pod/perldelta.pod');

$ported = tool_fails(qr/\ANot ported:\n\nThis added text, which is not a note of a section that takes fragments:\n\n=head1 Surprises\n\n.*This belongs to no section\.\n\n.*=for html <p>Extra release information\.<\/p>\n\nAdd these by hand\. 'pod\/perldelta\.pod' was left as it is\.\n\z/s,
    'reports text that it cannot place', 'port');
like($ported, qr{^added    pod/perldelta/bug-fixes/fix-placed\.pod$}m,
    'ports what it can place');
is(slurp_or_die('pod/perldelta.pod'), $edited, 'keeps the document until the rest is placed');

git('reset', '-q', '--hard');
git('clean', '-q', '-fd');

# Blead gains a note at the place where the old branch added its own, so
# applying the old commit stops on a conflict in the document.
git('checkout', '-q', '-b', 'converted-topic', $converted);
edit_delta(sub { s/^An existing fix\.\n\n\K/=item *\n\nA topic-only fix.\n\n/m or die });
commit('Edit the draft after conversion');

git('checkout', '-q', 'blead');
write_or_die('pod/perldelta/bug-fixes/later.pod', "A later fix on blead.\n");
tool_ok('refreshes the document on blead', 'assemble');
commit('Add a note on blead');

git('checkout', '-q', '-b', 'picked');
ok(!eval { git('cherry-pick', $old_notes); 1 }, 'the old commit conflicts with the assembled document');

$ported = tool_ok('ports the commit that stopped a cherry-pick', 'port');
like($ported, qr/\APorting the commit that is being applied\.\n/, 'recognises the conflict');
like($ported, qr{^added    pod/perldelta/bug-fixes/4321-ported-fix-foo\.pod$}m,
    'ports the notes of that commit');

git('cherry-pick', '--continue');
is(git('show', '--format=%s', '--name-only', 'HEAD'), join("\n", 'Fix things (#777)', '',
    'pod/perldelta/bug-fixes/4321-ported-fix-foo.pod',
    'pod/perldelta/configuration/777-configure-probes-new-thing.pod'),
    'the commit is applied with fragments in place of its edits');

git('checkout', '-q', '-b', 'unplaced-note', $old_notes);
edit_delta(sub {
    s/^(?==head1 Selected Bug Fixes)/=head1 Surprises\n\nThis belongs to no section.\n\n/m
        or die "missing Selected Bug Fixes section";
});
git('add', '--', 'pod/perldelta.pod');
git('commit', '-q', '--amend', '--no-edit');
my $with_unplaced = git('rev-parse', 'HEAD');
my $placed = join "\n",
    'pod/perldelta/bug-fixes/4321-ported-fix-foo.pod',
    'pod/perldelta/configuration/777-configure-probes-new-thing.pod';

for my $operation ('rebase', 'cherry-pick') {
    my $target = $operation eq 'rebase' ? 'blead' : $with_unplaced;
    my $start = $operation eq 'rebase' ? $with_unplaced : 'blead';
    git('checkout', '-q', '-b', "unplaced-$operation", $start);
    ok(!eval { git($operation, $target); 1 }, "the draft conflicts during $operation");
    # Some Git versions leave REBASE_HEAD behind after the rebase ends.
    git('update-ref', 'REBASE_HEAD', $with_unplaced) if $operation eq 'cherry-pick';
    my $conflicted = slurp_or_die('pod/perldelta.pod');

    my $commands = <<"RECOVERY";
    git checkout --ours -- pod/perldelta.pod
    git add -- pod/perldelta.pod
    git $operation --continue
RECOVERY
    tool_fails(qr/Not ported:.*This belongs to no section\..*\Q$commands\E/s,
        "prints recovery steps for an unplaced note during $operation", 'port');
    is(slurp_or_die('pod/perldelta.pod'), $conflicted,
        "leaves the conflicted draft intact during $operation");
    is(git('diff', '--cached', '--name-only', '--', 'pod/perldelta/'), $placed,
        "stages the notes it placed during $operation");

    git('checkout', '--ours', '--', 'pod/perldelta.pod');
    git('add', '--', 'pod/perldelta.pod');
    git($operation, '--continue');
    is(git('diff', '--name-only', 'blead', 'HEAD'), $placed,
        "the recovery steps finish the $operation with only the fragments");
}

# Merging blead into the old branch conflicts the other way around.
git('checkout', '-q', '-b', 'merged', $old_notes);
ok(!eval { git('merge', '-q', 'blead'); 1 }, 'merging blead conflicts in the document');
git('update-ref', 'REBASE_HEAD', $with_unplaced);

$ported = tool_ok('ports the edits of the branch that is being merged into', 'port');
like($ported, qr/\APorting the side of the merge that edited 'pod\/perldelta\.pod'\.\n/,
    'works out which side wrote into the document');
like($ported, qr{^added    pod/perldelta/bug-fixes/4321-ported-fix-foo\.pod$}m,
    'ports the notes of that side');

git('commit', '-q', '--no-edit');
is(git('diff', '--name-only', 'blead', 'HEAD'), join("\n",
    'pod/perldelta/bug-fixes/4321-ported-fix-foo.pod',
    'pod/perldelta/configuration/777-configure-probes-new-thing.pod'),
    'the merge differs from blead by the two fragments');

git('checkout', '-q', 'converted-topic');
ok(!eval { git('merge', '-q', 'blead'); 1 }, 'a post-conversion topic can also conflict');
like(tool_ok('ports a conflicted merge with the template on both sides', 'port'),
    qr{^added    pod/perldelta/bug-fixes/topic-only-fix\.pod$}m,
    'recognises the hand edit from the stale digest');
git('commit', '-q', '--no-edit');
is(git('diff', '--name-only', 'blead', 'HEAD'),
    'pod/perldelta/bug-fixes/topic-only-fix.pod', 'the resolved merge carries the topic fragment');

# Older branches can replace a starter bullet with a real module note.
git('checkout', '-q', '-b', 'legacy-module-note', $by_hand);
edit_delta(sub {
    s/^(?==head1 Selected Bug Fixes)/<<'POD'/em or die "missing Selected Bug Fixes";
=head1 Modules and Pragmata

=head2 Updated Modules and Pragmata

=over 4

=item *

L<XXX> has been upgraded from version A.xx to B.yy.

XXX If there was something important to note about this change, include that here.

=back

POD
});
commit('Add a legacy module note template');
edit_delta(sub {
    s/L<XXX> has been upgraded from version A\.xx to B\.yy\..*?(?=^=back)/L<Foo::Bar> has been upgraded from version 1.00 to 1.01.\n\n/ms
        or die "missing module placeholder";
});
my $module_note = commit('Fill in the module note template');
git('checkout', '-q', '-b', 'ported-module-note', 'blead');
like(tool_ok('ports a replacement for the legacy module placeholder', 'port', $module_note),
    qr{^added +pod/perldelta/modules-updated/}m, 'writes the real module note');
is(git('diff', '--cached', '--name-only', '--', 'pod/perldelta.pod'), '',
    'leaves the assembled draft alone');
git('reset', '-q', '--hard');

# Refuse to guess what to compare with.
git('checkout', '-q', 'topic');
git('branch', '-m', 'blead', 'trunk');
tool_fails(qr/\ACannot find a blead branch to compare with\. Name the changes to port with port REV\.\.REV\.\n\z/,
    'needs a blead to compare with', 'port');

git('update-ref', 'refs/remotes/mine/blead', 'trunk');
git('update-ref', 'refs/remotes/theirs/blead', 'trunk');
tool_fails(qr/\ASeveral remotes have a blead: mine\/blead theirs\/blead\./,
    'does not pick between unknown remotes', 'port');

git('update-ref', 'refs/remotes/origin/blead', 'trunk');
like(tool_ok('prefers the usual remote', 'port'), qr/\AComparing HEAD with origin\/blead, /,
    'uses the blead of origin');


# The upstream of the branch wins if it is a blead.
git('config', 'remote.mine.url', '.');
git('config', 'remote.mine.fetch', '+refs/heads/*:refs/remotes/mine/*');
git('config', 'branch.topic.remote', 'mine');
git('config', 'branch.topic.merge', 'refs/heads/blead');
like(tool_ok('prefers the upstream of the branch', 'port'),
    qr/\AComparing HEAD with mine\/blead, /, 'uses the blead that the branch tracks');

git('config', '--unset', "branch.topic.$_") for qw(remote merge);
git('update-ref', '-d', "refs/remotes/$_/blead") for qw(mine theirs origin);
git('branch', '-m', 'trunk', 'blead');

# Two branches that have merged each other have two merge bases.
my $tree = git('rev-parse', 'HEAD^{tree}');
my ($ours, $theirs) = (git('rev-parse', 'topic'), git('rev-parse', 'blead'));
git('update-ref', 'refs/heads/blead', git('commit-tree', $tree, '-p', $theirs, '-p', $ours, '-m', 'Merge'));
git('reset', '-q', '--hard', git('commit-tree', $tree, '-p', $ours, '-p', $theirs, '-m', 'Merge'));

tool_fails(qr/\AHEAD and blead have more than one merge base\. Name the changes to port with port REV\.\.REV\.\n\z/,
    'does not pick between merge bases', 'port');

chdir $root or die "Failed to enter '$root': $!\n";

done_testing();
