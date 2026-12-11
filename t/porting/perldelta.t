#!perl
use v5.36;

BEGIN {
    @INC = '..' if -f '../TestInit.pm';
    unshift @INC, '.' if -f 'TestInit.pm';
}

use TestInit qw(T A);

use Cwd qw(abs_path getcwd);
use File::Copy qw(copy);
use File::Path qw(make_path);
use File::Temp qw(tempdir);
use Pod::Checker qw(podchecker);

require './t/test.pl';

skip_all('This test needs a checkout with the perldelta sources')
    unless -d 'pod/perldelta';

my $perl = abs_path($^X);
my $root = getcwd();
my @include = ("-I$root/lib");

sub run_tool ($tool_file_spec, @args) {
    open my $in_fh, '-|', $perl, @include, $tool_file_spec, @args
        or die "Failed to start '$tool_file_spec': $!\n";

    binmode $in_fh
        or die "Failed to set binary mode for '$tool_file_spec': $!\n";

    local $/;
    my $output = <$in_fh> // '';
    return ($output, close $in_fh);
}

sub check_pod ($text, $description) {
    open my $in_fh, '<', \$text or die "Failed to open draft for read: $!\n";
    is(podchecker($in_fh), 0, $description);
}

sub fixture_git (@args) {
    open my $in_fh, '-|', 'git', @args or die "Failed to start 'git @args': $!\n";

    my $output = do { local $/; <$in_fh> // '' };
    close $in_fh or die "'git @args' failed with status $?\n";

    $output =~ s/\r?\n\z//;
    return $output;
}

require './Porting/pod_lib.pl';

# Check the real checkout before creating the fixtures below.
my $release = join '.', @{get_pod_metadata(1)->{delta_version}};
my @preview = ('--stdout', '--version', $release);

my ($checkout_draft, $checkout_ok) = run_tool('Porting/makedelta', @preview);
ok($checkout_ok, 'renders the fragments in this checkout');
check_pod($checkout_draft, 'the assembled checkout fragments are valid POD');

# Windows make invokes the assembler from win32/.
chdir 'win32' or die "Failed to enter 'win32': $!\n";
my ($from_win32, $win32_ok) = run_tool('../Porting/makedelta', @preview);
ok($win32_ok, 'can run from the Windows makefile directory');
is($from_win32, $checkout_draft, 'finds the same checkout from win32');

chdir $root or die "Failed to enter '$root': $!\n";

my $scratch = tempdir(CLEANUP => 1);
END { chdir $root if defined $root }

chdir $scratch or die "Failed to enter '$scratch': $!\n";
make_path('Porting', map { "pod/perldelta/$_" } qw(
    bug-fixes modules-updated documentation-updated diagnostics-new-errors
    diagnostics-new-warnings
));

for my $file_spec (qw(Porting/makedelta Porting/pod_lib.pl patchlevel.h
                      pod/perldelta/base.pod.in)) {
    copy("$root/$file_spec", $file_spec)
        or die "Failed to copy '$root/$file_spec' to '$file_spec': $!\n";
}

my $first = 'pod/perldelta/bug-fixes/first.pod';
my $last = 'pod/perldelta/bug-fixes/last.pod';
my $copy_from = 'pod/perldelta/bug-fixes/template.pod.in';
my $previous_delta = 'pod/perl54511delta.pod';

write_or_die('pod/.gitignore', "/perl54512delta.pod\n");
write_or_die($previous_delta,
    "This document describes differences between the 5.45.10 release and the 5.45.11 release.\n");

write_or_die($copy_from, "XXX\n");
write_or_die($first, "First fix in {{DELTA_VERSION}}.\n");
write_or_die($last, "Last fix.\n\nFollow-up details.\n");

write_or_die('pod/perldelta/modules-updated/module.pod',
    "L<strict> has been upgraded from version 1.01 to 1.02.\n");

write_or_die('pod/perldelta/diagnostics-new-errors/first.pod', "An error.\n");
write_or_die('pod/perldelta/diagnostics-new-warnings/first.pod',
    "A warning.\n");
write_or_die('pod/perldelta/diagnostics-new-warnings/last.pod',
    "Another warning.\n");

write_or_die('pod/perldelta/documentation-updated/first.pod',
    "=head3 L<perlfunc>\n\nThe first change to perlfunc.\n");
write_or_die('pod/perldelta/documentation-updated/last.pod',
    "=head3 L<perlfunc>\n\nThe other change to perlfunc.\n");

my @version = ('--version', '5.45.12');
my ($draft, $ok) = run_tool('Porting/makedelta', '--stdout', @version);
ok($ok, 'renders a draft');

like($draft, qr/differences between the 5\.45\.11 release\s+and the 5\.45\.12/,
    'renders the current and previous versions');
like($draft, qr/L<perl54511delta>/, 'links to the previous delta');

like($draft, qr/=item \*\n\nFirst fix in 5\.45\.12\.\n\n=item \*\n\nLast fix\./,
    'renders one sorted list item per entry and expands version tags');

like($draft, qr/=head1 Modules and Pragmata.*=head2 Updated Modules and Pragmata/s,
    'keeps the parent of a populated subsection');
unlike($draft, qr/XXX|=head1 Core Enhancements|=head2 New Modules and Pragmata/,
    'omits starters and empty sections');

ok(!-e 'pod/perldelta.pod', 'stdout leaves the current document alone');
check_pod($draft, 'draft is valid POD');

my @warnings = $draft =~ /^=head3 New Warnings$/mg;
is(scalar @warnings, 1, 'warnings share a heading');
like($draft, qr/=head3 New Warnings.*A warning\..*Another warning\./s,
    'warnings share a list');

my @perlfunc = $draft =~ /^=head3 L<perlfunc>$/mg;
is(scalar @perlfunc, 1, 'notes for a manual page share a heading');

my ($empty) = run_tool('Porting/makedelta', '--stdout', '--empty', '--version', '5.46.0');
like($empty, qr/differences between the 5\.44\.0 release\s+and the 5\.46\.0/,
    'a stable release compares with the previous stable series');
unlike($empty, qr/Selected Bug Fixes|Updated Modules and Pragmata/,
    'rotation can render an empty draft while later fragments are present');

(undef, $ok) = run_tool('Porting/makedelta', @version);
ok($ok, 'writes the current document');
is(slurp_or_die('pod/perldelta.pod'), $draft, 'in-place and stdout versions agree');

my ($files) = run_tool('Porting/makedelta', '--list', @version);
like($files, qr/\Q$first\E\r?\n\Q$last\E\r?\n/, 'lists the consumed fragment paths');
unlike($files, qr/template/, 'lists only entries');

# Mix line endings across the sources and the generated draft.
for my $path ('pod/perldelta/base.pod.in', $previous_delta, $first, 'pod/perldelta.pod') {
    my $text = slurp_or_die($path);
    $text =~ s/\r?\n/\r\n/g;
    write_or_die($path, $text);
}

write_or_die($last, "Last fix.\r\n\nFollow-up details.\r\n");

my ($mixed, $mixed_ok) = run_tool('Porting/makedelta', '--stdout', @version);
ok($mixed_ok, 'renders CRLF and mixed line endings');
is($mixed, $draft, 'mixed input produces the same LF bytes as LF input');

(undef, $ok) = run_tool('Porting/makedelta', @version);
ok($ok, 'can replace a CRLF working copy');
is(slurp_or_die('pod/perldelta.pod'), $draft, 'in-place output uses LF');

my $edited = $draft =~ s/^=cut/Editorial addition.\n\n=cut/mr;
write_or_die('pod/perldelta.pod', $edited);

(undef, $ok) = run_tool('Porting/makedelta', @version);
ok(!$ok, 'refuses to overwrite editorial work');
is(slurp_or_die('pod/perldelta.pod'), $edited, 'the edit remains intact');

(undef, $ok) = run_tool('Porting/makedelta', '--force', @version);
ok($ok, 'an explicit overwrite succeeds');

(undef, $ok) = run_tool('Porting/makedelta');
ok(!$ok, 'requires an explicit version when the draft and patchlevel differ');

my ($pending, $listed) = run_tool('Porting/makedelta', '--list');
ok($listed, 'lists pending fragments while release versions differ');
is($pending, $files, 'listing does not depend on the target version');

write_or_die($first, "\xEF\xBB\xBFFirst fix in {{DELTA_VERSION}}.\n");
my ($bom) = run_tool('Porting/makedelta', '--stdout', @version);
is($bom, $draft, 'a fragment BOM does not change the assembled text');

write_or_die($first, "=head2 Unexpected heading\n\nBody.\n");
(undef, $ok) = run_tool('Porting/makedelta', '--stdout', @version);
ok(!$ok, 'rejects a heading inside a list fragment');

write_or_die($first, "A fix in {{delta_version}}.\n");
(undef, $ok) = run_tool('Porting/makedelta', '--stdout', @version);
ok(!$ok, 'rejects an unknown version token');

# Start the release fixture with just one picked note.
my ($fixture_files) = run_tool('Porting/makedelta', '--list');
for my $file_spec (split /\r?\n/, $fixture_files) {
    unlink $file_spec or die "Failed to unlink '$file_spec': $!\n";
}

my $picked = "The picked fix.\n\nDetails also shipped.\n";
write_or_die($first, $picked);

my ($release_draft) = run_tool('Porting/makedelta', '--stdout', @version);
$release_draft =~ s/The picked fix\./A release editor rewrote the picked fix./;
write_or_die('pod/perldelta.pod', $release_draft);

(undef, $ok) = run_tool('Porting/makedelta', '--record', @version);
ok(!$ok, 'an editorial rewrite requires explicit confirmation');
is(slurp_or_die('pod/perldelta.pod'), $release_draft, 'failed recording leaves the draft intact');

my ($recorded_paths, $recorded_ok) = run_tool('Porting/makedelta',
    '--record', '--edited', $first, @version);

ok($recorded_ok, 'records the original fragment after a confirmed rewrite');
like($recorded_paths, qr/\A\Q$first\E\r?\n\z/, 'lists the recorded fragment');
like(slurp_or_die('pod/perldelta.pod'), qr/^=for comment makedelta-consumed .* edited [0-9a-f]{64}$/m,
    'binds the editorial confirmation to a specific draft');

(undef, $ok) = run_tool('Porting/makedelta', '--prune-shipped', @version);
ok(!$ok && -f $first, 'refuses to prune from an untagged draft record');

# After rotation, an exact copy of the input is safe to prune.
my $released = slurp_or_die('pod/perldelta.pod');
$released =~ s/^perldelta - /perl54512delta - /m;
write_or_die('pod/perl54512delta.pod', $released);
my @next = ('--version', '5.45.13');

(undef, $ok) = run_tool('Porting/makedelta', '--stdout', @next);
ok(!$ok, 'refuses a cherry-picked fragment even after its release text changed');

(undef, $ok) = run_tool('Porting/makedelta', '--prune-shipped', @next);
ok($ok && !-e $first, 'prunes an exact match to the recorded original');

my $followup = "The picked\nfix.\n\nA detail for the next release.\n";
write_or_die($first, $followup);

(undef, $ok) = run_tool('Porting/makedelta', '--check-shipped', @next);
ok($ok, 'warns about a changed fragment without blocking the preview');

my ($pruned, $prune_ok) = run_tool('Porting/makedelta', '--prune-shipped', @next);
ok($prune_ok && !length $pruned, 'prune leaves a fragment with more text alone');
is(slurp_or_die($first), $followup, 'the follow-up remains intact');

write_or_die($first, "An unrelated note using the same path.\n");
(undef, $ok) = run_tool('Porting/makedelta', '--stdout', @next);
ok($ok, 'an unrelated note at a reused path can be assembled');

# A development release's record does not account for a maint backport.
unlink $first or die "Failed to unlink '$first': $!\n";
write_or_die($first, $picked);
(undef, $ok) = run_tool('Porting/makedelta', '--stdout', '--version', '5.44.3');
ok($ok, 'development deltas do not block a maint point release');

my ($development_record) = $released =~ /^(=for comment makedelta-consumed .+)$/m;
write_or_die('pod/perl5460delta.pod',
    "$development_record\n\n=head1 NAME\n\nperl5460delta - what is new for perl v5.46.0\n");

(undef, $ok) = run_tool('Porting/makedelta', '--stdout', '--version', '5.46.1');
ok($ok, 'a development record inherited by a stable delta does not block a backport');

unlink $first or die "Failed to unlink '$first': $!\n";

chdir $root or die "Failed to enter '$root': $!\n";

my $corelist_draft = "$scratch/corelist.pod";
write_or_die($corelist_draft, $empty);

my (undef, $corelist_ok) = run_tool('Porting/corelist-perldelta.pl',
    '--mode=update', '5.044000', '5.045005', $corelist_draft);
ok($corelist_ok, 'CoreList updates an empty draft');

my $with_modules = slurp_or_die($corelist_draft);
like($with_modules, qr/=head2 Updated Modules and Pragmata\n\n=over 4\n\n=item \*/,
    'CoreList adds a missing subsection');
check_pod($with_modules, 'the CoreList update leaves valid POD');

SKIP: {
    local %ENV = %ENV;
    find_git_or_skip(7);

    # Give the fixture its own Git history and configuration.
    delete @ENV{grep { /^GIT_/ } keys %ENV};
    chdir $scratch or die "Failed to enter '$scratch': $!\n";

    $ENV{GIT_CONFIG_NOSYSTEM} = 1;
    $ENV{GIT_CONFIG_GLOBAL} = "$scratch/gitconfig";
    write_or_die($ENV{GIT_CONFIG_GLOBAL}, '');
    $ENV{$_} = 'Perldelta fixture' for qw(GIT_AUTHOR_NAME GIT_COMMITTER_NAME);
    $ENV{$_} = 'fixture@example.invalid' for qw(GIT_AUTHOR_EMAIL GIT_COMMITTER_EMAIL);

    my $audit_path = 'pod/perldelta/bug-fixes/audit.pod';
    my $note = "C<audit_probe()> accepts a defined input value.\n";
    write_or_die($audit_path, $note);

    fixture_git('init', '-q');
    fixture_git('add', '--', $audit_path);
    write_or_die('commit-message', "Add a pending note\n");

    my $head = fixture_git('commit-tree', fixture_git('write-tree'), '-F', 'commit-message');
    fixture_git('update-ref', 'HEAD', $head);
    my $blob = fixture_git('rev-parse', "HEAD:$audit_path");

    my @audit_version = ('--version', '5.45.15');
    my ($audit_draft) = run_tool('Porting/makedelta', '--stdout', @audit_version);
    $audit_draft =~ s/a defined input value/an explicit argument/;
    write_or_die('pod/perldelta.pod', $audit_draft);

    unlink $audit_path or die "Failed to unlink '$audit_path': $!\n";
    (undef, $ok) = run_tool('Porting/makedelta', '--check-release', @audit_version);
    ok(!$ok, 'the release audit refuses an unexplained removal');

    write_or_die($audit_path, $note);
    run_tool('Porting/makedelta', '--record', '--edited', $audit_path, @audit_version);

    unlink $audit_path or die "Failed to unlink '$audit_path': $!\n";
    (undef, $ok) = run_tool('Porting/makedelta', '--check-release', @audit_version);
    ok($ok, 'the release audit accepts a confirmed draft');

    my $confirmed = slurp_or_die('pod/perldelta.pod');
    my $changed = $confirmed =~ s/an explicit argument/a changed argument/r;
    write_or_die('pod/perldelta.pod', $changed);

    (undef, $ok) = run_tool('Porting/makedelta', '--check-release', @audit_version);
    ok(!$ok, 'a draft edit invalidates the editorial confirmation');

    # A recorded withdrawal accounts for the deleted blob in Git history.
    fixture_git('add', '-u', '--', $audit_path);
    write_or_die('commit-message', "Withdraw the note\n\nPerldelta-Withdrawn: $blob The change was reverted\n");

    my $withdrawal = fixture_git('commit-tree', fixture_git('write-tree'),
        '-p', $head, '-F', 'commit-message');
    fixture_git('update-ref', 'HEAD', $withdrawal);

    (undef, $ok) = run_tool('Porting/makedelta', '--check-release', @audit_version);
    ok($ok, 'a documented withdrawal passes the release audit');

    my $archive = $confirmed =~ s/^perldelta - /perl54515delta - /mr;
    write_or_die('pod/perl54515delta.pod', $archive);

    my $next_draft = $changed =~ s/^perldelta - what is new for perl v5\.45\.15$/perldelta - what is new for perl v5.45.16/mr;
    write_or_die('pod/perldelta.pod', $next_draft);

    # Merge back with a correction at the now-shipped path.
    write_or_die($audit_path, "C<audit_probe()> accepts a defined input argument.\n");
    fixture_git('add', '--', $audit_path);
    write_or_die('commit-message', "Retain the corrected copy on blead\n");

    my $stale = fixture_git('commit-tree', fixture_git('write-tree'),
        '-p', $withdrawal, '-F', 'commit-message');
    fixture_git('update-ref', 'HEAD', $stale);

    my $refusal = runperl(switches => \@include, progfile => 'Porting/makedelta',
        args => ['--check-release', '--version', '5.45.16'], stderr => 1);
    ok($? != 0, 'the release audit refuses a pending fragment at a shipped path');
    like($refusal, qr/\Q$audit_path\E.*recorded as shipped in v5\.45\.15/,
        'the refusal names the fragment and release');

    my $record_refusal = runperl(switches => \@include, progfile => 'Porting/makedelta',
        args => ['--record', '--version', '5.45.16'], stderr => 1);

    my $refused_at_shipped_path =
        $? != 0 && $record_refusal =~ /\Q$audit_path\E.*recorded as shipped in v5\.45\.15/;
    ok($refused_at_shipped_path, 'recording refuses a changed fragment at a shipped path')
        or diag($record_refusal);

    unlink $audit_path or die "Failed to unlink '$audit_path': $!\n";
    (undef, $ok) = run_tool('Porting/makedelta', '--check-release', '--version', '5.45.16');
    ok($ok, 'the release audit accepts removal of a changed copy at a shipped path');

    chdir $root or die "Failed to enter '$root': $!\n";
}

done_testing();
