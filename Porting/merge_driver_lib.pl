use strict;
use warnings;

=head1 NAME

Porting/merge_driver_lib.pl - shared code for the git merge drivers

=head1 SYNOPSIS

    require "$dir/merge_driver_lib.pl";
    MergeDriver::run(\&merge, @ARGV);

=head1 DESCRIPTION

Support code for F<Porting/merge_manifest> and
F<Porting/merge_maintainers>: argument handling, reading and writing the
files git supplies, falling back to C<git merge-file>, and installing the
drivers into a clone.

A merge function receives the base, ours and theirs versions as lists of
lines without line terminators. It returns an array reference holding the
merged lines, or dies with a reason. Any death makes the driver decline:
it then produces exactly the result of C<git merge-file>, conflict markers
included, and exits with that command's status.

=cut

package MergeDriver;

use File::Copy ();
use File::Spec ();
use File::Temp ();
use Getopt::Long ();

# The drivers we know how to install. The attribute patterns are
# anchored at the top of the tree, so that MANIFEST files in cpan/ and
# dist/ keep the normal merge.
our %DRIVERS = (
    'perl-manifest' => {
        script  => 'merge_manifest',
        pattern => '/MANIFEST',
        name    => 'MANIFEST merge driver (Porting/merge_manifest)',
    },
    'perl-maintainers' => {
        script  => 'merge_maintainers',
        pattern => '/Porting/Maintainers.pl',
        name    => 'Porting/Maintainers.pl merge driver '
                 . '(Porting/merge_maintainers)',
    },
);

# Files copied into the install directory. The drivers find their
# libraries next to themselves.
our @INSTALL_FILES = qw(
    merge_manifest merge_maintainers merge_driver_lib.pl manifest_lib.pl
);

our $INSTALL_SUBDIR = 'perl-merge-drivers';

sub read_raw {
    my ($file) = @_;

    open my $fh, '<:raw', $file
        or die "can't read '$file': $!\n";
    local $/;
    my $data = <$fh>;
    close $fh;

    return $data // '';
}

# Split file contents into lines. Returns a hash with the lines, the line
# terminator ("\n" or "\r\n", undef for an empty file) and whether the
# last line was terminated (undef for an empty file). Dies on a mixture
# of terminators, since we could not reproduce it.
sub split_lines {
    my ($data, $what) = @_;

    return { lines => [], eol => undef, final_nl => undef }
        if $data eq '';

    my $final_nl = $data =~ /\n\z/ ? 1 : 0;
    my @lines = split /\n/, $data, -1;
    pop @lines if $final_nl;

    # Every line that was followed by "\n" must agree about a "\r". An
    # unterminated last line can't tell us, so it must not end in "\r".
    my $terminated = $final_nl ? @lines : @lines - 1;
    my $cr = 0;
    for my $i (0 .. $terminated - 1) {
        $cr++ if $lines[$i] =~ s/\r\z//;
    }
    die "$what has mixed line endings\n"
        if $cr && $cr != $terminated;
    die "$what ends with a bare carriage return\n"
        if !$final_nl && $lines[-1] =~ /\r\z/;

    my $eol = !$terminated ? undef : $cr ? "\r\n" : "\n";

    return { lines => \@lines, eol => $eol, final_nl => $final_nl };
}

# Three-way merge of a single value, where undef means "absent".
# Returns (1, $value) on success and an empty list on a conflict.
sub merge_value {
    my ($base, $ours, $theirs) = @_;

    my $same = sub {
        my ($x, $y) = @_;
        return !defined $x && !defined $y
            || defined $x && defined $y && $x eq $y;
    };

    return (1, $ours) if $same->($ours, $theirs);
    return (1, $theirs) if $same->($base, $ours);
    return (1, $ours) if $same->($base, $theirs);
    return;
}

# Merge the line terminator and final newline settings. A version with
# no opinion (an empty file) is ignored.
sub merge_layout {
    my ($b, $o, $t) = @_;
    my %out;

    for my $key (qw(eol final_nl)) {
        my @have = map { defined $_->{$key} ? $_->{$key} : () } $o, $t;
        my ($ok, $value);
        if (@have == 2) {
            ($ok, $value) = merge_value($b->{$key}, $o->{$key}, $t->{$key});
            die "$key changed differently on both sides\n" unless $ok;
        }
        else {
            $value = $have[0] // $b->{$key};
        }
        $out{$key} = $value;
    }

    $out{eol}      //= "\n";
    $out{final_nl} //= 1;

    return \%out;
}

sub join_lines {
    my ($lines, $layout) = @_;

    return '' unless @$lines;

    my $text = join $layout->{eol}, @$lines;
    $text .= $layout->{eol} if $layout->{final_nl};

    return $text;
}

# Replace $file with $data without leaving it half written.
sub write_file {
    my ($file, $data) = @_;

    my ($vol, $dir) = File::Spec->splitpath($file);
    $dir = File::Spec->catpath($vol, $dir, '');
    $dir = '.' if $dir eq '';

    my $tmp = File::Temp->new(DIR => $dir, UNLINK => 0);
    binmode $tmp;
    print {$tmp} $data
        or die "can't write '$tmp': $!\n";
    close $tmp
        or die "can't close '$tmp': $!\n";

    # Restore the exact mode git gave the file. File::Temp's PERMS option
    # is subject to the umask.
    my @st = stat $file;
    chmod $st[2] & 07777, "$tmp" if @st;

    rename "$tmp", $file
        or do {
            my $err = $!;
            unlink "$tmp";
            die "can't rename '$tmp' to '$file': $err\n";
        };

    return;
}

# Do what git would have done without a merge driver: a normal text merge
# written to the "ours" file. Returns the exit status to use.
sub fall_back {
    my (%opt) = @_;

    my @cmd = (
        'git', 'merge-file',
        '-L', 'ours', '-L', 'base', '-L', 'theirs',
    );

    push @cmd, "--marker-size=$opt{marker_size}" if $opt{marker_size};

    push @cmd, $opt{ours}, $opt{base}, $opt{theirs};

    my $rc = system @cmd;

    # git merge-file exits with the number of conflicts, or a negative
    # value on error. Either way the user has to look at it.
    return 2 if $rc == -1 || $rc & 127;
    return $rc >> 8 ? 1 : 0;
}

sub usage_error {
    my ($script, $msg) = @_;

    require Pod::Usage;
    Pod::Usage::pod2usage(
        -input   => $script,
        -message => $msg,
        -exitval => 2,
        -verbose => 0,
    );
}

# Entry point for a driver script. $merge is the merge function, $script
# the path of the calling script (for --help).
sub run {
    my ($merge, $script, @args) = @_;

    my %opt;
    my $ok = Getopt::Long::GetOptionsFromArray(
        \@args, \%opt,
        'help|h', 'install', 'uninstall', 'quiet|q', 'marker-size=i',
        'no-fallback',
    );
    usage_error($script, '') unless $ok;

    if ($opt{help}) {
        require Pod::Usage;
        Pod::Usage::pod2usage(-input => $script, -exitval => 0,
                              -verbose => 2);
    }

    if ($opt{install} || $opt{uninstall}) {
        usage_error($script, "--install and --uninstall take no files\n")
            if @args;
        usage_error($script, "use only one of --install and --uninstall\n")
            if $opt{install} && $opt{uninstall};
        return $opt{install} ? install($script) : uninstall();
    }

    usage_error($script, "expected BASE OURS THEIRS [PATH]\n")
        unless @args == 3 || @args == 4;

    my ($base, $ours, $theirs, $path) = @args;
    $path //= $ours;

    (my $name = $script) =~ s{.*[/\\]}{};

    my $result = eval {
        my @v = map { split_lines(read_raw($_->[0]), $_->[1]) }
            [$base, 'base'], [$ours, 'ours'], [$theirs, 'theirs'];

        my $layout = merge_layout(@v);
        my $lines  = $merge->(map { $_->{lines} } @v);

        join_lines($lines, $layout);
    };

    return 0 if defined $result && eval { write_file($ours, $result); 1 };

    my $why = $@ || "unknown failure\n";
    print STDERR "$name: $path: not merged automatically: $why"
        unless $opt{quiet};

    # --no-fallback is for testing and replaying history: report the
    # decision without touching the files.
    return 1 if $opt{'no-fallback'};

    return fall_back(
        base => $base, ours => $ours, theirs => $theirs,
        marker_size => $opt{'marker-size'},
    );
}

sub git_lines {
    my (@cmd) = @_;

    open my $fh, '-|', 'git', @cmd
        or die "can't run git @cmd: $!\n";
    my @out = <$fh>;
    close $fh
        or die "git @cmd failed\n";
    chomp @out;

    return @out;
}

sub common_dir {
    my ($dir) = git_lines(qw(rev-parse --path-format=absolute
                             --git-common-dir));
    die "not inside a git repository\n" unless defined $dir && length $dir;
    return $dir;
}

# Shell-quote for the driver command line git hands to the shell.
sub shell_quote {
    my ($s) = @_;
    $s =~ s/'/'\\''/g;
    return "'$s'";
}

sub attributes_file {
    my ($common) = @_;
    return File::Spec->catfile($common, 'info', 'attributes');
}

sub read_attributes {
    my ($file) = @_;
    return () unless -e $file;
    open my $fh, '<', $file or die "can't read '$file': $!\n";
    my @lines = <$fh>;
    close $fh;
    chomp @lines;
    return @lines;
}

sub write_attributes {
    my ($file, @lines) = @_;
    my $text = join '', map { "$_\n" } @lines;
    write_file($file, $text);
}

sub install {
    my ($script) = @_;

    my $common = common_dir();
    my ($volume, $dirs) = File::Spec->splitpath(File::Spec->rel2abs($script));
    my $src    = File::Spec->catpath($volume, $dirs, '');
    my $dest   = File::Spec->catdir($common, $INSTALL_SUBDIR);

    # Copy the drivers out of the working tree, so they keep working in
    # every worktree and while checking out branches that predate them.
    unless (-d $dest) {
        mkdir $dest or die "can't create '$dest': $!\n";
    }
    for my $f (@INSTALL_FILES) {
        my $from = File::Spec->catfile($src, $f);
        my $to   = File::Spec->catfile($dest, $f);
        next if File::Spec->rel2abs($from) eq File::Spec->rel2abs($to);
        File::Copy::copy($from, $to)
            or die "can't copy '$from' to '$to': $!\n";
        chmod 0755, $to if $f !~ /\.pl\z/;
    }

    my $attr = attributes_file($common);
    my $info = File::Spec->catdir($common, 'info');
    unless (-d $info) {
        mkdir $info or die "can't create '$info': $!\n";
    }
    my @attr = read_attributes($attr);
    my %have = map { $_ => 1 } @attr;

    for my $drv (sort keys %DRIVERS) {
        my $d    = $DRIVERS{$drv};
        my $line = "$d->{pattern} merge=$drv";
        push @attr, $line unless $have{$line};

        # Git runs the driver through a POSIX shell, even on Windows,
        # and perl accepts forward slashes there too.
        (my $script = File::Spec->catfile($dest, $d->{script})) =~ tr{\\}{/};
        my $cmd = join ' ', 'perl', shell_quote($script),
            '--marker-size=%L', '%O', '%A', '%B', '%P';

        system('git', 'config', '--local', "merge.$drv.name", $d->{name})
            == 0 or die "git config failed\n";
        system('git', 'config', '--local', "merge.$drv.driver", $cmd)
            == 0 or die "git config failed\n";
    }
    write_attributes($attr, @attr);

    print "Installed merge drivers in $dest\n";
    return 0;
}

sub uninstall {
    my $common = common_dir();

    my $attr = attributes_file($common);
    if (-e $attr) {
        my %drop = map { ("$DRIVERS{$_}{pattern} merge=$_" => 1) }
            keys %DRIVERS;
        write_attributes($attr, grep { !$drop{$_} } read_attributes($attr));
    }

    # Fails harmlessly when a section is absent, so hide git's complaint.
    open my $saved_out, '>&', \*STDOUT or die "Can't dup STDOUT: $!\n";
    open my $saved_err, '>&', \*STDERR or die "Can't dup STDERR: $!\n";
    open STDOUT, '>', File::Spec->devnull or die "Can't redirect STDOUT: $!\n";
    open STDERR, '>&', \*STDOUT or die "Can't redirect STDERR: $!\n";
    for my $drv (sort keys %DRIVERS) {
        system 'git', 'config', '--local', '--remove-section', "merge.$drv";
    }
    open STDOUT, '>&', $saved_out or die "Can't restore STDOUT: $!\n";
    open STDERR, '>&', $saved_err or die "Can't restore STDERR: $!\n";

    my $dest = File::Spec->catdir($common, $INSTALL_SUBDIR);
    if (-d $dest) {
        unlink map { File::Spec->catfile($dest, $_) } @INSTALL_FILES;
        rmdir $dest;
    }

    print "Removed merge drivers\n";
    return 0;
}

1;
