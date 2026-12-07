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

done_testing();
