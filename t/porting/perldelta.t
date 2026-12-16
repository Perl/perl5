#!perl
use v5.36;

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
use Pod::Checker qw(podchecker);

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

# Run a tool and return what it printed, whether it succeeded, and what it
# wrote to stderr. The tools report every problem on stderr, so the tests
# check it rather than let it reach the harness output.
sub run_tool ($tool_file_spec, @args) {
    my ($output, $ok);

    my $errors = capture_stderr(sub {
        open my $in_fh, '-|', $perl, @include, $tool_file_spec, @args
            or die "Failed to start '$tool_file_spec': $!\n";
        binmode $in_fh;

        local $/;
        $output = <$in_fh> // '';
        # Compare previews byte for byte, but allow native text line endings.
        $output =~ s/\r\n/\n/g unless grep { $_ eq '--stdout' } @args;
        $ok = close $in_fh;
    });

    return ($output, $ok, $errors);
}

# The tool succeeds and has nothing to complain about.
sub tool_ok ($name, @command) {
    my ($output, $ok, $errors) = run_tool(@command);
    ok($ok && !length $errors, $name) or diag($errors);
    return $output;
}

# The tool fails and explains why.
sub tool_fails ($want, $name, @command) {
    my ($output, $ok, $errors) = run_tool(@command);
    ok(scalar(!$ok && $errors =~ $want), $name) or diag($errors);
    return $output;
}

sub check_pod ($text, $description) {
    open my $in_fh, '<', \$text or die "Failed to open draft for read: $!\n";
    is(podchecker($in_fh), 0, $description);
}

# The Git fixtures create their own repository, so all they need from the
# host is the program.
sub have_git {
    return 0 if $ENV{PERL_BUILD_PACKAGING};

    my $version;
    capture_stderr(sub { $version = eval { fixture_git('--version') } });
    return defined $version && $version =~ /\Agit version/;
}

sub fixture_git (@args) {
    open my $in_fh, '-|', 'git', @args or die "Failed to start 'git @args': $!\n";

    my $output = do { local $/; <$in_fh> // '' };
    close $in_fh or die "'git @args' failed with status $?\n";

    $output =~ s/\r?\n\z//;
    return $output;
}

# Check the real checkout before creating the fixtures below.
my $release = join '.', @{get_pod_metadata(1)->{delta_version}};
my @preview = ('Porting/makedelta', 'assemble', '--stdout', '--version', $release);

{
    # Assembly can succeed without a starter template, even though a
    # contributor can no longer copy it to add a note in that section.
    my $base = slurp_or_die('pod/perldelta/base.pod.in');
    my @types = $base =~ /^=for perldelta ([\w-]+) \h*\S+/mg;
    my @missing = grep { !-f $_ }
        map { "pod/perldelta/$_/template.pod.in" } @types;
    ok(@types && !@missing, 'every perldelta section has a fragment template')
        or diag(@missing ? join("\n", map { "Missing $_" } @missing)
                         : 'No fragment sections found in pod/perldelta/base.pod.in');
    my $templates = join '', map { "pod/perldelta/$_/template.pod.in\n" } sort @types;
    is(tool_ok('lists starter templates by default', 'Porting/makedelta', 'list'),
        $templates,
        'lists starter paths in section order by name');
    my $sections = tool_ok('lists the names and headings of fragment sections',
        'Porting/makedelta', 'list', 'sections');
    like($sections, qr/^bug-fixes\tSelected Bug Fixes$/m,
        'maps a section name to its perldelta heading');
    like($sections, qr/^diagnostics-new-warnings\tNew Warnings$/m,
        'uses the diagnostic subsection heading');
    is(tool_fails(qr/Choose a section:/, 'requires a section before creating a fragment',
            'Porting/makedelta', 'create'),
        $templates, 'bare create shows the same templates as list');
}

my $checkout_draft = tool_ok('renders the fragments in this checkout', @preview);
check_pod($checkout_draft, 'the assembled checkout fragments are valid POD');
{
    my $before = slurp_or_die('pod/perldelta.pod');
    like(tool_ok('bare makedelta shows usage', 'Porting/makedelta'),
        qr/^Usage: /m, 'running without a command shows what to run next');
    is(slurp_or_die('pod/perldelta.pod'), $before, 'usage does not refresh the draft');
}

# A note added to the assembled file by hand is lost when the file is next
# assembled. The release manager's edits start with the acknowledgements.
{
    my $delta = slurp_or_die('pod/perldelta.pod') =~ s/\r\n/\n/gr;
    my $released =
        $delta =~ /^=head1 Acknowledgements\n\n(?:=for[^\n]*\n\n)?[^=]/m;
    my $generated = $delta =~ s/\A=for comment makedelta ([0-9a-f]{64})\n\n//
        && sha256_hex($delta) eq $1;

    ok($released || $generated, 'pod/perldelta.pod has not been edited by hand')
        or diag("Use 'perl Porting/makedelta import' to move direct draft edits to fragments. See perlhack.");
}

# Windows make invokes the assembler from win32/.
chdir 'win32' or die "Failed to enter 'win32': $!\n";
my $from_win32 = tool_ok('can run from the Windows makefile directory',
    '../Porting/makedelta', 'assemble', '--stdout', '--version', $release);
is($from_win32, $checkout_draft, 'finds the same checkout from win32');

# The fixture has its own version, so that it does not follow the checkout's.
chdir $scratch or die "Failed to enter '$scratch': $!\n";
make_path('Porting', map { "pod/perldelta/$_" } qw(
    bug-fixes modules-updated documentation-updated diagnostics-new-errors
    diagnostics-new-warnings platforms-changed
));

for my $file_spec (qw(
    Porting/makedelta
    Porting/new-perldelta.pl
    Porting/pod_lib.pl
    pod/perl.pod
    pod/perldelta/base.pod.in
)) {
    copy("$root/$file_spec", $file_spec)
        or die "Failed to copy '$root/$file_spec' to '$file_spec': $!\n";
}

write_or_die('patchlevel.h', <<'HEADER');
#define PERL_REVISION       5
#define PERL_VERSION        45
#define PERL_SUBVERSION     11
HEADER

my $first = 'pod/perldelta/bug-fixes/first.pod';
my $last = 'pod/perldelta/bug-fixes/last.pod';
my $copy_from = 'pod/perldelta/bug-fixes/template.pod.in';
my $previous_delta = 'pod/perl54511delta.pod';

write_or_die('pod/.gitignore', "/perl54512delta.pod\n");
write_or_die($previous_delta,
    "This document describes differences between the 5.45.10 release and the 5.45.11 release.\n");

write_or_die($copy_from, "XXX\n");
{
    my $path = 'pod/perldelta/bug-fixes/12345-example.pod';
    my @new = ('Porting/makedelta', 'create', 'bug-fixes/12345-example');
    is(tool_ok('creates a starter fragment', @new), "$path\n", 'prints its path');
    is(slurp_or_die($path), "XXX\n", 'copies the template for further editing');
    tool_fails(qr/Cannot create '\Q$path\E'/,
        'refuses to overwrite a fragment', @new, 'Replacement.');
    is(slurp_or_die($path), "XXX\n", 'leaves the existing fragment intact');
    unlink $path or die $!;

    tool_ok('creates a fragment with a body', @new, "A fix.\n\nMore detail.");
    is(slurp_or_die($path), "A fix.\n\nMore detail.\n", 'fills in the POD body');
    unlink $path or die $!;

    my @create = ('Porting/makedelta', 'create', 'bug-fixes');
    chomp(my $first_auto = tool_ok('creates a fragment without a name', @create));
    chomp(my $second_auto = tool_ok('creates another unnamed fragment', @create));
    like($first_auto, qr{\Apod/perldelta/bug-fixes/note-[a-z0-9]{12}\.pod\z},
        'generates a filename in the requested section');
    isnt($second_auto, $first_auto, 'two copies of the same starter have different paths');
    is(slurp_or_die($first_auto), "XXX\n", 'the unnamed fragment starts with the placeholder');
    chomp(my $with_body = tool_ok('creates an unnamed fragment with text', @create, 'A fix.'));
    is(slurp_or_die($with_body), "A fix.\n", 'sets the body without needing a filename');
    unlink $first_auto, $second_auto, $with_body or die $!;

    my $platform = 'pod/perldelta/platforms-changed/example.pod';
    my $template = 'pod/perldelta/platforms-changed/template.pod.in';
    write_or_die($template, "=item XXX-some-platform\n\nXXX\n");
    tool_ok('fills in the platform and body', 'Porting/makedelta',
        'create', 'platforms-changed/example.pod', 'A platform fix.', '--title', 'Windows');
    is(slurp_or_die($platform), "=item Windows\n\nA platform fix.\n",
        'keeps the POD item directive from the template');
    unlink $platform, $template or die $!;

    tool_fails(qr/Use create SECTION or SECTION\/NAME/, 'rejects a name outside the section',
        'Porting/makedelta', 'create', 'bug-fixes/../escape');
    tool_fails(qr/Unknown fragment section 'typographical-error'/, 'rejects an unknown section',
        'Porting/makedelta', 'create', 'typographical-error/example');
}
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

write_or_die('pod/perldelta/platforms-changed/first.pod',
    "=item Windows\n\nThe first Windows change.\n");
write_or_die('pod/perldelta/platforms-changed/last.pod',
    "=item Windows\n\nThe other Windows change.\n");
write_or_die('pod/perldelta/platforms-changed/other.pod',
    "=item VMS\n\nA VMS change.\n");

my @makedelta = ('Porting/makedelta');
my @version = ('--version', '5.45.12');
my $draft = tool_ok('renders a draft', @makedelta, 'assemble', '--stdout', @version);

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

# The layouts match the ones that perldeltas have always used.
like($draft, qr/
    ^=head3\ L<perlfunc>\n\n
    =over\ 4\n\n
    =item\ \*\n\nThe\ first\ change\ to\ perlfunc\.\n\n
    =item\ \*\n\nThe\ other\ change\ to\ perlfunc\.\n\n
    =back\n\n
    =head1
/mx, 'notes for a manual page are list items under one heading');

like($draft, qr/
    ^=head2\ Platform-Specific\ Notes\n\n
    =over\ 4\n\n
    =item\ Windows\n\n
    The\ first\ Windows\ change\.\n\n
    The\ other\ Windows\ change\.\n\n
    =item\ VMS\n\nA\ VMS\ change\.\n\n
    =back\n
/mx, 'notes for a platform share a named item');

my $empty = tool_ok('renders an empty draft',
    @makedelta, 'assemble', '--stdout', '--empty', '--version', '5.46.0');
like($empty, qr/differences between the 5\.44\.0 release\s+and the 5\.46\.0/,
    'a stable release compares with the previous stable series');
unlike($empty, qr/Selected Bug Fixes|Updated Modules and Pragmata/,
    'rotation can render an empty draft while later fragments are present');

tool_ok('writes the current document', @makedelta, 'assemble', @version);
is(slurp_or_die('pod/perldelta.pod'), $draft, 'in-place and stdout versions agree');

my $files = tool_ok('lists the fragments', @makedelta, 'list', 'fragments');
like($files, qr/\Q$first\E\r?\n\Q$last\E\r?\n/, 'lists the consumed fragment paths');
unlike($files, qr/template/, 'lists only entries');

# Mix line endings across the sources and the generated draft.
for my $path ('pod/perldelta/base.pod.in', $previous_delta, $first, 'pod/perldelta.pod') {
    my $text = slurp_or_die($path);
    $text =~ s/\r?\n/\r\n/g;
    write_or_die($path, $text);
}

write_or_die($last, "Last fix.\r\n\nFollow-up details.\r\n");

my $mixed = tool_ok('renders CRLF and mixed line endings',
    @makedelta, 'assemble', '--stdout', @version);
is($mixed, $draft, 'mixed input produces the same LF bytes as LF input');

tool_ok('can replace a CRLF working copy', @makedelta, 'assemble', @version);
is(slurp_or_die('pod/perldelta.pod'), $draft, 'in-place output uses LF');

# A hand edit to the assembled file is kept until the caller insists.
my $edited = $draft =~ s/^=cut/Editorial addition.\n\n=cut/mr;
write_or_die('pod/perldelta.pod', $edited);

tool_fails(qr/contains edits or was not generated by makedelta/,
    'refuses to overwrite editorial work', @makedelta, 'assemble', @version);
is(slurp_or_die('pod/perldelta.pod'), $edited, 'the edit remains intact');

my (undef, $forced_ok, $dropped) = run_tool(@makedelta, 'assemble', '--force', @version);
ok($forced_ok, 'an explicit overwrite succeeds');
like($dropped, qr/\ADropped from the draft:\s+Editorial addition\.\s*\z/,
    'an overwrite shows what it dropped');

tool_fails(qr/names 5\.45\.11\. Use --version/,
    'requires an explicit version when the draft and patchlevel differ',
    @makedelta, 'assemble');

is(tool_ok('previews the next draft before patchlevel.h catches up', @makedelta, 'assemble', '--stdout'),
    $draft, 'uses the version from the draft');

my $pending = tool_ok('lists pending fragments while release versions differ',
    @makedelta, 'list', 'fragments');
is($pending, $files, 'listing does not depend on the target version');

# Scratch files from editors and merges do not get in the way.
write_or_die("$first.orig", "A merge leftover.\n");
write_or_die("$first~", "An editor backup.\n");
my $autosave = 'pod/perldelta/bug-fixes/#first.pod#';
write_or_die($autosave, "An Emacs autosave.\n");
is(tool_ok('ignores scratch files beside a fragment', @makedelta, 'list', 'fragments'),
    $files, 'scratch files are not listed');
is(tool_ok('renders a preview with an Emacs autosave present', @makedelta, 'assemble', '--stdout'),
    $draft, 'only saved fragments are assembled');
for my $file_spec ("$first.orig", "$first~", $autosave) {
    unlink $file_spec or die "Failed to remove '$file_spec': $!\n";
}

my $stray = 'pod/perldelta/bug-fixes/note.txt';
write_or_die($stray, "A note with the wrong extension.\n");
tool_fails(qr/Invalid perldelta fragment path '\Q$stray\E'/,
    'rejects a note that would otherwise be left out', @makedelta, 'list', 'fragments');
unlink $stray or die "Failed to unlink '$stray': $!\n";

write_or_die($first, "\xEF\xBB\xBFFirst fix in {{DELTA_VERSION}}.\n");
my $bom = tool_ok('accepts a fragment with a BOM', @makedelta, 'assemble', '--stdout', @version);
is($bom, $draft, 'a fragment BOM does not change the assembled text');

write_or_die($first, "=head2 Unexpected heading\n\nBody.\n");
tool_fails(qr/Unexpected document directive in '\Q$first\E'/,
    'rejects a heading inside a list fragment', @makedelta, 'assemble', '--stdout', @version);

write_or_die($first, "A fix in {{delta_version}}.\n");
tool_fails(qr/Unknown perldelta variable delta_version in '\Q$first\E'/,
    'rejects an unknown version token', @makedelta, 'assemble', '--stdout', @version);

write_or_die($first, "XXX\n");
tool_fails(qr/Unfilled perldelta fragment '\Q$first\E'/,
    'rejects a copy of the starter', @makedelta, 'assemble', '--stdout', @version);
write_or_die($first, "First fix in {{DELTA_VERSION}}.\n");

my $unnamed = 'pod/perldelta/platforms-changed/first.pod';
write_or_die($unnamed, "A change for some platform.\n");
tool_fails(qr/Expected '\Q$unnamed\E' to start with an =item NAME line/,
    'a platform note has to name its platform', @makedelta, 'assemble', '--stdout', @version);

chdir $root or die "Failed to enter '$root': $!\n";

my $corelist_draft = "$scratch/corelist.pod";
write_or_die($corelist_draft, $empty);

tool_ok('CoreList updates an empty draft', 'Porting/corelist-perldelta.pl',
    '--mode=update', '5.044000', '5.045005', $corelist_draft);

my $with_modules = slurp_or_die($corelist_draft);
like($with_modules, qr/=head2 Updated Modules and Pragmata\n\n=over 4\n\n=item \*/,
    'CoreList adds a missing subsection');
check_pod($with_modules, 'the CoreList update leaves valid POD');

SKIP: {
    local %ENV = %ENV;
    skip('This test needs git', 13) unless have_git();

    # Give the fixture its own Git history and configuration.
    delete @ENV{grep { /^GIT_/ } keys %ENV};
    chdir $scratch or die "Failed to enter '$scratch': $!\n";

    $ENV{GIT_CONFIG_NOSYSTEM} = 1;
    $ENV{GIT_CONFIG_GLOBAL} = "$scratch/gitconfig";
    write_or_die($ENV{GIT_CONFIG_GLOBAL}, '');
    $ENV{$_} = 'Perldelta fixture' for qw(GIT_AUTHOR_NAME GIT_COMMITTER_NAME);
    $ENV{$_} = 'fixture@example.invalid' for qw(GIT_AUTHOR_EMAIL GIT_COMMITTER_EMAIL);

    write_or_die('pod/perldelta.pod', $draft);
    fixture_git('init', '-q');
    fixture_git('add', '--', 'pod/perldelta.pod');
    fixture_git('commit', '-q', '-m', 'Release');

    # Rotation replaces the draft, so it must not lose edits that have not
    # been committed.
    for my $case (['unstaged', 0], ['staged', 1]) {
        my ($kind, $staged) = @$case;
        write_or_die('pod/perldelta.pod', $edited);
        fixture_git('add', '--', 'pod/perldelta.pod') if $staged;

        tool_fails(qr/pod\/perldelta\.pod has uncommitted edits/,
            "rotation refuses $kind edits to the draft", 'Porting/new-perldelta.pl');
        is(slurp_or_die('pod/perldelta.pod'), $edited, "rotation keeps $kind edits");
    }

    make_path('vms', 'win32');
    for my $file_spec (qw(
        Porting/manifest_lib.pl Porting/pod_rules.pl Makefile.SH
        vms/descrip_mms.template win32/Makefile win32/GNUmakefile win32/pod.mak
    )) {
        copy("$root/$file_spec", $file_spec)
            or die "Failed to copy '$root/$file_spec' to '$file_spec': $!\n";
    }

    write_or_die('MANIFEST', "README.linux\tPerl notes for Linux\n"
        . "pod/perldelta.pod\tPerl changes since previous version\n");
    write_or_die('pod/perl.pod', <<'POD');
=begin buildtoc

flag =g perltoc
flag =r perllinux

=end buildtoc

    perl                The Perl language
    perldelta           Perl changes since previous version
    perl54511delta      Perl changes in version 5.45.11
    perltoc             Perl table of contents
    perllinux           Perl notes for Linux

=for buildtoc __END__
POD

    fixture_git('tag', 'v5.45.12');
    fixture_git('commit', '-q', '-m', 'Edit the draft after tagging');
    my $alias = 'pod/perl54512delta.pod';
    write_or_die($alias, "A generated copy.\n") unless eval { symlink 'perldelta.pod', $alias };

    my ($rotation, $rotated, $errors) = run_tool('Porting/new-perldelta.pl',
        '--next-version', '5.47.0');
    ok($rotated && $errors =~ /The archive uses the tagged text/, 'rotates using the release tag')
        or diag($errors);
    like($rotation, qr/^    git add pod\/perl54512delta\.pod$/m,
        'lists the archive to stage');
    ok(!-l $alias, 'replaces the generated alias with a file');
    my $archived = $draft =~ s/\A=for comment makedelta [0-9a-f]{64}\n\n//r;
    $archived =~ s/^perldelta -/perl54512delta -/m;
    is(slurp_or_die($alias), $archived, 'archives the tagged POD with a new NAME and no draft digest');
    like(slurp_or_die('pod/perl.pod'), qr/^    perl54512delta      Perl changes in version 5\.45\.12$/m,
        'adds the archived delta to the POD index');
    is(slurp_or_die('pod/.gitignore'), "/perl5470delta.pod\n",
        'ignores the generated alias for the new version');

    my $next = slurp_or_die('pod/perldelta.pod');
    like($next, qr/^=for comment makedelta [0-9a-f]{64}\n\n.*^perldelta - what is new for perl v5\.47\.0$/ms,
        'the new draft has a digest and the next release in NAME');
    like($next, qr/describes differences between the 5\.45\.12 release\s+and the 5\.47\.0.*L<perl54512delta>/s,
        'the new draft describes the release transition and links to the archive');
    unlike($next, qr/First fix in /, 'the new draft starts without pending notes');

    chdir $root or die "Failed to enter '$root': $!\n";
}

done_testing();
