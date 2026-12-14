#!perl
use v5.36;

# Moving notes that were written into pod/perldelta.pod to fragments, with
# "makedelta --port". t/porting/perldelta.t covers assembling them.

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

    return slurp_or_die($stderr_file_spec);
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
    ok(!$ok && $errors =~ $want, $name) or diag($errors);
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
tool_ok('assembles the converted document');
my $assembled = slurp_or_die('pod/perldelta.pod');
my $converted = commit('Move the notes to fragments');

# From a checkout of blead, a branch name ports what that branch added.
my $ported = tool_ok('ports the notes of an older branch', '--port', 'old-topic');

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

like(tool_ok('porting again finds nothing new', '--port', 'old-topic'),
    qr/^present  .*4321-ported-fix-foo\.pod$/m, 'a ported note is not written twice');

git('reset', '-q', '--hard');
git('clean', '-q', '-fd');

# An explicit revision or range ports just those commits.
tool_fails(qr/\ACannot resolve 'unknown-fixture-revision' to a commit\.\n\z/,
    'reports an invalid revision', '--port', 'unknown-fixture-revision');
like(tool_ok('ports one commit', '--port', $old_correction),
    qr{\Achanged  pod/perldelta/bug-fixes/existing\.pod\n}, 'a revision means its own changes');
git('reset', '-q', '--hard');

like(tool_ok('ports a range', '--port', "$by_hand..$old_notes"),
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
$ported = tool_ok('ports the notes of the current branch', '--port');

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
my $reassembled = tool_ok('assembles the ported notes', '--stdout');
like($reassembled, qr/^=item Windows\n\nA second Windows change\.\n\nA Windows change\.\n\n=back/m,
    'the platform notes share an item again');
like($reassembled, qr/^=head3 L<perlfunc>\n\n=over 4\n\n=item \*\n\nA(?:nother)? perlfunc change\.\n\n=item \*\n\nA(?:nother)? perlfunc change\.\n\n=back/m,
    'the notes for a manual page share a list again');
like($reassembled, qr/\Q$detailed\E/, 'the detailed note is assembled whole');

commit('Notes as fragments');

# A removed note takes its fragment with it.
edit_delta(sub { s/^=item \*\n\nAn existing fix\.\n\n//m or die });
like(tool_ok('ports a removal', '--port'),
    qr{^removed  pod/perldelta/bug-fixes/existing\.pod$}m, 'removes the fragment of a removed note');
ok(!-e 'pod/perldelta/bug-fixes/existing.pod', 'the fragment has gone');
git('reset', '-q', '--hard');

# The commit at HEAD can be amended in place.
edit_delta(sub { s/^An existing fix\.\n\n\K/=item *\n\nA fix to amend.\n\n/m or die });
commit('A fix with a note written by hand');

like(tool_ok('amends the commit', '--port', 'HEAD', '--amend'),
    qr/^Amended the commit\.$/m, 'reports the amended commit');
is(git('show', '--format=', '--name-only', 'HEAD'), 'pod/perldelta/bug-fixes/fix-amend.pod',
    'the commit now adds a fragment and leaves the document alone');
is(git('status', '--porcelain'), '', 'nothing is left to commit');

edit_delta(sub { s/^An existing fix\.\n\n\K/=item *\n\nA note already moved by hand.\n\n/m or die });
commit('A fix with a locally ported note');
my $moved = 'pod/perldelta/bug-fixes/already-moved.pod';
write_or_die($moved, "A note already moved by hand.\n");
like(tool_ok('amends with a matching untracked fragment', '--port', 'HEAD', '--amend'),
    qr/^present  \Q$moved\E$/m, 'uses the working copy of the fragment');
is(git('show', '--format=', '--name-only', 'HEAD'), $moved,
    'the matching fragment is part of the amended commit');
is(git('status', '--porcelain'), '', 'the matching fragment is tracked');

my $before_markup = git('rev-parse', 'HEAD');
edit_delta(sub {
    s/^An existing fix\.\n\n/=begin html\n\nAn existing fix.\n\n=end html\n\n/m or die;
});
tool_ok('ports a change in the directives inside a note', '--port');
fragment_is('pod/perldelta/bug-fixes/existing.pod',
    "=begin html\n\nAn existing fix.\n\n=end html\n",
    'the fragment keeps the changed markup');
write_or_die('pod/perldelta.pod', tool_ok('assembles the note with its raw target', '--stdout'));
commit('Assemble the note with the raw target');
edit_delta(sub { s/An existing fix\.\n\n=end html/An  existing fix.\n\n\n=end html/ or die });
commit('Adjust only the raw target whitespace');
tool_ok('ports a whitespace-only change inside a raw target', '--port', 'HEAD');
fragment_is('pod/perldelta/bug-fixes/existing.pod',
    "=begin html\n\nAn  existing fix.\n\n\n=end html\n",
    'spaces and blank lines inside the raw target survive');
git('reset', '-q', '--hard', $before_markup);

edit_delta(sub {
    s/^An existing fix\.\n\n\K/=item *\n\n[List::Util] Preserve input order.\n\n/m or die;
});
tool_ok('ports a note beginning with a bracketed module name', '--port');
fragment_is('pod/perldelta/bug-fixes/list-util-preserve-input.pod',
    "[List::Util] Preserve input order.\n", 'the note is distinct from a legacy placeholder');
git('reset', '-q', '--hard');

edit_delta(sub { s/^An existing fix\.\n\n\K/=item *\n\nAn index-only note.\n\n/m or die });
git('add', '--', 'pod/perldelta.pod');
write_or_die('pod/perldelta.pod', $assembled);
tool_fails(qr/has staged changes that differ from the working copy/,
    'refuses to overwrite a note present only in the index', '--port');
like(git('show', ':pod/perldelta.pod'), qr/^An index-only note\.$/m,
    'the note is still staged');
git('reset', '-q', '--hard');

# Text that is not a note of a known section cannot be placed.
edit_delta(sub {
    s/^An existing fix\.\n\n\K/=item *\n\nA fix that can be placed.\n\n/m or die;
    s/^(?==head1 Selected Bug Fixes)/=head1 Surprises\n\nThis belongs to no section.\n\n=for html <p>Extra release information.<\/p>\n\n/m or die;
});
my $edited = slurp_or_die('pod/perldelta.pod');

$ported = tool_fails(qr/\ANot ported:\n\nThis added text, which is not a note of a section that takes fragments:\n\n=head1 Surprises\n\n.*This belongs to no section\.\n\n.*=for html <p>Extra release information\.<\/p>\n\nAdd these by hand\. 'pod\/perldelta\.pod' was left as it is\.\n\z/s,
    'reports text that it cannot place', '--port');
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
tool_ok('refreshes the document on blead');
commit('Add a note on blead');

git('checkout', '-q', '-b', 'picked');
ok(!eval { git('cherry-pick', $old_notes); 1 }, 'the old commit conflicts with the assembled document');

$ported = tool_ok('ports the commit that stopped a cherry-pick', '--port');
like($ported, qr/\APorting the commit that is being applied\.\n/, 'recognises the conflict');
like($ported, qr{^added    pod/perldelta/bug-fixes/4321-ported-fix-foo\.pod$}m,
    'ports the notes of that commit');

git('cherry-pick', '--continue');
is(git('show', '--format=%s', '--name-only', 'HEAD'), join("\n", 'Fix things (#777)', '',
    'pod/perldelta/bug-fixes/4321-ported-fix-foo.pod',
    'pod/perldelta/configuration/777-configure-probes-new-thing.pod'),
    'the commit is applied with fragments in place of its edits');

# Merging blead into the old branch conflicts the other way around.
git('checkout', '-q', '-b', 'merged', $old_notes);
ok(!eval { git('merge', '-q', 'blead'); 1 }, 'merging blead conflicts in the document');

$ported = tool_ok('ports the edits of the branch that is being merged into', '--port');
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
like(tool_ok('ports a conflicted merge with the template on both sides', '--port'),
    qr{^added    pod/perldelta/bug-fixes/topic-only-fix\.pod$}m,
    'recognises the hand edit from the stale digest');
git('commit', '-q', '--no-edit');
is(git('diff', '--name-only', 'blead', 'HEAD'),
    'pod/perldelta/bug-fixes/topic-only-fix.pod', 'the resolved merge carries the topic fragment');

# Refuse to guess what to compare with.
git('checkout', '-q', 'topic');
git('branch', '-m', 'blead', 'trunk');
tool_fails(qr/\ACannot find a blead branch to compare with\. Name the changes to port with --port REV\.\.REV\.\n\z/,
    'needs a blead to compare with', '--port');

git('update-ref', 'refs/remotes/mine/blead', 'trunk');
git('update-ref', 'refs/remotes/theirs/blead', 'trunk');
tool_fails(qr/\ASeveral remotes have a blead: mine\/blead theirs\/blead\./,
    'does not pick between unknown remotes', '--port');

git('update-ref', 'refs/remotes/origin/blead', 'trunk');
like(tool_ok('prefers the usual remote', '--port'), qr/\AComparing HEAD with origin\/blead, /,
    'uses the blead of origin');


# The upstream of the branch wins if it is a blead.
git('config', 'remote.mine.url', '.');
git('config', 'remote.mine.fetch', '+refs/heads/*:refs/remotes/mine/*');
git('config', 'branch.topic.remote', 'mine');
git('config', 'branch.topic.merge', 'refs/heads/blead');
like(tool_ok('prefers the upstream of the branch', '--port'),
    qr/\AComparing HEAD with mine\/blead, /, 'uses the blead that the branch tracks');

git('config', '--unset', "branch.topic.$_") for qw(remote merge);
git('update-ref', '-d', "refs/remotes/$_/blead") for qw(mine theirs origin);
git('branch', '-m', 'trunk', 'blead');

# Two branches that have merged each other have two merge bases.
my $tree = git('rev-parse', 'HEAD^{tree}');
my ($ours, $theirs) = (git('rev-parse', 'topic'), git('rev-parse', 'blead'));
git('update-ref', 'refs/heads/blead', git('commit-tree', $tree, '-p', $theirs, '-p', $ours, '-m', 'Merge'));
git('reset', '-q', '--hard', git('commit-tree', $tree, '-p', $ours, '-p', $theirs, '-m', 'Merge'));

tool_fails(qr/\AHEAD and blead have more than one merge base\. Name the changes to port with --port REV\.\.REV\.\n\z/,
    'does not pick between merge bases', '--port');

chdir $root or die "Failed to enter '$root': $!\n";

done_testing();
