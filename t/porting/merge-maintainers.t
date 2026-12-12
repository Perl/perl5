#!./perl -w

# Test Porting/merge_maintainers, the git merge driver for
# Porting/Maintainers.pl, on small synthetic versions of the file and on
# the real one.

BEGIN {
    @INC = '..' if -f '../TestInit.pm';
}
use TestInit qw(T); # T is chdir to the top level
use strict;
use warnings;
use Config;
use File::Temp ();

require './t/test.pl';

skip_all("Cross-compiling, the entire source might not be available")
    if $Config{usecrosscompile};

my $DRIVER = 'Porting/merge_maintainers';
my $tmpdir = File::Temp->newdir();

my $have_git = do {
    my $v = `git --version 2>&1`;
    $? == 0 && $v =~ /^git version/;
};

sub spew {
    my ($file, $text) = @_;
    open my $fh, '>:raw', $file or die "Can't write $file: $!";
    print {$fh} $text;
    close $fh or die "Can't close $file: $!";
}

sub slurp {
    my ($file) = @_;
    open my $fh, '<:raw', $file or die "Can't read $file: $!";
    local $/;
    return scalar <$fh>;
}

sub run_driver {
    my ($base, $ours, $theirs, @opt) = @_;

    my %file;
    for (['base', $base], ['ours', $ours], ['theirs', $theirs]) {
        $file{$_->[0]} = "$tmpdir/$_->[0]";
        spew($file{$_->[0]}, $_->[1]);
    }

    system $^X, '-Ilib', $DRIVER, '--quiet', @opt,
        @file{qw(base ours theirs)}, 'Porting/Maintainers.pl';

    return ($? >> 8, slurp($file{ours}));
}

sub merges {
    my ($name, $base, $ours, $theirs, $want) = @_;

    my ($rc, $got) = run_driver($base, $ours, $theirs, '--no-fallback');
    is($rc, 0, "$name: merged");
    is($got, $want, "$name: result");
}

sub declines {
    my ($name, $base, $ours, $theirs) = @_;

    my ($rc, $got) = run_driver($base, $ours, $theirs, '--no-fallback');
    is($rc, 1, "$name: declined");
    is($got, $ours, "$name: ours left alone");
}

# Build a Maintainers.pl with the given entries, in order. Each entry is
# a name and the text of its fields.
my $PROLOGUE = <<'EOT';
package Maintainers;

use strict;
use warnings;

our @IGNORABLE = qw(README);

our %Modules = (
EOT

my $EPILOGUE = <<'EOT';
);

for (keys %Modules) {
    $Modules{$_}{UPSTREAM} //= 'blead';
}

1;
EOT

sub entry {
    my ($name, $files, @extra) = @_;
    return join '', "\n    '$name' => {\n",
        "        'FILES' => q[$files],\n",
        map({ "        $_\n" } @extra),
        "    },\n";
}

sub file {
    my (%opt) = @_;
    return ($opt{prologue} // $PROLOGUE) . join('', @{ $opt{entries} })
         . ($opt{epilogue} // $EPILOGUE);
}

my %e = (
    A => entry('A', 'lib/A.pm'),
    B => entry('B', 'lib/B.pm'),
    C => entry('C', 'lib/C.pm'),
    D => entry('D', 'lib/D.pm'),
);
my %changed = (
    A => entry('A', 'lib/A.pm lib/A'),
    B => entry('B', 'lib/B.pm', "'EXCLUDED' => [ qr{^t/} ],"),
    C => entry('C', 'lib/C.pm', "'CUSTOMIZED' => [ 'C.pm' ],"),
);
my $other_b = entry('B', 'lib/B.pm lib/B');
my $base = file(entries => [ @e{qw(A B C)} ]);

# Additions

merges('added on one side',
       $base, $base, file(entries => [ @e{qw(A B C D)} ]),
       file(entries => [ @e{qw(A B C D)} ]));

merges('added on one side, changed next to it on the other',
       $base,
       file(entries => [ @e{qw(A B)}, $changed{C} ]),
       file(entries => [ @e{qw(A B C D)} ]),
       file(entries => [ @e{qw(A B)}, $changed{C}, $e{D} ]));

merges('added identically on both sides',
       $base,
       file(entries => [ @e{qw(A B C D)} ]),
       file(entries => [ @e{qw(A B C D)} ]),
       file(entries => [ @e{qw(A B C D)} ]));

declines('added on both sides with different text',
         $base,
         file(entries => [ @e{qw(A B C D)} ]),
         file(entries => [ @e{qw(A B C)}, entry('D', 'lib/D') ]));

merges('added in different places on each side',
       $base,
       file(entries => [ $e{A}, entry('AA', 'lib/AA.pm'), @e{qw(B C)} ]),
       file(entries => [ @e{qw(A B C D)} ]),
       file(entries => [ $e{A}, entry('AA', 'lib/AA.pm'),
                         @e{qw(B C D)} ]));

my %new = map { $_ => entry($_, "lib/$_.pm") } qw(BA BB BC);

merges('added in the same place on both sides',
       $base,
       file(entries => [ @e{qw(A B C D)} ]),
       file(entries => [ @e{qw(A B C)}, entry('E', 'lib/E.pm') ]),
       file(entries => [ @e{qw(A B C D)}, entry('E', 'lib/E.pm') ]));

merges('added in the same place, ours sorting after theirs',
       $base,
       file(entries => [ @e{qw(A B)}, $new{BC}, $e{C} ]),
       file(entries => [ @e{qw(A B)}, @new{qw(BA BB)}, $e{C} ]),
       file(entries => [ @e{qw(A B)}, @new{qw(BA BB BC)}, $e{C} ]));

merges('added in the same place, interleaved',
       $base,
       file(entries => [ @e{qw(A B)}, @new{qw(BA BC)}, $e{C} ]),
       file(entries => [ @e{qw(A B)}, $new{BB}, $e{C} ]),
       file(entries => [ @e{qw(A B)}, @new{qw(BA BB BC)}, $e{C} ]));

declines('added in the same place, out of alphabetical order',
         $base,
         file(entries => [ @e{qw(A B)}, @new{qw(BC BA)}, $e{C} ]),
         file(entries => [ @e{qw(A B)}, $new{BB}, $e{C} ]));

declines('added in the same place, outside its neighbours',
         $base,
         file(entries => [ @e{qw(A B C)}, $e{D} ]),
         file(entries => [ @e{qw(A B C)}, entry('BZ', 'lib/BZ.pm') ]));

# Removals

merges('removed on one side',
       $base, $base, file(entries => [ @e{qw(A C)} ]),
       file(entries => [ @e{qw(A C)} ]));

declines('removed on one side, changed on the other',
         $base,
         file(entries => [ $e{A}, $changed{B}, $e{C} ]),
         file(entries => [ @e{qw(A C)} ]));

# Changes

merges('changed on each side',
       $base,
       file(entries => [ $changed{A}, @e{qw(B C)} ]),
       file(entries => [ $e{A}, $changed{B}, $e{C} ]),
       file(entries => [ @changed{qw(A B)}, $e{C} ]));

declines('changed differently on both sides',
         $base,
         file(entries => [ $e{A}, $changed{B}, $e{C} ]),
         file(entries => [ $e{A}, $other_b, $e{C} ]));

declines('order changed',
         $base,
         file(entries => [ @e{qw(B A C)} ]),
         file(entries => [ @e{qw(A B)}, $changed{C} ]));

# Comments above an entry travel with it.
{
    my $commented = "\n    # About B\n" . substr $e{B}, 1;
    merges('a comment belongs to the entry below it',
           $base,
           file(entries => [ $e{A}, $commented, $e{C} ]),
           file(entries => [ @e{qw(A B)}, $changed{C} ]),
           file(entries => [ $e{A}, $commented, $changed{C} ]));
}

# The text around %Modules

{
    (my $prologue = $PROLOGUE) =~ s/README/README TODO/;
    (my $epilogue = $EPILOGUE) =~ s/blead/cpan/;

    declines('prologue changed on one side',
             $base,
             file(prologue => $prologue, entries => [ @e{qw(A B C)} ]),
             file(entries => [ $e{A}, $changed{B}, $e{C} ]));

    (my $other = $PROLOGUE) =~ s/README/README NEWS/;
    declines('prologue changed differently on both sides',
             $base,
             file(prologue => $prologue, entries => [ @e{qw(A B C)} ]),
             file(prologue => $other, entries => [ @e{qw(A B C)} ]));

    declines('epilogue changed on one side',
             $base,
             file(epilogue => $epilogue, entries => [ @e{qw(A B C)} ]),
             file(entries => [ $e{A}, $changed{B}, $e{C} ]));

    $epilogue = ");\ndie 'The driver should never execute this file';\n";
    my $b = file(epilogue => $epilogue, entries => [ @e{qw(A B C)} ]);
    my $t = file(epilogue => $epilogue, entries => [ @e{qw(A B C D)} ]);
    merges('unchanged code surrounding %Modules is treated as text', $b, $b, $t, $t);
}

# Literal values

{
    my $literal = entry('D', 'lib/D.pm',
        q!'X' => [ { name => '$name@example', paths => [qw(t/a t/b), q[t/[ab].t]] } ],!,
        q!'Y' => "\$name\@example",!,
        q!'Z' => qr{N$},!,
        q!STRING => qq[path/\x{41}/\$name\@example/[abc]],!,
    );
    my $t = file(entries => [ @e{qw(A B C)}, $literal ]);
    merges('nested data and literal sigils', $base, $base, $t, $t);

    my $tabbed = "\n\tD\t=> {\t\n"
               . "\t\t'FILES' => q[lib/D.pm],\n"
               . "\t\t'MAP' => {\n"
               . "\t\t\t'lib/' => 'lib/D/',\n"
               . "\t\t},\n"
               . "\t} ,\t\n";
    $t = file(entries => [ @e{qw(A B C)}, $tabbed ]);
    merges('tabs and spacing around delimiters', $base, $base, $t, $t);

    my $prologue = $PROLOGUE =~ s/^our\h+%Modules/%Modules/mr;
    my $old_entry = $tabbed =~ s/=>\h+\{/=>\n\t\t{/r;
    my $old_base = file(prologue => $prologue, entries => [ @e{qw(A B C)} ]);
    my $old_side = file(prologue => $prologue, entries => [ @e{qw(A B C)}, $old_entry ]);
    merges('historical declaration and multiline entry', $old_base, $old_base,
           $old_side, $old_side);

    for my $case (
        ['computed value',          q!'X' => 'name' . 'suffix',!],
        ['scalar interpolation',   q!'X' => "$name",!],
        ['array interpolation',    q!'X' => "@names",!],
        ['regex interpolation',    q!'X' => qr{^$name},!],
        ['qq scalar interpolation', q!'X' => qq[$name],!],
        ['qq array interpolation',  q!'X' => qq[@names],!],
    ) {
        my ($name, $field) = @$case;
        my $t = file(entries => [ @e{qw(A B C)}, entry('D', 'lib/D.pm', $field) ]);
        declines($name, $base, $base, $t);
    }

    # A pattern runs its code blocks when it is matched, as the Porting
    # tools do with EXCLUDED. Braces are allowed only as quantifiers.
    for my $format ('qr[%s]', 'qr/%s/', 'qr(%s)') {
        for my $code ('(?{ 1 })', '(??{ 1 })', '(*{ 1 })', '(?(*{ 1 })a|b)',
                       '(?{1})', '(??{1})', '(*{1})', '(**{1})', '(?(?{1})a|b)') {
            my $field = "'X' => " . sprintf($format, $code) . ',';
            my $t = file(entries => [ @e{qw(A B C)}, entry('D', 'lib/D.pm', $field) ]);
            declines("$format rejects the code block $code", $base, $base, $t);
        }
    }

    my $counted = entry('D', 'lib/D.pm', q!'X' => [ qr/a{2}/, qr[b{1,}], qr/c{1,3}$/ ],!);
    $t = file(entries => [ @e{qw(A B C)}, $counted ]);
    merges('counted quantifiers in patterns', $base, $base, $t, $t);

    for my $form (
        ['double quotes', '"%s"'],
        ['qq', 'qq[%s]'],
        ['qr', 'qr{%s}'],
    ) {
        my ($quote, $format) = @$form;
        for my $case (
            ['braced array interpolation', '@{[1]}'],
            ['braced scalar interpolation', '${\(1)}'],
            ['interpolation after an escaped backslash', ('\\' x 2) . '@{[1]}'],
            ['unsupported control escape', '\cA'],
        ) {
            my ($reason, $text) = @$case;
            my $field = 'X => ' . sprintf($format, $text) . ',';
            my $t = file(entries => [ @e{qw(A B C)}, entry('D', 'lib/D.pm', $field) ]);
            declines("$quote rejects $reason", $base, $base, $t);
        }
    }
}

# Files we don't understand

{
    my $t = file(entries => [ @e{qw(A B C D)} ]);

    declines('duplicate entries',
             $base, file(entries => [ @e{qw(A B C B)} ]), $t);

    my $bare_b = $e{B} =~ s/'B'/B/r;
    declines('bareword and quoted entries have the same key',
             $base, file(entries => [ @e{qw(A B C)}, $bare_b ]), $t);

    (my $bad = $base) =~ s/^    \},\n(?=\);)/    }\n/m;
    declines('an entry without the trailing comma', $base, $bad, $t);

    my $missing_entry_comma = $base =~ s/^(\h+\}),$/$1/mr;
    declines('missing comma between entries', $base, $missing_entry_comma, $t);

    my $missing_field_comma = entry('D', 'lib/D.pm', "CPAN => 1,");
    $missing_field_comma =~ s/(\bq\[lib\/D\.pm\]),/$1/;
    declines('missing comma between fields',
             $base, $base, file(entries => [ @e{qw(A B C)}, $missing_field_comma ]));

    declines('no %Modules', $base, "1;\n", $t);
}

# Line endings

{
    my ($b, $o, $t, $want) = map { s/\n/\r\n/gr }
        $base,
        file(entries => [ $changed{A}, @e{qw(B C)} ]),
        file(entries => [ @e{qw(A B C D)} ]),
        file(entries => [ $changed{A}, @e{qw(B C D)} ]);
    merges('CRLF line endings are kept', $b, $o, $t, $want);
}

# The real file merges with itself and with a simple change.

{
    my $real = slurp('Porting/Maintainers.pl');
    my $output = runperl(switches => ['-Ilib'], progfile => $DRIVER,
                         args => ['--check'], stderr => 1);
    is($?, 0, 'standalone check accepts Porting/Maintainers.pl') or diag($output);

    my $invalid = "$tmpdir/invalid";
    spew($invalid, "our %Modules = (\n    'Invalid' => {\n");
    $output = runperl(switches => ['-Ilib'], progfile => $DRIVER,
                      args => ['--check', $invalid], stderr => 1);
    is($? >> 8, 1, 'standalone check rejects an incomplete entry');
    like($output, qr/unsupported syntax in %Modules at line 2/,
         'standalone check identifies the entry with invalid syntax');

    merges('Porting/Maintainers.pl with itself', $real, $real, $real, $real);

    my $new = "\n    'Some::Module' => {\n"
            . "        'FILES' => q[dist/Some-Module],\n    },\n";
    my $added = $real =~ s/^(    \},\n)(\n?\);$)/$1$new$2/mr;
    my ($first) = $real =~ /^    '([^']+)' => \{$/m;
    my $changed = $real =~ s/^(    '\Q$first\E' => \{\n)/$1        'X' => 1,\n/mr;
    my $both = $added =~ s/^(    '\Q$first\E' => \{\n)/$1        'X' => 1,\n/mr;

    merges('Porting/Maintainers.pl with an entry added and another changed',
           $real, $changed, $added, $both);
}

SKIP: {
    skip("git is not available", 2) unless $have_git;

    my ($rc, $got) = run_driver(
        $base,
        file(entries => [ $e{A}, $changed{B}, $e{C} ]),
        file(entries => [ $e{A}, $other_b, $e{C} ]),
    );
    is($rc, 1, 'conflicting changes leave a conflict');
    like($got, qr/^<{7} ours\n.*^={7}\n.*^>{7} theirs$/sm,
         'with the usual conflict markers');
}

done_testing();
