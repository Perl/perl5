#!./perl -w
# Test how Porting/updateAUTHORS.pl handles Co-authored-by trailers.
#
# Each case builds its own scratch git repository with a minimal
# AUTHORS, .mailmap and Porting/exclude_contrib.txt, so the expected
# results do not depend on the history of the perl repository.

BEGIN {
    chdir 't' if -d 't';
    require "./test.pl";
    set_up_inc('../lib', '..');
}

use TestInit qw(T A);    # T is chdir to the top level, A makes paths absolute
use strict;
use warnings;
use utf8;
use feature "fc";
use Cwd qw(getcwd);
use Encode qw(encode_utf8 decode_utf8);
use Digest::SHA qw(sha256_base64);
use File::Temp qw(tempdir);

my $top= getcwd();
my $script= "$top/Porting/updateAUTHORS.pl";

# The tool asks git log for the Co-authored-by trailers with formatting
# options that git 2.22 introduced.
my $git_version= `git --version 2>&1`;
my ($git_major, $git_minor)=
    ($? == 0 && $git_version) =~ /\Agit version (\d+)\.(\d+)/;
skip_all("cannot run git") if !defined $git_major;
skip_all("git $git_major.$git_minor is older than 2.22")
    if $git_major < 2 || ($git_major == 2 && $git_minor < 22);

# Keep the scratch repositories independent of the checkout running
# this test and of any user or system git configuration.
delete $ENV{$_} for grep { /^GIT_/ } keys %ENV;
my $scratch= tempdir("update_authors_XXXXXX", TMPDIR => 1, CLEANUP => 1);
$ENV{HOME}= $scratch;
$ENV{GIT_CONFIG_NOSYSTEM}= 1;

# Skip the check of uncommitted changes in --validate.
$ENV{AUTOMATED_TESTING}= 1;

my $Pat= [ "Pat Primary", 'pat@example.com' ];
my $Oscar= [ "Oscar Other", 'oscar@example.com' ];

sub write_file {
    my ($file, @lines)= @_;
    open my $fh, ">", $file
        or die "Failed to open '$file' for write: $!";
    print $fh map { encode_utf8("$_\n") } @lines;
    close $fh
        or die "Failed to close '$file': $!";
}

sub read_file {
    my ($file)= @_;
    open my $fh, "<", $file
        or die "Failed to open '$file' for read: $!";
    local $/;
    my $text= <$fh>;
    close $fh;
    return decode_utf8($text);
}

sub git {
    my ($dir, @args)= @_;
    system("git", "-C", $dir, @args) == 0
        or die "git @args failed in '$dir' with status $?";
}

sub sort_names {
    return sort { fc($a) cmp fc($b) || $a cmp $b } @_;
}

# Format an identity the way the tool writes it to AUTHORS.
sub authors_line {
    my ($person)= @_;
    return sprintf "%-31s<%s>", @$person;
}

sub commit {
    my ($dir, %args)= @_;
    my $author= $args{author};
    my $committer= $args{committer} || $author;

    # Give every commit a change to count.
    my $file= "$dir/changes.txt";
    open my $fh, ">>", $file
        or die "Failed to open '$file' for append: $!";
    print $fh "$args{message}\n";
    close $fh;

    my $msg_file= "$scratch/commit_message";
    write_file($msg_file, $args{message});

    local $ENV{GIT_AUTHOR_NAME}= encode_utf8($author->[0]);
    local $ENV{GIT_AUTHOR_EMAIL}= $author->[1];
    local $ENV{GIT_COMMITTER_NAME}= encode_utf8($committer->[0]);
    local $ENV{GIT_COMMITTER_EMAIL}= $committer->[1];
    git($dir, "add", "-A");
    git($dir, "commit", "-q", "--cleanup=verbatim", "-F", $msg_file);
}

# Create a repository whose first commit holds the contributor files.
# AUTHORS lists the given people, .mailmap holds the given lines, and the
# exclude file lists the given people as excluded contributors.
sub new_repo {
    my (%args)= @_;
    my $dir= tempdir(DIR => $scratch);

    write_file("$dir/AUTHORS", "# Scratch AUTHORS file", "--",
        sort_names(map { authors_line($_) } @{ $args{authors} }));
    write_file("$dir/.mailmap", "# Scratch .mailmap file",
        sort_names(@{ $args{mailmap} || [] }));
    mkdir "$dir/Porting"
        or die "Failed to create '$dir/Porting': $!";
    write_file("$dir/Porting/exclude_contrib.txt",
        "# Scratch exclude_contrib.txt file",
        map { sha256_base64(encode_utf8("$_->[0] <$_->[1]>")) }
            @{ $args{exclude} || [] });

    git($dir, "init", "-q");
    commit($dir, author => $args{authors}[0], message => "Add AUTHORS");
    return $dir;
}

# Reports pad their last column, so drop trailing spaces before comparing.
sub trim_lines {
    my ($text)= @_;
    $text =~ s/[ ]+$//mg;
    return $text;
}

# Run the tool in $dir and return its exit status, output and warnings.
sub run_tool {
    my ($dir, @args)= @_;
    my $cwd= getcwd();
    chdir $dir
        or die "Failed to chdir to '$dir': $!";

    my $err_file= "$scratch/stderr";
    open my $saved_stderr, ">&", \*STDERR
        or die "Failed to save STDERR: $!";
    open STDERR, ">", $err_file
        or die "Failed to redirect STDERR: $!";

    open my $fh, "-|", $^X, "-I$top", $script, @args
        or die "Failed to run '$script': $!";
    my $out= do { local $/; <$fh> } // "";
    close $fh;
    my $status= $? >> 8;

    open STDERR, ">&", $saved_stderr
        or die "Failed to restore STDERR: $!";
    chdir $cwd
        or die "Failed to chdir back to '$cwd': $!";

    return ($status, decode_utf8($out), read_file($err_file));
}

{
    note "A new co-author and a co-author alias";
    my $dir= new_repo(authors => [ $Pat, $Oscar ]);
    commit(
        $dir,
        author  => $Pat,
        message => "Add a feature\n\n"
            . "Co-authored-by: Nadia New <nadia\@example.com>",
    );
    commit(
        $dir,
        author  => $Oscar,
        message => "Fix the feature\n\n"
            . "Co-authored-by: P. Primary <pat\@example.com>",
    );

    my ($status, $out)= run_tool($dir, "--who");
    is($status, 0, "--who succeeds");
    is($out, "Nadia New, Oscar Other, Pat Primary.\n",
        "--who lists the co-authors");

    ($status, $out)= run_tool($dir, "--validate");
    isnt($status, 0, "--validate fails before the files are updated");
    like($out, qr/^not ok \d+ - Is authors_file 'AUTHORS' up to date\?$/m,
        "--validate reports that AUTHORS needs the new co-author");
    like($out, qr/^not ok \d+ - Is mailmap_file '.mailmap' up to date\?$/m,
        "--validate reports that .mailmap needs the alias");

    # Update the files, then check what changed.
    run_tool($dir);

    my $new_line= authors_line([ "Nadia New", 'nadia@example.com' ]);
    like(read_file("$dir/AUTHORS"), qr/^\Q$new_line\E$/m,
        "AUTHORS gains the new co-author");

    my $alias_line=
        'Pat Primary <pat@example.com> P. Primary <pat@example.com>';
    like(read_file("$dir/.mailmap"), qr/^\Q$alias_line\E$/m,
        ".mailmap gains the co-author alias");

    ($status, $out)= run_tool($dir, "--validate");
    is($status, 0, "--validate passes after the update");
    unlike($out, qr/^not ok/m, "--validate reports no failures");
}

{
    note "A Co-authored-by trailer without an address";
    my $dir= new_repo(authors => [$Pat]);
    commit(
        $dir,
        author  => $Pat,
        message => "Add a feature\n\nCo-authored-by: Nameless Helper",
    );

    my ($status, $out, $err)= run_tool($dir, "--validate");
    isnt($status, 0, "--validate fails");
    like($out, qr/^not ok \d+ - .*Co-authored-by: Nameless Helper/m,
        "--validate names the trailer it cannot read");

    ($status, $out, $err)= run_tool($dir, "--who");
    like($err, qr/Co-authored-by: Nameless Helper/,
        "other runs warn about the trailer");
}

{
    note "Folded and tabbed trailers";
    my $dir= new_repo(authors => [ $Pat, $Oscar ]);

    # git folds a long trailer onto an indented continuation line, and
    # a tab inside a trailer value must not split the log record.
    commit(
        $dir,
        author    => $Pat,
        committer => $Oscar,
        message   => "Add a feature\n\n"
            . "Co-authored-by: Fiona\n  Folded <fiona\@example.com>\n"
            . "Co-authored-by: Tom\tTabbed\t<tom\@example.com>",
    );

    my ($status, $out, $err)= run_tool($dir, "--who");
    is($status, 0, "--who succeeds");
    is($out, "Fiona Folded, Oscar Other, Pat Primary, Tom Tabbed.\n",
        "--who lists the folded and tabbed co-authors");
    is($err, "", "--who gives no warnings");

    ($status, $out)= run_tool($dir, "--stats");
    is($status, 0, "--stats succeeds");
    is(trim_lines($out), <<'EOF_STATS', "--stats keeps the author");
#Pos | Authored | Applied | Committed | Name
#----+----------+---------+-----------+-------------
#1   |        2 |       0 |         1 | Pat Primary
#2   |        1 |       0 |         0 | Fiona Folded
#3   |        1 |       0 |         0 | Tom Tabbed
EOF_STATS

    ($status, $out)= run_tool($dir, "--thanks-applied");
    is($status, 0, "--thanks-applied succeeds");
    is(trim_lines($out), <<'EOF_APPLIED', "--thanks-applied keeps the committer");
#Pos | Applied | Name
#----+---------+------------
#1   |       1 | Oscar Other
EOF_APPLIED
}

{
    note "Each log read looks up co-authors in its own repository";

    # Two repositories map the same co-author alias to different people.
    my @cases;
    for my $who ("Alice Aardvark", "Alice Bloggs") {
        (my $email= lc $who) =~ s/ /./;
        $email .= '@example.com';
        my $dir= new_repo(
            authors => [ $Pat, [ $who, $email ] ],
            mailmap => ["$who <$email> Al <al\@example.com>"],
        );
        commit(
            $dir,
            author  => $Pat,
            message => "Add a feature\n\n"
                . "Co-authored-by: Al <al\@example.com>",
        );
        push @cases, [ $dir, $who ];
    }

    # Use the module directly so both reads happen in one process.
    local @INC= (@INC, $top);
    require Porting::updateAUTHORS;

    for my $case (@cases) {
        my ($dir, $who_alias)= @$case;
        my $updater= Porting::updateAUTHORS->new(
            source_dir   => $dir,
            authors_file => "$dir/AUTHORS",
            mailmap_file => ".mailmap",
            exclude_file => "$dir/Porting/exclude_contrib.txt",
            no_update    => 1,
        );
        $updater->read_and_update();

        open my $fh, ">", \my $who_out
            or die "Failed to open scalar buffer: $!";
        my $old_fh= select $fh;
        $updater->print_who();
        select $old_fh;
        close $fh;
        is(decode_utf8($who_out), "$who_alias, Pat Primary.\n",
            "the alias maps to $who_alias in its own repository");
    }
}

{
    note "git check-mailmap runs only within a log read";
    my $dir= new_repo(authors => [$Pat]);
    commit(
        $dir,
        author  => $Pat,
        message => "Add a feature\n\n"
            . "Co-authored-by: Pat Primary <pat\@example.com>",
    );

    local @INC= (@INC, $top);
    require Porting::updateAUTHORS;
    my $updater= Porting::updateAUTHORS->new(
        source_dir   => $dir,
        authors_file => "$dir/AUTHORS",
        mailmap_file => ".mailmap",
        exclude_file => "$dir/Porting/exclude_contrib.txt",
        no_update    => 1,
    );

    ok(!eval { $updater->co_author_mailmap("Al <al\@example.com>"); 1 },
        "a co-author lookup outside a log read fails");
    like($@, qr/^panic: co_author_mailmap\(\) called outside read_commit_log\(\)/,
        "the failed lookup says why");
    ok(!exists $updater->{check_mailmap}, "the failed lookup starts no child");

    $updater->read_and_update();
    ok(!exists $updater->{check_mailmap},
        "a completed log read leaves no git check-mailmap behind");

    {
        no warnings "redefine";
        local *Porting::updateAUTHORS::finalize_commit_info= sub { die "stop\n" };
        ok(!eval { $updater->read_commit_log(); 1 }, "a log read can die part way");
    }
    is($@, "stop\n", "the log read died where expected");
    ok(!exists $updater->{check_mailmap},
        "a log read that dies leaves no git check-mailmap behind");
}

{
    note "Accented co-author names and aliases";
    my $Renee= [ "Renée Bäcker", 'renee@example.com' ];
    my $dir= new_repo(
        authors => [ $Pat, $Renee ],
        mailmap => [
            "Renée Bäcker <renee\@example.com> Renee <renee\@old.example>",
            "Renée Bäcker <renee\@example.com> Renée B <rb\@old.example>",
        ],
    );

    # An ASCII alias that maps to an accented name, and an accented
    # alias that only matches its .mailmap entry as UTF-8.
    commit(
        $dir,
        author  => $Pat,
        message => "Add a feature\n\n"
            . "Co-authored-by: Renee <renee\@old.example>",
    );
    commit(
        $dir,
        author  => $Pat,
        message => "Fix the feature\n\n"
            . "Co-authored-by: Renée B <rb\@old.example>",
    );

    my ($status, $out)= run_tool($dir, "--who");
    is($status, 0, "--who succeeds");
    is($out, "Pat Primary, Renée Bäcker.\n",
        "--who maps both aliases to the accented name");

    ($status, $out)= run_tool($dir, "--rank");
    is($status, 0, "--rank succeeds");
    is(trim_lines($out), <<'EOF_RANK', "--rank credits both commits");
#Pos | Authored | Name
#----+----------+-------------
#1   |        3 | Pat Primary
#2   |        2 | Renée Bäcker
EOF_RANK

    ($status, $out)= run_tool($dir, "--validate");
    is($status, 0, "--validate needs no new AUTHORS or .mailmap entries");
}

{
    note "Aliases of the primary author are credited once";
    my $dir= new_repo(authors => [$Pat]);
    commit(
        $dir,
        author  => $Pat,
        message => "Add a feature\n\n"
            . "Co-authored-by: P. Primary <pat\@example.com>\n"
            . "Co-authored-by: Pat Primary <pat\@elsewhere.example>",
    );

    my ($status, $out)= run_tool($dir, "--stats", "--numstat");
    is($status, 0, "--stats --numstat succeeds");
    is(trim_lines($out), <<'EOF_STATS', "--stats --numstat counts Pat once");
#Pos | Authored | Applied | Committed | NFiles | L++ | L-- | L+- | Name
#----+----------+---------+-----------+--------+-----+-----+-----+------------
#1   |        2 |       0 |         2 |      4 |  10 |   0 |  10 | Pat Primary
EOF_STATS

    # Each alias still needs its own .mailmap entry.
    run_tool($dir);
    my $mailmap= read_file("$dir/.mailmap");
    my $preferred= 'Pat Primary <pat@example.com>';
    for my $alias ('P. Primary <pat@example.com>',
        'Pat Primary <pat@elsewhere.example>')
    {
        like($mailmap, qr/^\Q$preferred $alias\E$/m,
            ".mailmap gains the alias $alias");
    }
}

{
    note "Different people with the same name are both credited";
    my $one= [ "Sam Same", 'sam.one@example.com' ];
    my $two= [ "Sam Same", 'sam.two@example.com' ];
    my $dir= new_repo(authors => [$Pat]);
    commit(
        $dir,
        author    => $one,
        committer => $Pat,
        message   => "Add a feature\n\n"
            . "Co-authored-by: Sam Same <sam.two\@example.com>",
    );

    my ($status, $out, $err)= run_tool($dir, "--validate");
    isnt($status, 0, "--validate fails before the files are updated");
    for my $person ($one, $two) {
        my $line= authors_line($person);
        like($err, qr/^#\s+would add: \Q$line\E$/m,
            "--validate wants to add $person->[1] to AUTHORS");
    }

    # Both identities reach AUTHORS, where the duplicate name shows up.
    run_tool($dir);
    ($status, $out, $err)= run_tool($dir, "--validate");
    isnt($status, 0, "--validate fails after the update");
    like($out, qr/^not ok \d+ - No dupes in AUTHORS$/m,
        "--validate reports the duplicate name");
}

{
    note "Excluded authors and co-authors get no credit";
    my $Xavier= [ "Xavier Excluded", 'xavier@example.com' ];
    my $dir= new_repo(authors => [$Pat], exclude => [$Xavier]);
    commit(
        $dir,
        author    => $Xavier,
        committer => $Pat,
        message   => "Add a feature",
    );
    commit(
        $dir,
        author  => $Pat,
        message => "Fix the feature\n\n"
            . "Co-authored-by: Xavier Excluded <xavier\@example.com>",
    );

    my ($status, $out)= run_tool($dir, "--who");
    is($status, 0, "--who succeeds");
    is($out, "Pat Primary.\n", "--who leaves out the excluded author");

    # The file totals still include every commit.
    ($status, $out)= run_tool($dir, "--files");
    is($status, 0, "--files succeeds");
    like(trim_lines($out),
        qr/^#\d+\s+\|\s+3 \|\s+5 \|\s+0 \|\s+5 \|\s+0 \| changes\.txt$/m,
        "--files counts the excluded author's changes");

    ($status, $out)= run_tool($dir, "--validate");
    is($status, 0, "--validate does not want the excluded author");

    # --exclude-missing excludes someone who has a .mailmap entry but no
    # AUTHORS line, and the reports from that run give them no credit.
    my $new_dir= new_repo(
        authors => [$Pat],
        mailmap => ["$Oscar->[0] <$Oscar->[1]> $Oscar->[0] <$Oscar->[1]>"],
    );
    commit($new_dir, author => $Oscar, committer => $Pat, message => "A new face");
    ($status, $out, my $err)= run_tool($new_dir, "--exclude-missing", "--who");
    is($status, 0, "--exclude-missing succeeds");
    like($err, qr/Excluding 'Oscar Other </, "--exclude-missing excludes Oscar");
    is($out, "Pat Primary.\n", "--who leaves out the person it excluded");
}

{
    note "Authors and co-authors with an empty or unknown address";
    my $dir= new_repo(authors => [$Pat]);
    commit(
        $dir,
        author    => [ "Eve Empty", "" ],
        committer => $Pat,
        message   => "Add a feature",
    );
    commit(
        $dir,
        author  => $Pat,
        message => "Fix the feature\n\nCo-authored-by: Cora Blank <>",
    );
    commit(
        $dir,
        author    => [ "Uma Unknown", "unknown" ],
        committer => $Pat,
        message   => "Fix the feature again",
    );
    commit(
        $dir,
        author    => [ "Bartholomew Maximilian Longname-Smith", "" ],
        committer => $Pat,
        message   => "A long name with no address",
    );

    my ($status, $out, $err)= run_tool($dir, "--who");
    is($status, 0, "--who succeeds");
    local $::TODO= "keep a space after long names";
    is($out, "Bartholomew Maximilian Longname-Smith, Cora Blank, Eve Empty, "
        . "Pat Primary, Uma\nUnknown.\n",
        "--who lists the people with no address");
    is($err, "", "--who gives no warnings");

    # AUTHORS lists someone with no known address by name alone, and
    # .mailmap needs no entry for them.
    ($status, $out, $err)= run_tool($dir);
    is($err, "", "updating the files gives no warnings");
    my $authors= read_file("$dir/AUTHORS");
    for my $name ("Bartholomew Maximilian Longname-Smith", "Cora Blank",
        "Eve Empty", "Uma Unknown") {
        like($authors, qr/^\Q$name\E$/m, "AUTHORS gains $name");
    }
    unlike($authors, qr/<(?:unknown)?>/, "AUTHORS has no empty or unknown address");
    is(read_file("$dir/.mailmap"), "# Scratch .mailmap file\n",
        ".mailmap is unchanged");

    ($status, $out, $err)= run_tool($dir, "--validate");
    is($status, 0, "--validate passes after the update");
    is($err, "", "--validate gives no warnings");
}

{
    note "A selected or missing exclude file";
    my $dir= new_repo(authors => [$Pat]);
    write_file("$dir/exclusions", "# Custom exclusions",
        sha256_base64('Pat Primary <pat@example.com>'));
    my ($status, $out)= run_tool($dir, "--exclude-file=exclusions", "--who");
    is($status, 0, "can select an exclude file");
    is($out, ".\n", "reads the selected exclude file");

    unlink "$dir/Porting/exclude_contrib.txt" or die $!;
    ($status, undef, my $err)=
        run_tool($dir, "--exclude-contrib=Pat Primary <pat\@example.com>");
    isnt($status, 0, "fails when the exclude file is missing");
    like($err, qr/Failed to open .*exclude_contrib/, "reports a missing exclude file");
    ok(!-e "$dir/Porting/exclude_contrib.txt", "leaves the missing file alone");
}

{
    note "Revision arguments and git log failures";
    my $dir= new_repo(authors => [$Pat, $Oscar]);
    commit($dir, author => $Oscar, message => "A later change");
    my ($status, $out)= run_tool($dir, "--who", "HEAD", "^HEAD~1");
    is($status, 0, "can select history with two revision arguments");
    is($out, "Oscar Other.\n", "excludes commits before the selected change");

    ($status, $out, my $err)= run_tool($dir, "--who", "no-such-revision");
    isnt($status, 0, "invalid revision fails");
    like($err, qr/git log.*failed/i, "reports the failing log command");
}

{
    note "Paths with spaces, UTF-8 and renames";
    my $dir= new_repo(authors => [$Pat]);
    my $file= "café file";
    write_file("$dir/" . encode_utf8($file), "one line");
    commit($dir, author => $Pat, message => "Add the file");
    git($dir, "mv", encode_utf8($file), "renamed file");
    commit($dir, author => $Pat, message => "Rename the file");
    my ($status, $out)= run_tool($dir, "--files");
    is($status, 0, "can report changes to paths containing spaces");
    like(trim_lines($out), qr/\| café file$/m, "prints the complete UTF-8 path");
    like(trim_lines($out), qr/\| café file => renamed file$/m, "prints both rename paths");
}

{
    note "The .mailmap of the source directory";
    my $src= new_repo(authors => [$Pat]);
    my $build= new_repo(authors => [$Pat]);
    commit($src, author => [ "Patrick Alias", $Pat->[1] ],
        message => "A change from the source repository");
    my $orig= read_file("$build/.mailmap");
    run_tool($build, "--source-dir=$src");
    like(read_file("$src/.mailmap"), qr/Patrick Alias/, "updates the source mailmap");
    is(read_file("$build/.mailmap"), $orig, "preserves the unrelated build mailmap");
}

{
    note "UTF-8 names on the command line";
    my $person= [ "Jānis Ābele", 'janis@example.com' ];
    my $dir= new_repo(authors => [$Pat, $person]);
    commit($dir, author => $person, message => "An addition");
    my $identity= "$person->[0] <$person->[1]>";
    my ($status, $out, $err)= run_tool($dir, "--who", "--exclude-contrib",
        encode_utf8($identity));
    is($status, 0, "can exclude a UTF-8 identity");
    is($out, "Pat Primary.\n", "excludes the name supplied on the command line");
    like($err, qr/Excluding '\Q$identity\E'/, "shows the excluded identity");
    unlike($err, qr/Wide character/, "prints the exclusion message as UTF-8");

    run_tool($dir, "--change-name", encode_utf8("Jānis Ābele=Jānis Liepa"));
    like(read_file("$dir/AUTHORS"), qr/^Jānis Liepa\s+</m,
        "decodes both names in a command-line renaming");
}

{
    note "Addresses that differ only in case";
    my $dir= new_repo(authors => [$Pat]);
    commit($dir, author => [ "Patrick Alias", uc $Pat->[1] ],
        message => "Use the known address with different case");
    my ($status, $out)= run_tool($dir, "--who");
    is($status, 0, "can report a mixed-case address");
    is($out, "Pat Primary.\n", "looks up the alias by its known address");
}

{
    note "A .mailmap entry with only a preferred identity";
    my $dir= new_repo(authors => [$Pat], mailmap => ["$Pat->[0] <$Pat->[1]>"]);
    my ($status, $out, $err)= run_tool($dir, "--validate");
    is($status, 0, "validates a mailmap entry with only a preferred identity");
    is($err, "", "does not look up an absent alias");
}

{
    note "Percentages of an empty total";
    my $dir= new_repo(authors => [$Pat]);
    my ($status, $out)= run_tool($dir, "--stats", "--percentage");
    is($status, 0, "handles a percentage column with zero total");
    like($out, qr/100\.00\s+\|\s+0\.00\s+\|\s+100\.00/,
        "reports a zero share for an empty column");
}

{
    note "Excluded aliases and committers";
    my $alias= [ "Old Alias", $Pat->[1] ];
    my $dir= new_repo(authors => [$Pat, $Oscar], exclude => [$alias]);
    commit($dir, author => $alias, committer => $Oscar,
        message => "Credit the co-author\n\nCo-authored-by: Pat Primary <pat\@example.com>");
    my ($status, $out)= run_tool($dir, "--rank", "HEAD^..HEAD");
    is($status, 0, "can report a co-author after an excluded alias");
    like(trim_lines($out), qr/\|\s*1 \| Pat Primary$/m,
        "an excluded alias does not use up the co-author's credit");

    commit($dir, author => $Pat, committer => ["Solo", ""], message => "Apply change");
    ($status, $out)= run_tool($dir, "--thanks-applied", "HEAD^..HEAD");
    is($status, 0, "--thanks-applied succeeds");
    like($out, qr/^#Pos \| Applied \| Name$/m, "--thanks-applied prints its report");
    unlike($out, qr/Solo/, "an excluded committer gets no applied credit");
}

{
    note "A git display encoding other than UTF-8";
    my $person= ["André Accent", 'andre@example.com'];
    my $dir= new_repo(authors => [$person]);
    git($dir, "config", "i18n.logOutputEncoding", "ISO-8859-1");
    my ($status, $out)= run_tool($dir, "--validate");
    is($status, 0, "validates UTF-8 contributor files with another git display encoding");
}

{
    note "A commit with no author name";
    my $dir= new_repo(authors => [$Pat]);
    open my $in, "|-", "git", "-C", $dir, "fast-import", "--quiet" or die $!;
    print $in "commit refs/heads/empty-name\n",
        "author  <missing\@example.com> 1 +0000\n",
        "committer Pat Primary <pat\@example.com> 1 +0000\n",
        "data 2\nhi\n\n";
    close $in or die "git fast-import failed: $?";

    my ($status, $out, $err)= run_tool($dir, "empty-name");
    isnt($status, 0, "cannot add a contributor without a name");
    like($err, qr/No contributor name for <missing\@example.com>/,
        "identifies the address that needs a name");
    unlike(read_file("$dir/AUTHORS"), qr/missing\@example.com/,
        "keeps the nameless entry out of AUTHORS");
}

done_testing();
