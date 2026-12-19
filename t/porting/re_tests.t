#!./perl -w
#
# Check that t/re/re_tests is well formed, using Porting/re-tests.pl, and
# that the tool's edits keep it that way.
#
# A malformed line does not always make t/re/regexp.t fail: a tab typed as
# spaces, or a stray flag in the result column, can quietly change what a
# test checks.  If this fails, run
#
#     ./perl -Ilib Porting/re-tests.pl check
#
# and fix the lines it reports.
#
# The style of this file is determined by:
#
# perltidy -w -ple -bbb -bbc -bbs -nolq -l=80 -noll -nola \
#   -isbc -nolc -otr -kis -ci=4 -se -sot -sct -nsbl -pt=2 -fs \
#   -fsb='#start-no-tidy' -fse='#end-no-tidy'

BEGIN {
    @INC = '..' if -f '../TestInit.pm';
}
use TestInit qw(T);    # T is chdir to the top level
use strict;
use warnings;
use File::Copy qw(copy);
use File::Path qw(make_path);
use File::Temp qw(tempdir);

require './t/test.pl';

skip_all("list-form pipe open is not available on VMS") if $^O eq "VMS";

my $tool = "Porting/re-tests.pl";

my $dir = tempdir(CLEANUP => 1);

# Run the tool and return its combined output and exit status.  The
# arguments include tabs, parentheses and $&, so pass them as a list rather
# than through a shell, whose quoting differs between platforms.
#
# A small script merges the child's STDERR into the pipe, then runs the
# tool with do(), turning an uncaught die into an exit status as perl
# itself would.  The tool always ends by calling exit, so a do() that
# returns at all has failed, perhaps without setting $@ because the file
# could not be read.  The wrapper is a file rather than a -e argument
# because Win32 builds the child's command line itself and would split the
# code at its quotes.
my $wrapper = "$dir/wrapper.pl";
open my $wfh, ">", $wrapper or die "$wrapper: $!";
print $wfh <<'END';
open STDERR, ">&", \*STDOUT or die "redirect STDERR: $!";
$0 = shift @ARGV;
do "./$0";
print STDERR $@ || "could not run $0: $!\n";
exit 255;
END
close $wfh or die "$wrapper: $!";

sub tool {
    open my $fh, "-|", $^X, "-Ilib", $wrapper, $tool, @_
        or die "run $tool: $!";
    my $out = do { local $/; <$fh> }
        // "";
    close $fh;

    # A child killed by a signal must not look like a success.
    return ($out, $? & 127 ? 128 + ($? & 127) : $? >> 8);
}

sub slurp {
    open my $fh, "<", $_[0] or die "$_[0]: $!";
    local $/;
    return scalar <$fh>;
}

sub spurt {
    my ($file, $text) = @_;
    open my $fh, ">", $file or die "$file: $!";
    print $fh $text;
    close $fh or die "$file: $!";
}

# --- the real file ---------------------------------------------------------

my ($out, $status) = tool("check");
is($status, 0, "t/re/re_tests passes the format check")
    or diag($out);

# --- edits, on a copy ------------------------------------------------------

make_path("$dir/t/re");
my $copy = "$dir/t/re/re_tests";
copy("t/re/re_tests", $copy) or die "copy: $!";
my $orig = slurp($copy);

sub line_at { (split /\n/, slurp($copy))[ $_[0] - 1 ] }

# New tests go at line $T, where the first test of the file is now.
my @orig_lines = split /\n/, $orig;
my ($T)        = map { $_ + 1 }
    grep { $orig_lines[$_] =~ /^[^#\s]/ && $orig_lines[$_] ne "__END__" }
    0 .. $#orig_lines;
sub lineT { line_at($T) }

($out, $status) = tool(
    -C => $dir,
    "add",    "--before", $T,
    "--pat",  "a(?:)b",   "--subject", "xab", "--result",  "y",
    "--repl", '$&',       "--expect",  "ab",  "--comment", "added by re_tests.t"
);
is($status, 0, "add succeeds") or diag($out);
my $added = "a(?:)b\txab\ty\t\$&\tab\t-\tadded by re_tests.t";
is(lineT(), $added, "add writes tab-separated columns");

($out, $status) =
    tool(-C => $dir, "find", "--field", "comment", "added by re_tests");
is($status, 0, "find succeeds");
like($out, qr/^$T: /m,              "find reports the line number");
like($out, qr/^\s+subject\s+xab$/m, "and names the columns");

($out, $status) = tool(-C => $dir, "todo", $T);
is($status, 0, "todo succeeds") or diag($out);
like(lineT(), qr/^a\(\?:\)b\txab\tTy\t/, "todo flags the result column");

($out, $status) = tool(-C => $dir, "todo", $T);
is($status, 0, "todo on a TODO line succeeds") or diag($out);
like($out,    qr/^=$T: already TODO/m,   "and says the line is already TODO");
like(lineT(), qr/^a\(\?:\)b\txab\tTy\t/, "without adding a second T");

($out, $status) = tool(-C => $dir, "untodo", "/added by re_tests.t/");
is($status, 0, "untodo succeeds") or diag($out);
like(lineT(), qr/^a\(\?:\)b\txab\ty\t/, "untodo removes the flag");

# --- edits that must be refused --------------------------------------------

($out, $status) = tool(-C => $dir, "set", $T, "subject=a\tb");
isnt($status, 0, "set refuses a value containing a tab");
like($out, qr/contains a tab/, "and says why");

# regexp.t splits at most seven columns, so the comment can hold a tab.
($out, $status) = tool(-C => $dir, "set", $T, "comment=has\ta tab");
is($status, 0, "set allows a tab in the comment") or diag($out);
($out, $status) = tool(-C => $dir, "set", $T, "comment=added by re_tests.t");
is(lineT(), $added, "and the comment can be restored") or diag($out);

($out, $status) = tool(-C => $dir, "set", $T, "result=yz");
isnt($status, 0, "set refuses an edit that breaks the result column");
like($out, qr/unknown flag 'z'/, "and says why");
unlike($out, qr/uninitialized/, "without warnings of its own");

($out, $status) = tool(
    -C => $dir,
    "add",   "--before", $T,
    "--pat", "a", "--subject", "a", "--result", "y"
);
isnt($status, 0, "add refuses a y result without repl and expect");
like($out, qr/needs --repl and --expect/, "and says why");

($out, $status) = tool(-C => $dir, "set", "$T-" . ($T + 1), "result=n");
isnt($status, 0, "set refuses a selector matching several lines");
like($out, qr/selects 2/, "and says why");

($out, $status) = tool(-C => $dir, "todo", "1");
isnt($status, 0, "edits refuse comment lines");
like($out, qr/line 1 is not a test/, "and says why");

# regexp.t would skip such a line and report it as passing.
($out, $status) = tool(-C => $dir, "set", $T, "pat=#a");
isnt($status, 0, "set refuses to turn a test into a comment");
like($out, qr/would not be a test line/, "and says why");

is(lineT(), $added, "refused edits leave the line alone");

# --- edits that only warn are written ---------------------------------------

($out, $status) = tool(-C => $dir, "set", $T, "subject=xyab");
is($status, 0, "set succeeds") or diag($out);
like(lineT(), qr/^a\(\?:\)b\txyab\ty\t/, "and changes only that column");

($out, $status) = tool(-C => $dir, "set", $T, "pat=a(?:)b ");
is($status, 0, "an edit that adds only a warning is written") or diag($out);
like(
    $out,
    qr/warning: pattern starts or ends with a space/,
    "and the warning is shown"
);
($out, $status) = tool(-C => $dir, "set", $T, "pat=a(?:)b", "subject=xab");
is($status, 0,      "set can change several columns at once") or diag($out);
is(lineT(), $added, "and changes them all");

($out, $status) = tool(-C => $dir, "set", $T, "comment=");
is($status, 0, "clearing the comment succeeds") or diag($out);
is(lineT(), "a(?:)b\txab\ty\t\$&\tab\t-", "and leaves no empty columns behind");
($out, $status) = tool(-C => $dir, "set", $T, "comment=added by re_tests.t");
is(lineT(), $added, "setting the comment again restores the line")
    or diag($out);

($out, $status) = tool(-C => $dir, "todo", "//");
isnt($status, 0, "an empty /TEXT/ is refused");
like($out, qr/empty \/TEXT\//, "and says why");

($out, $status) = tool(-C => $dir, "check", $T);
isnt($status, 0, "check refuses arguments");
like($out, qr/takes no arguments/, "and says so");

($out, $status) = tool(-C => $dir, "show", $T);
is($status, 0, "show succeeds") or diag($out);
like($out, qr/^$T: a\(\?:\)b\t/m,                    "show prints the line");
like($out, qr/^\s+comment\s+added by re_tests\.t$/m, "and names its columns");

# A line whose reason column is empty keeps it empty when a comment is
# set; only a line with no reason column gets a "-".
my @now = split /\n/, slurp($copy);
my ($er) =
    grep { $now[ $_ - 1 ] =~ /^[^#\t][^\t]*(?:\t[^\t]*){4}\t\t\S/ } 1 .. @now;
SKIP: {
    skip("no test line has an empty reason and a comment", 3) unless $er;
    my $er_line = $now[ $er - 1 ];
    ($out, $status) = tool(-C => $dir, "set", $er, "comment=changed");
    is($status, 0, "set on a line with an empty reason succeeds") or diag($out);
    like(line_at($er), qr/\t\tchanged\z/, "and leaves the reason empty");
    ($out, $status) =
        tool(-C => $dir, "set", $er, "comment=" . (split /\t/, $er_line, 7)[6]);
    is(line_at($er), $er_line, "and the comment can be put back");
}

($out, $status) = tool(-C => $dir, "show", ($T + 1) . "-$T");
isnt($status, 0, "a backwards range is refused");
like($out, qr/runs backwards/, "and says why");

($out, $status) = tool(-C => $dir, "frobnicate");
isnt($status, 0, "an unknown command is refused");
like($out, qr/Unknown command/, "and says so");

# --- positions for add ------------------------------------------------------

my @new = ("--pat", "q", "--subject", "x", "--result", "n");

($out, $status) = tool(-C => $dir, "add", "--before", $T, @new);
is($status,         0,               "add --before succeeds") or diag($out);
is(line_at($T),     "q\tx\tn\t-\t-", "and inserts before that line");
is(line_at($T + 1), $added,          "moving it down");
($out, $status) = tool(-C => $dir, "delete", $T);
is($status, 0, "and the inserted line can be deleted again") or diag($out);

($out, $status) =
    tool(-C => $dir, "add", "--after-text", "added by re_tests.t", @new);
is($status,         0,               "add --after-text succeeds") or diag($out);
is(line_at($T + 1), "q\tx\tn\t-\t-", "and inserts after the matching line");
($out, $status) = tool(-C => $dir, "delete", $T + 1);
is($status, 0, "and that line can be deleted again") or diag($out);

($out, $status) = tool(-C => $dir, "add", "--before-text", "abc", @new);
isnt($status, 0, "add refuses text that matches several lines");
like($out, qr/matches \d+ lines, not one/, "and says why");

# --- dry runs and deletion -------------------------------------------------

($out, $status) = tool(-C => $dir, "delete", $T, "-n");
is($status, 0, "a dry run succeeds");
like($out,         qr/dry run/,              "and says so");
like(slurp($copy), qr/added by re_tests\.t/, "and leaves the file alone");

($out, $status) = tool(-C => $dir, "find", "no test has this text");
is($status, 1, "find without a match returns 1");

($out, $status) = tool(-C => $dir, "delete", "/added by re_tests.t/");
is($status,      0,     "delete succeeds");
is(slurp($copy), $orig, "and restores the original file");

# --- CRLF line endings ------------------------------------------------------

# A checkout may have CRLF line endings, which t/re/regexp.t reads
# correctly only on Windows; the tool must accept them and keep them.
my $crlf_dir = tempdir(CLEANUP => 1);
make_path("$crlf_dir/t/re");
my $crlf = "$crlf_dir/t/re/re_tests";
open my $cfh, ">:raw", $crlf or die "$crlf: $!";
print $cfh map { "$_\r\n" } split /\n/, $orig;
close $cfh or die "$crlf: $!";

# Only Windows reads such a file correctly, so check reports it elsewhere.
($out, $status) = tool(-C => $crlf_dir, "check");
if ($^O eq "MSWin32") {
    is($status, 0, "check accepts CRLF line endings on Windows") or diag($out);
}
else {
    isnt($status, 0, "check reports CRLF line endings off Windows");
    like($out, qr/CRLF line endings/, "and says why");
}

($out, $status) = tool(-C => $crlf_dir, "todo", "/abc\tabc\ty\t/");
is($status, 0, "an edit succeeds on a CRLF file") or diag($out);
open $cfh, "<:raw", $crlf or die "$crlf: $!";
my $raw = do { local $/; <$cfh> };
close $cfh;
unlike($raw, qr/(?<!\r)\n/, "and keeps CRLF on every line");

# A CRLF line in an LF file, as a paste from a Windows editor leaves it,
# keeps its CR in the last column when regexp.t reads it off Windows.
# The line is found by content, since the header of the file can grow.
my @mixed     = split /\n/, $orig, -1;
my ($cr_line) = grep { $mixed[ $_ - 1 ] =~ /^abc\tabc\ty\t/ } 1 .. @mixed;
$mixed[ $cr_line - 1 ] .= "\r";
open $cfh, ">:raw", $crlf or die "$crlf: $!";
print $cfh join "\n", @mixed;
close $cfh or die "$crlf: $!";

($out, $status) = tool(-C => $crlf_dir, "check");
isnt($status, 0, "check reports a CRLF line in an LF file");
like(
    $out,
    qr/^line $cr_line: \w+ contains a carriage return/m,
    "and names the line"
);

# --- the check itself ------------------------------------------------------

# A line typed with spaces instead of tabs, a line with too few columns,
# a result with two outcomes, a result using the threads-only t flag, and
# results with a flag that regexp.t would remove only once.
open my $fh, ">>", $copy or die "$copy: $!";
print $fh "abc    abc    y\n";
print $fh "abc\tabc\tn\n";
print $fh "abc\tabc\tyn\t\$&\tabc\n";
print $fh "abc\tabc\ttn\t-\t-\n";
print $fh "abc\tabc\tTTn\t-\t-\n";
print $fh "abc\tabc\tsSn\t-\t-\n";
print $fh "abc\tabc\tT\t-\t-\n";
close $fh or die "$copy: $!";

($out, $status) = tool(-C => $dir, "check");
isnt($status, 0, "check fails on malformed lines");
like($out, qr/no tab/,                      "it reports a line without tabs");
like($out, qr/only 3 columns/,              "it reports a short line");
like($out, qr/more than one of y, n and c/, "it reports a doubled outcome");
like($out, qr/combines t with n or c/,      "it reports t with n");
like($out, qr/repeats the flag 'T'/,        "it reports a repeated flag");
like($out, qr/repeats the flag 'S'/,        "and counts s and S as one");
like($out, qr/has none of y, n and c/,      "it reports a missing outcome");

# --- running tests ---------------------------------------------------------

# Run a plain test from the real file, found by content since line numbers
# change as tests are added.
my @real    = split /\n/, slurp("t/re/re_tests");
my ($plain) = grep { $real[ $_ - 1 ] =~ /^abc\tabc\ty\t/ } 1 .. @real;

SKIP: {
    skip("no plain abc test in t/re/re_tests", 2) unless $plain;
    ($out, $status) = tool("run", $plain);
    is($status, 0, "run succeeds") or diag($out);
    like($out, qr/^ok $plain\b/m, "and reports regexp.t's result");
}

# A copy has no regexp.t of its own, so it is run by this tree's.  Each
# added test matches where it should not, so it fails; marked TODO, the
# failure is expected and run succeeds.
my $fail_dir = "$dir/fail";
make_path("$fail_dir/t/re");
my @fail_lines = split /\n/, $orig;
push @fail_lines, "abc\tabc\tn\t-\t-\t\tdeliberately wrong",
    "abc\tabc\tTn\t-\t-\t\tdeliberately todo",
    "abc\tabc\tn\t-\t-\t\tnot flagged # TODO";
spurt("$fail_dir/t/re/re_tests", join "\n", @fail_lines, "");

($out, $status) = tool(-C => $fail_dir, "run", "/deliberately todo/");
is($status, 0, "run does not fail on a failing TODO test") or diag($out);
like($out, qr/^not ok \d+.*# TODO/m, "and shows it failing as TODO");

($out, $status) = tool(-C => $fail_dir, "run", "/deliberately wrong/");
isnt($status, 0, "run fails on a failing test");
like($out, qr/^not ok \d+/m, "and shows regexp.t's result");
unlike($out, qr/^1\.\.\d+/m, "but not the plan printed after the test");

($out, $status) = tool(-C => $fail_dir, "run", "/not flagged/");
isnt($status, 0, "a comment saying # TODO does not make a failure expected");

# --- starting a group ------------------------------------------------------

# A new group goes at a randomly chosen section boundary, so branches that
# add tests rarely edit the same place.  A seed makes the choice repeatable.
my $group_dir = "$dir/group";
make_path("$group_dir/t/re");
spurt("$group_dir/t/re/re_tests", $orig);

($out, $status) = tool(-C => $group_dir, "group");
isnt($status, 0, "group needs a comment");
like($out, qr/needs --comment/, "and says so");

($out, $status) = tool(
    -C => $group_dir,
    "group", "--seed", 1, "--comment", "group added by re_tests.t"
);
is($status, 0, "group succeeds") or diag($out);

my @glines = split /\n/, slurp("$group_dir/t/re/re_tests"), -1;
my ($gh) = grep { $glines[$_] eq "# group added by re_tests.t" } 0 .. $#glines;
ok(defined $gh, "group adds its heading as a comment");
is($glines[ $gh - 1 ], "", "after a blank line");
is($glines[ $gh + 1 ], "", "and before the blank line of the next section");

# A boundary may have several blank lines; the next section's comment
# follows the last of them.
my ($next) = grep { $glines[$_] =~ /\S/ } $gh + 1 .. $#glines;
like($glines[$next], qr/^#/, "which starts with a comment");
ok(
    scalar(grep { $_ < $gh && $glines[$_] =~ /^[^#\s][^\t]*\t/ } 0 .. $#glines),
    "the group comes after the first test"
);
ok(
    scalar(
        grep { $_ > $gh && $glines[$_] =~ /^# Keep these lines at the end/ }
            0 .. $#glines
    ),
    "and before the lines kept at the end of the file"
);

for my $t ([ "a", "first" ], [ "b", "second" ]) {
    ($out, $status) = tool(
        -C => $group_dir,
        "add",       "--group", "group added by re_tests.t",
        "--pat",     $t->[0],   "--subject", $t->[0], "--result", "y",
        "--repl",    '$&',      "--expect",  $t->[0],
        "--comment", "$t->[1] in the group"
    );
    is($status, 0, "add --group succeeds") or diag($out);
}
@glines = split /\n/, slurp("$group_dir/t/re/re_tests"), -1;
like($glines[ $gh + 1 ], qr/\tfirst in the group$/,  "tests added to a group");
like($glines[ $gh + 2 ], qr/\tsecond in the group$/, "stay in order");
is($glines[ $gh + 3 ], "", "and end the group");

($out, $status) = tool(-C => $group_dir, "check");
is($status, 0, "the file is still well formed") or diag($out);

($out, $status) = tool(
    -C => $group_dir,
    "group", "--comment", "group added by re_tests.t"
);
isnt($status, 0, "group refuses a heading that is already used");
like($out, qr/already contains/, "and says why");

# A range may span the blank and comment lines of a section; only its
# tests are edited.
my $range = $gh . "-" . ($gh + 4);
($out, $status) = tool(-C => $group_dir, "todo", $range);
is($status, 0, "todo on a range with comment lines succeeds") or diag($out);
@glines = split /\n/, slurp("$group_dir/t/re/re_tests"), -1;
is(scalar(grep { /\tTy\t/ } @glines[ $gh + 1, $gh + 2 ]),
    2, "and flags each test in it");
($out, $status) = tool(-C => $group_dir, "untodo", $range);
is($status, 0, "untodo on the same range succeeds") or diag($out);
($out, $status) = tool(-C => $group_dir, "todo", $gh + 1);
isnt($status, 0, "but a single comment line is still refused");

# A comment set on a line with no reason column gets a "-" reason before it.
my ($five) =
    grep { $glines[ $_ - 1 ] =~ /^[^#\t][^\t]*(?:\t[^\t]*){4}\z/ } 1 .. @glines;
($out, $status) = tool(-C => $group_dir, "set", $five, "comment=now commented");
is($status, 0, "set adds a comment to a line without one") or diag($out);
like(
    (split /\n/, slurp("$group_dir/t/re/re_tests"))[ $five - 1 ],
    qr/\t-\tnow commented\z/,
    "with a - in the reason column"
);

($out, $status) = tool(-C => $group_dir, "todo");
isnt($status, 0, "an edit without a selector is refused");
like($out, qr/give line numbers/, "and says what to give");

($out, $status) = tool(
    -C => $group_dir,
    "add",      "--group", "#",      "--pat", "a",        "--subject", "a",
    "--result", "y",       "--repl", '$&',    "--expect", "a"
);
isnt($status, 0, "add --group refuses a heading that is not unique");
like($out, qr/matches \d+ comment lines, not one/, "and says why");

# Nothing goes among the lines kept at the end of the file, and a
# position must be a line of the file.
my $nlines = () = slurp("$group_dir/t/re/re_tests") =~ /\n/g;
for my $pos ([ "--after", $nlines ], [ "--after-text", "# Keep these lines" ]) {
    ($out, $status) = tool(
        -C => $group_dir,
        "add",      @$pos, "--pat",  "a",  "--subject", "a",
        "--result", "y",   "--repl", '$&', "--expect",  "a"
    );
    isnt($status, 0, "add $pos->[0] refuses the end of the file");
    like($out, qr/kept at the end of the file/, "and says why");
}
($out, $status) = tool(
    -C => $group_dir,
    "add",      "--group", "Keep these lines", "--pat", "a", "--subject", "a",
    "--result", "y",       "--repl",           '$&',    "--expect", "a"
);
isnt($status, 0, "add --group does not treat the end of the file as a group");
($out, $status) = tool(
    -C => $group_dir,
    "add",      "--after", $nlines + 1, "--pat", "a",        "--subject", "a",
    "--result", "y",       "--repl",    '$&',    "--expect", "a"
);
isnt($status, 0, "add refuses a line past the end");
like($out, qr/out of range/, "and says why");

($out, $status) = tool(
    -C => $group_dir,
    "add",      "--before", 1,        "--pat", "a",        "--subject", "a",
    "--result", "y",        "--repl", '$&',    "--expect", "a"
);
isnt($status, 0, "add refuses a line in the header");
like($out, qr/in the header/, "and says why");

($out, $status) = tool(
    -C => $group_dir,
    "add",      "--group", "full format", "--pat", "a",        "--subject", "a",
    "--result", "y",       "--repl",      '$&',    "--expect", "a"
);
isnt($status, 0, "add --group does not treat the header as a group");

# --- a file that already has an error ---------------------------------------

# An edit that only changes the text of an existing problem is allowed:
# marking a test with an unknown flag as TODO leaves that flag unknown.
my $bad_dir = "$dir/bad";
make_path("$bad_dir/t/re");
spurt("$bad_dir/t/re/re_tests", join "\n", @fail_lines,
    "abc\tabc\tyz\t-\t-\t\tunknown flag", "");

($out, $status) = tool(-C => $bad_dir, "todo", "/unknown flag/");
is($status, 0, "an edit that keeps an existing error is allowed")
    or diag($out);
like($out, qr/^\+\d+: abc\tabc\tTyz\t/m, "and the flag is added");

done_testing();
