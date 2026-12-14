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

chdir $root or die "Failed to enter '$root': $!\n";

done_testing();
