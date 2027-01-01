#!/usr/bin/perl
#
# Inspect and edit t/re/re_tests without breaking its tab-separated format.
# See the POD at the end, or run with --help.
#
# The style of this file is determined by:
#
# perltidy -w -ple -bbb -bbc -bbs -nolq -l=80 -noll -nola \
#   -isbc -nolc -otr -kis -ci=4 -se -sot -sct -nsbl -pt=2 -fs \
#   -fsb='#start-no-tidy' -fse='#end-no-tidy'

use v5.36;
use Cwd            qw(getcwd);
use File::Basename qw(dirname);
use File::Spec     ();
use Getopt::Long   qw(GetOptionsFromArray);
use Pod::Usage     qw(pod2usage);

# The columns of a test line, in the order t/re/regexp.t splits them.  It
# needs the first five on every line, and the comment is always the seventh.
# They are set up at compile time so the constants below can use them.
my (@COLUMNS, %COLUMN);

BEGIN {
    @COLUMNS = qw( pat subject result repl expect reason comment );
    %COLUMN  = map { $COLUMNS[$_] => $_ } 0 .. $#COLUMNS;
}
use constant {
    MIN_COLUMNS => 5,
    RESULT      => $COLUMN{result},
};

# The flags t/re/regexp.t understands in the result column.
my $FLAGS = "yncTMBbtsSae";

# Each command, with the options it takes after its name.
my %COMMANDS = (
    check => [ \&cmd_check ],
    find  => [ \&cmd_find, "field=s" ],
    show  => [ \&cmd_show ],
    add   => [
        \&cmd_add,
        qw( after=i before=i after-text=s before-text=s group=s ),
        map { "$_=s" } @COLUMNS
    ],
    group  => [ \&cmd_group, "comment=s", "seed=i" ],
    set    => [ \&cmd_set ],
    todo   => [ sub { cmd_todo(1, @_) } ],
    untodo => [ sub { cmd_todo(0, @_) } ],
    delete => [ \&cmd_delete ],
    run    => [ \&cmd_run, "perl=s" ],
);

my %opt = ("dry-run" => 0);
my ($root, $file);

# The line ending of t/re/re_tests, which read_lines() takes from the file.
my $EOL = "\n";

# The tree this tool belongs to, whose t/re/regexp.t runs a copy of
# re_tests that has none of its own.
my $TOOL_ROOT = File::Spec->rel2abs(
    File::Spec->catdir(dirname(__FILE__), File::Spec->updir));

exit main(@ARGV);

sub main (@args) {

    # The global options come before the command name; the command's own
    # options, and --dry-run, may come anywhere after it.
    # GetOptionsFromArray, not a Getopt::Long::Parser object, since the
    # parser's method of that name is missing from older releases.
    Getopt::Long::Configure(qw( require_order no_ignore_case ));
    GetOptionsFromArray(\@args, \%opt, "C=s", "dry-run|n", "help|h")
        or pod2usage(2);
    pod2usage(-verbose => 2, -exitval => 0) if $opt{help};

    my $name = shift @args // pod2usage(2);
    my ($code, @spec) =
        ($COMMANDS{$name} // pod2usage("Unknown command '$name'"))->@*;

    my %cmd_opt;
    Getopt::Long::Configure(qw( permute no_ignore_case ));
    GetOptionsFromArray(\@args, \%cmd_opt, @spec,
        "dry-run|n" => \$opt{"dry-run"})
        or pod2usage(2);

    $root = find_root($opt{C});
    $file = File::Spec->catfile($root, qw( t re re_tests ));
    return $code->(\%cmd_opt, @args);
}

sub fail (@msg) { die "re-tests: ", @msg, "\n" }

# Use the given directory, or the nearest one at or above the current
# directory that holds t/re/re_tests, so that this works from the top of a
# checkout or tarball and from inside t/.
sub find_root ($given) {
    my @try = ($given);
    if (!defined $given) {
        my @dirs = File::Spec->splitdir(getcwd());
        @try = map { File::Spec->catdir(@dirs[ 0 .. $_ ]) || "/" }
            reverse 0 .. $#dirs;
    }
    for my $dir (@try) {
        return $dir if -f File::Spec->catfile($dir, qw( t re re_tests ));
    }
    fail defined $given
        ? "no t/re/re_tests under $given"
        : "no t/re/re_tests here or above; use -C DIR";
}

# --- reading and writing the file ------------------------------------------
#
# The file is read and written as raw bytes, so its encoding survives an
# edit on any platform.  A Windows checkout may use CRLF line endings, so
# the line ending of the first line is used for every line written back.
# Only that ending is removed: a stray CR on another line stays in the
# text, where line_problems() reports it.  It is reported on every
# platform, although regexp.t reads such a line correctly on Windows,
# because the same file is misread everywhere else.  file_problems()
# reports a CRLF file off Windows.

sub read_lines () {
    open my $fh, "<:raw", $file or fail "$file: $!";
    my @lines = <$fh>;
    $EOL = "\r\n" if @lines && $lines[0] =~ /\r\n\z/;
    s/\Q$EOL\E\z|\n\z// for @lines;
    return \@lines;
}

# Write through a temporary file with the original's permissions, so an
# interrupted run cannot leave half a file behind.
sub write_lines ($lines) {
    my $tmp = "$file.tmp$$";
    my $ok  = open my $fh, ">:raw", $tmp;
    $ok &&= print $fh map { "$_$EOL" } @$lines;
    $ok &&= close $fh;
    $ok &&= chmod +(stat $file)[2] & 07777, $tmp;
    $ok &&= rename $tmp, $file;
    if (!$ok) {
        my $error = $!;
        unlink $tmp;
        fail "writing $file: $error";
    }
}

# The test t/re/regexp.t uses to decide that a line holds no test.
sub is_test ($line) {
    return $line =~ /\S/ && $line !~ /^\s*#/ && $line ne "__END__";
}

sub columns_of ($line) { return split /\t/, $line, scalar @COLUMNS }

# Join columns into a line, dropping empty trailing columns that
# t/re/regexp.t does not need.  When editing, @$orig holds the line's
# columns before the edit.  Empty columns the line already ended with
# stay, so an edit does not rewrite the parts of a line it did not touch;
# any others left at the end, such as a reason that only held the place of
# a comment now cleared, go.
#
# The result must still be a test: a pattern starting with "#", for one,
# would make regexp.t skip the line and report it as passing.
sub line_of ($columns, $orig = []) {
    my @col = map { $_ // "" } @$columns;

    my $last_used = (grep { $orig->[$_] ne "" } 0 .. $#$orig)[-1] // -1;
    while (@col > MIN_COLUMNS && $col[-1] eq "") {
        last if $#col < @$orig && $#col > $last_used;    # it ended this way
        pop @col;
    }

    my $line = join "\t", @col;
    is_test($line) or fail "'$line' would not be a test line";
    return $line;
}

# --- checking lines --------------------------------------------------------

# The ways a line can be misread by t/re/regexp.t, judged by the rules in its
# header.  A problem is a hash with the message and a level: an error fails
# a check and blocks an edit, a warning is only reported.
sub line_problems ($line) {
    return unless is_test($line);

    my @col = columns_of($line);
    return error("no tab, so regexp.t dies on this line") if @col < 2;

    my @problems;
    my $r = $col[RESULT] // "";

    # regexp.t uses the first five columns before it looks at the result,
    # under fatal warnings, so a shorter line stops the whole run.
    push @problems,
        error("only " . @col . " columns; regexp.t needs " . MIN_COLUMNS)
        if @col < MIN_COLUMNS;

    push @problems,
        error("result '$r' has unknown flag '$1'", "unknown flag $1")
        if $r =~ /([^$FLAGS])/;

    # regexp.t removes each flag once, so a repeated flag is left behind
    # and changes how the outcome is read.  It removes one of s and S, and
    # one of B and b, so each pair counts as a single flag.
    my %seen;
    my @dups = grep { $seen{ /[SsBb]/ ? lc : $_ }++ == 1 } split //, $r;
    push @problems,
        error("result '$r' repeats the flag '@dups'", "repeated flag @dups")
        if @dups;

    # Only a B or b skip may leave out the outcome.
    my $outcomes = () = $r =~ /[ync]/g;
    push @problems,
        error("result '$r' has more than one of y, n and c", "several outcomes")
        if $outcomes > 1;
    push @problems, error("result '$r' has none of y, n and c", "no outcome")
        if $outcomes == 0 && $r !~ /[Bb]/;

    # Only regexp_qr_embed_thr.t removes t.  Everywhere else the leftover t
    # makes regexp.t run a c or a tn line as a y.  An nt line would still
    # read as n, but the rule is kept simple: t goes with y only.
    push @problems, error("result '$r' combines t with n or c", "t with n or c")
        if $r =~ /t/ && $r =~ /[nc]/;

    push @problems, error("$COLUMNS[$_] contains a carriage return")
        for grep { $col[$_] =~ /\r/ } 0 .. $#col;

    # Usually a tab typed as spaces, but a few patterns test exactly this.
    push @problems,
        warning("pattern starts or ends with a space; was a tab meant?")
        if $col[0] =~ /\S/ && $col[0] =~ /^ | $/;

    return @problems;
}

# A problem's key names what is wrong without quoting the line, so an edit
# that changes the quoted text of an existing problem does not count as
# adding a new one.
sub error ($msg, $key = $msg) {
    return { level => "error", msg => $msg, key => $key };
}

sub warning ($msg, $key = $msg) {
    return { level => "warning", msg => $msg, key => $key };
}

# Every problem in the file, each with its line number.
sub file_problems ($lines) {
    my @problems = map {
        my $n = $_;
        map { +{ %$_, line => $n } } line_problems($lines->[ $n - 1 ]);
    } 1 .. @$lines;

    # regexp.t reads the file in text mode, which removes the CR of a CRLF
    # line ending only on Windows.  Elsewhere the CR stays in the last
    # column and changes what the test expects.
    unshift @problems, {
        error("CRLF line endings, which regexp.t misreads off Windows")->%*,
        line => 1
        }
        if $EOL eq "\r\n" && $^O ne "MSWin32";

    return @problems;
}

sub describe ($p) {
    return
          "line $p->{line}: "
        . ($p->{level} eq "warning" ? "warning: " : "")
        . $p->{msg};
}

# --- editing ---------------------------------------------------------------

# Show an edit, then write it unless it adds an error the file did not have
# already.  Problems are compared by key and counted, ignoring line
# numbers, since an insertion renumbers everything after it.
sub commit ($before, $after, @changes) {
    for my $change (@changes) {
        my ($n, $old, $new) = @$change;
        say "-$n: $old" if defined $old;
        say "+$n: $new" if defined $new;
    }

    my %had;
    $had{ $_->{key} }++ for file_problems($before);
    my @added = grep { !($had{ $_->{key} } && $had{ $_->{key} }--) }
        file_problems($after);

    say STDERR "re-tests: ", describe($_)
        for grep { $_->{level} eq "warning" } @added;
    if (my @errors = grep { $_->{level} eq "error" } @added) {
        say STDERR "re-tests: not writing $file; the edit would add:";
        say STDERR "  ", describe($_) for @errors;
        exit 1;
    }

    if ($opt{"dry-run"}) {
        say "(dry run: $file not changed)";
    }
    else {
        write_lines($after);
    }
    return 0;
}

# Apply $edit to the columns of each selected test line, and commit the
# lines it changed.  $edit returns false to leave a line alone.
sub edit_columns ($selectors, $edit) {
    my $lines = read_lines();
    my @n     = select_tests($lines, @$selectors);

    my @after = @$lines;
    my @changes;
    for my $n (@n) {
        my @orig = columns_of($lines->[ $n - 1 ]);
        my @col  = @orig;
        $edit->($n, \@col) or next;

        my $new = line_of(\@col, \@orig);
        next if $new eq $lines->[ $n - 1 ];
        push @changes, [ $n, $lines->[ $n - 1 ], $new ];
        $after[ $n - 1 ] = $new;
    }
    return @changes ? commit($lines, \@after, @changes) : 0;
}

# regexp.t splits a line into at most seven columns, so the last one, the
# comment, can hold a tab.  No column can hold a line break.
sub check_value ($name, $value) {
    fail "the $name value contains a line break" if $value =~ /[\n\r]/;
    fail "the $name value contains a tab"
        if $name ne "comment" && $value =~ /\t/;
}

# --- selecting lines -------------------------------------------------------

# Turn selectors into sorted, distinct line numbers: a number, a range such
# as 10-20, or /TEXT/ for every test line containing TEXT.
sub select_lines ($lines, @selectors) {
    @selectors or fail "give line numbers, ranges or /TEXT/";

    my %picked;
    for my $sel (@selectors) {
        my @n;
        if ($sel =~ m{\A/(.*)/\z}s) {
            my $text = $1;
            length $text or fail "an empty /TEXT/ would select every test";
            @n = grep {
                is_test($lines->[ $_ - 1 ])
                    && index($lines->[ $_ - 1 ], $text) >= 0
            } 1 .. @$lines;
            @n or fail "no test line contains '$text'";
        }
        elsif ($sel =~ /\A(\d+)(?:-(\d+))?\z/) {
            my ($from, $to) = ($1, $2 // $1);
            $from <= $to or fail "range '$sel' runs backwards";
            $_ >= 1 && $_ <= @$lines
                or fail "line $_ is out of range"
                for $from, $to;
            @n = $from .. $to;
        }
        else {
            fail "bad selector '$sel'";
        }
        $picked{$_} = 1 for @n;
    }
    return sort { $a <=> $b } keys %picked;
}

# As select_lines(), but only test lines.  A range skips the comments and
# blank lines inside it, since most sections have some; a single line
# number must name a test.
sub select_tests ($lines, @selectors) {
    @selectors or fail "give line numbers, ranges or /TEXT/";
    my %picked;
    for my $sel (@selectors) {
        my @n = select_lines($lines, $sel);
        if ($sel =~ /\A\d+\z/) {
            is_test($lines->[ $sel - 1 ])
                or fail "line $sel is not a test: $lines->[ $sel - 1 ]";
        }
        @n = grep { is_test($lines->[ $_ - 1 ]) } @n;
        @n or fail "'$sel' selects no test lines";
        $picked{$_} = 1 for @n;
    }
    return sort { $a <=> $b } keys %picked;
}

# --- commands --------------------------------------------------------------

sub cmd_check ($o, @args) {
    @args and fail "check takes no arguments; it checks the whole file";
    my @problems = file_problems(read_lines());
    my $errors   = grep { $_->{level} eq "error" } @problems;

    say describe($_) for @problems;
    say "$file: ",
         !$errors      ? "ok"
        : $errors == 1 ? "1 problem"
        :                "$errors problems";
    return $errors ? 1 : 0;
}

sub cmd_find ($o, @words) {
    @words or fail "find what?";
    my $col = $o->{field} // "";
    $col eq "" || exists $COLUMN{$col}
        or fail "no field '$col'; fields are @COLUMNS";

    my $lines = read_lines();
    my $hits  = 0;
    for my $n (1 .. @$lines) {
        my $line = $lines->[ $n - 1 ];
        next unless is_test($line);

        my $hay = $line;
        $hay = (columns_of($line))[ $COLUMN{$col} ] // "" if $col ne "";
        next if grep { index($hay, $_) < 0 } @words;

        show_line($n, $line);
        $hits++;
    }
    say STDERR "re-tests: no matches" unless $hits;
    return $hits ? 0 : 1;
}

sub cmd_show ($o, @selectors) {
    my $lines = read_lines();
    show_line($_, $lines->[ $_ - 1 ]) for select_lines($lines, @selectors);
    return 0;
}

sub show_line ($n, $line) {
    say "$n: $line";
    return unless is_test($line);

    my @col = columns_of($line);
    printf "    %-8s %s\n", $COLUMNS[$_], $col[$_] for 0 .. $#col;
}

sub cmd_add ($o, @args) {
    @args and fail "unexpected arguments: @args";
    defined $o->{$_} or fail "add needs --$_" for qw( pat subject result );
    check_value($_, $o->{$_}) for grep { defined $o->{$_} } @COLUMNS;

    # Every line needs the repl and expect columns, but only a y or c result
    # checks them, so otherwise they default to the usual "-".  A result
    # with no outcome, such as a bare b skip, is run as a y.
    my $checked = $o->{result} =~ /[yc]/ || $o->{result} !~ /[ync]/;
    if ($checked && !(defined $o->{repl} && defined $o->{expect})) {
        fail "result '$o->{result}' needs --repl and --expect";
    }
    my %default = (repl => "-", expect => "-");

    # A comment needs a reason column before it; the file fills it with "-".
    $default{reason} = "-" if defined $o->{comment};
    my $new = line_of([ map { $o->{$_} // $default{$_} } @COLUMNS ]);

    my $lines = read_lines();
    my $at    = insertion_point($lines, $o);
    my @after = @$lines;
    splice @after, $at, 0, $new;
    return commit($lines, \@after, [ $at + 1, undef, $new ]);
}

# The index at which to insert a line, from exactly one of the position
# options.  A text position must identify a single line.
sub insertion_point ($lines, $o) {
    my @given = grep { defined $o->{$_} }
        qw( after before after-text before-text group );
    @given == 1
        or fail "add needs one of --after, --before, --after-text,",
        " --before-text, --group";
    my $how = $given[0];

    # The end of a group is the first blank line after its heading, so
    # tests added one after another stay in order.
    if ($how eq "group") {
        my @h = grep {
            $lines->[$_] =~ /^\s*#/ && index($lines->[$_], $o->{group}) >= 0
        } first_test($lines) .. trailer($lines) - 1;
        @h == 1
            or fail "--group matches ", scalar(@h), " comment lines, not one";
        my $end = $h[0] + 1;
        $end++ while $end < @$lines && $lines->[$end] =~ /\S/;
        return $end;
    }

    my $n = $o->{$how};
    if ($how =~ /text/) {
        my @n =
            grep { index($lines->[ $_ - 1 ], $o->{$how}) >= 0 } 1 .. @$lines;
        @n == 1 or fail "--$how matches ", scalar(@n), " lines, not one";
        $n = $n[0];
    }
    $n >= 1 && $n <= @$lines or fail "line $n is out of range";

    my $at = $how =~ /^after/ ? $n : $n - 1;
    $at <= trailer($lines)
        or fail "line $n is among the lines kept at the end of the file";
    $at >= first_test($lines)
        or fail "line $n is in the header, before the first test";
    return $at;
}

# Start a new group of tests at a section boundary chosen at random.  New
# tests added at the end of the file conflict with every other branch that
# does the same; spread out, they rarely meet.
sub cmd_group ($o, @args) {
    @args and fail "unexpected arguments: @args";
    my $text = $o->{comment} // fail "group needs --comment";
    check_value("comment", $text);
    $text =~ s/\A\s*#?\s*//;
    length $text or fail "the --comment text is empty";

    my $lines = read_lines();

    # add --group finds the heading by its text, so it must be unique.
    grep { /^\s*#/ && index($_, $text) >= 0 } @$lines
        and fail "a comment already contains '$text'; choose another heading";

    my @at = section_starts($lines);
    @at or fail "no section boundary to start a group at";

    srand($o->{seed}) if defined $o->{seed};
    my $at = $at[ int rand @at ];

    # The group goes before the blank line that opens the next section, so
    # it is set off by blank lines on both sides.
    my @new   = ("", "# $text");
    my @after = @$lines;
    splice @after, $at, 0, @new;

    commit($lines, \@after,
        map { [ $at + $_ + 1, undef, $new[$_] ] } 0 .. $#new);
    say "Add its tests with: add --group '$text' ..." unless $opt{"dry-run"};
    return 0;
}

# The indexes of the blank lines that open a section: a blank line followed
# by a comment, after the first test and before the comments that must stay
# at the end of the file.
sub section_starts ($lines) {
    my $first = first_test($lines);
    $first < @$lines or return;

    # The range stops two lines short of the trailer, so a boundary is
    # always followed by a comment that starts an ordinary section.  Where
    # several blank lines come before the comment, the boundary is the
    # first of them, so a group placed there has one blank line above it.
    my $end = trailer($lines);
    my @starts;
    for my $i ($first + 1 .. $end - 2) {
        next if $lines->[$i] =~ /\S/ || $lines->[ $i - 1 ] !~ /\S/;
        my $j = $i;
        $j++ while $j < $end && $lines->[$j] !~ /\S/;
        push @starts, $i if $j < $end && $lines->[$j] =~ /^#/;
    }
    return @starts;
}

# The index of the first test line, or the number of lines if there is none.
sub first_test ($lines) {
    my ($at) = grep { is_test($lines->[$_]) } 0 .. $#$lines;
    return $at // scalar @$lines;
}

# The index of the comment that opens the lines kept at the end of the file,
# or the number of lines if there is none.
sub trailer ($lines) {
    my ($at) =
        grep { $lines->[$_] =~ /^# Keep these lines at the end/ } 0 .. $#$lines;
    return $at // scalar @$lines;
}

sub cmd_set ($o, $selector = undef, @assignments) {
    defined $selector && @assignments
        or fail "set SELECTOR FIELD=VALUE...";

    my %value;
    for (@assignments) {
        my ($name, $value) = /\A(\w+)=(.*)\z/s
            or fail "'$_' is not FIELD=VALUE";
        exists $COLUMN{$name} or fail "no field '$name'; fields are @COLUMNS";
        check_value($name, $value);
        $value{$name} = $value;
    }

    my @n = select_tests(read_lines(), $selector);
    @n == 1 or fail "set changes one test; '$selector' selects ", scalar(@n);

    return edit_columns(
        [$selector],
        sub ($n, $col) {
            my $had_reason = @$col > $COLUMN{reason};
            $col->[ $COLUMN{$_} ] = $value{$_} for keys %value;

            # As in add, a comment given to a line with no reason column
            # gets a "-" before it.  An existing empty reason stays.
            $col->[ $COLUMN{reason} ] = "-"
                if length($value{comment} // "")
                && !$had_reason
                && !exists $value{reason};
            return 1;
        });
}

# Add ($on) or remove the T flag.  It goes first, as in the existing lines.
sub cmd_todo ($on, $o, @selectors) {
    return edit_columns(
        \@selectors,
        sub ($n, $col) {
            my $r = $col->[RESULT] // "";
            if ($on == ($r =~ /T/)) {
                say "=$n: already ", $on ? "TODO" : "not TODO";
                return 0;
            }
            $col->[RESULT] = $on ? "T$r" : $r =~ s/T//r;
            return 1;
        });
}

sub cmd_delete ($o, @selectors) {
    my $lines = read_lines();
    my @n     = select_tests($lines, @selectors);

    my %gone  = map { $_ => 1 } @n;
    my @after = map { $lines->[ $_ - 1 ] } grep { !$gone{$_} } 1 .. @$lines;
    return commit($lines, \@after,
        map { [ $_, $lines->[ $_ - 1 ], undef ] } @n);
}

sub cmd_run ($o, @selectors) {
    my $lines = read_lines();
    my @n     = select_lines($lines, @selectors);

    # By default the perl running this tool, normally the one just built.
    # A path is resolved before changing directory; a bare name is left
    # for the PATH search.
    my $perl     = $o->{perl} // $^X;
    my $has_path = (File::Spec->splitpath($perl))[1] ne "";
    if ($has_path) {
        $perl = File::Spec->rel2abs($perl);
        -x $perl or fail "$perl is not executable";
    }

    # regexp.t runs from t/ and loads the modules of its own tree, so a
    # copy without one uses the regexp.t of the tree this tool is in.  It
    # takes the file to read after an iteration count.
    my $tests = File::Spec->rel2abs($file);
    my $t     = File::Spec->catdir($root, "t");
    $t = File::Spec->catdir($TOOL_ROOT, "t")
        unless -f File::Spec->catfile($t, qw( re regexp.t ));
    chdir $t or fail "$t: $!";

    my $failed = 0;
    for my $n (@n) {
        local $ENV{PERL_REGEXP_TEST_START} = $n;
        local $ENV{PERL_REGEXP_TEST_END}   = $n;

        open my $out, "-|", $perl, "re/regexp.t", 1, $tests
            or fail "$perl: $!";

        # Keep this test's result line and what follows it, up to the next
        # result or the plan regexp.t prints at the end: a failure is
        # followed by diagnostics, and the result line itself can run over
        # several lines when the test or the error has a newline in it.
        my ($ours, @got);
        while (my $line = <$out>) {
            $ours = $1 == $n if $line =~ /^(?:not )?ok (\d+)\b/;
            $ours = 0        if $line =~ /^1\.\.\d+/;
            push @got, $line if $ours;
        }
        my $exited_ok = close $out;

        # regexp.t can die after printing a result, so its exit status
        # counts too.
        print @got ? @got : "not ok $n - no result from re/regexp.t\n";

        # A failure is expected only when the line is flagged TODO, since the
        # comment and columns printed with a result could hold "# TODO".
        my $todo = is_test($lines->[ $n - 1 ])
            && ((columns_of($lines->[ $n - 1 ]))[RESULT] // "") =~ /T/;
        $failed++
            if !$exited_ok
            || !@got
            || ($got[0] =~ /^not ok/ && !($todo && $got[0] =~ /# TODO/));
    }
    return $failed ? 1 : 0;
}

__END__

=head1 NAME

Porting/re-tests.pl - inspect and edit t/re/re_tests safely

=head1 SYNOPSIS

  ./perl -Ilib Porting/re-tests.pl [-C DIR] [-n] COMMAND [ARGS]

  check
  find [--field FIELD] TEXT...
  show SELECTOR...
  group --comment TEXT [--seed N]
  add (--after N | --before N | --after-text T | --before-text T
       | --group T)
      --pat P --subject S --result R
      [--repl X] [--expect X] [--reason X] [--comment X]
  set SELECTOR FIELD=VALUE...
  todo SELECTOR...
  untodo SELECTOR...
  delete SELECTOR...
  run [--perl PERL] SELECTOR...

=head1 DESCRIPTION

F<t/re/re_tests> holds one regular expression test per line in up to
seven tab-separated columns, described in the header of F<t/re/regexp.t>.
Tabs and spaces look alike in most editors, and the flags in the result
column are easy to misplace, so a hand edit can silently change what a
test means.  This tool works on named columns instead.

Every edit shows each changed line before and after it.  It edits only test
lines, and refuses to make a test line into a comment or a blank line, since
F<t/re/regexp.t> would skip it and report it as passing.  Only B<group> adds
comments and blank lines, and no command adds a test to the header before the
first test or among the lines kept at the end of the file.  It checks the
whole file before writing it back, refusing any edit that would add an
error.

Line numbers are test numbers, since F<t/re/regexp.t> counts every line,
comments and blank lines included.  Adding or deleting a line renumbers
the tests after it.

The columns are named C<pat>, C<subject>, C<result>, C<repl>, C<expect>,
C<reason> and C<comment>.

The tool needs perl 5.36 or later.  The perl just built always
qualifies; F</usr/bin/perl>, named on its first line, may not.

=head1 OPTIONS

=over

=item B<-C> I<DIR>

Use F<DIR/t/re/re_tests>.  By default the tool uses the nearest directory
at or above the current one that contains F<t/re/re_tests>.

=item B<-n>, B<--dry-run>

Show the change without writing the file.  This, and each command's
own options, may also come anywhere after the command name.  Put C<-->
before a I<TEXT> or I<VALUE> argument that starts with C<->.

=back

=head1 SELECTORS

A selector is a line number, a range such as C<2365-2369>, or C</TEXT/>
for every test line containing I<TEXT>.  The text is matched literally,
not as a pattern.  Commands that edit tests skip the comments and blank
lines inside a range, but refuse a single line number that is not a
test.

=head1 COMMANDS

=over

=item B<check>

Report lines that F<t/re/regexp.t> would misread or die on: a line
with no tab or fewer than five columns, a carriage return inside a
column, an unknown or repeated flag in the result column, a result with
none or more than one of C<y>, C<n> and C<c> (only a C<B> or C<b> skip
may omit it), or C<t> combined with C<n> or C<c>, which only the
threaded qr-embed run removes before reading the outcome.  It also
warns about a pattern that starts or ends with a space, which is
usually a tab typed as spaces.  Warnings do not fail the check or block
an edit.

=item B<find> [B<--field> I<FIELD>] I<TEXT>...

Show test lines containing every I<TEXT>, in the whole line or in one
column.

=item B<show> I<SELECTOR>...

Show lines with their columns named.

=item B<group> B<--comment> I<TEXT> [B<--seed> I<N>]

Start a new group of tests: insert a blank line and the comment I<TEXT>
as its heading at a section boundary chosen at random, then add its
tests with C<add --group>.  Groups added at the end of the file by
several branches at once all conflict with each other; spread through
the file they rarely do.  A section boundary is a blank line followed
by a comment, after the first test and before the lines kept at the
end of the file.  B<--seed> makes the choice repeatable.

=item B<add>

Insert a test line built from the column options.  B<--group> I<T> adds
it at the end of the group whose heading comment contains I<T>, so tests
added one after another keep their order.  C<repl> and C<expect>
are required when the result is C<y> or C<c>, or has no outcome at all,
as a bare C<b> skip does, since F<t/re/regexp.t> then runs it as a C<y>.
They default to C<-> otherwise.

=item B<set> I<SELECTOR> I<FIELD>=I<VALUE>...

Change columns of one test line.  The selector must select exactly one
line.

=item B<todo> I<SELECTOR>..., B<untodo> I<SELECTOR>...

Add or remove the C<T> flag in the result column.

=item B<delete> I<SELECTOR>...

Remove test lines.

=item B<run> [B<--perl> I<PERL>] I<SELECTOR>...

Run the selected lines through F<t/re/regexp.t>, one at a time, using
C<PERL_REGEXP_TEST_START> and C<PERL_REGEXP_TEST_END>.  I<PERL> defaults
to the perl running this tool; a name without a directory is looked up
in C<PATH>.  Run the tool with the perl just built, or pass
C<--perl ./perl>, since F<t/re/regexp.t> loads the modules of the build
tree.  If the tree given by B<-C> has no F<t/re/regexp.t>, as with a
copy of F<re_tests>, the one in the tree this tool belongs to is used.
Exits non-zero if a test fails other than as a TODO.

=back

=head1 EXIT STATUS

0 on success.  B<check> exits 1 when the file has errors, B<find> when
nothing matches, and B<run> when a test fails other than as a TODO.  A
refused edit or a usage error exits non-zero.

=head1 EXAMPLES

Show the tests whose comment names a ticket, with their columns:

  ./perl -Ilib Porting/re-tests.pl find --field comment 'GH #19484'

Add a test after one of them, then run it:

  ./perl -Ilib Porting/re-tests.pl add --after 2167 \
      --pat '(A(*ACCEPT)B)' --subject AB --result y \
      --repl '$1' --expect A --comment 'ACCEPT inside a capture'
  ./perl -Ilib Porting/re-tests.pl run '/ACCEPT inside a capture/'

Start a group for a new ticket somewhere in the file, then add to it:

  ./perl -Ilib Porting/re-tests.pl group --comment 'GH #12345: ...'
  ./perl -Ilib Porting/re-tests.pl add --group 'GH #12345' \
      --pat 'a+b' --subject aab --result y --repl '$&' --expect aab

Mark a range of tests TODO while a fix is pending, then clear the flag:

  ./perl -Ilib Porting/re-tests.pl todo 2164-2167
  ./perl -Ilib Porting/re-tests.pl untodo 2164-2167

=cut
