#!perl -w

use strict;
use warnings;

use Config;
use ExtUtils::CBuilder;
use File::Spec;
use File::Temp;
use FindBin;
use Getopt::Long qw(GetOptions);
use lib "$FindBin::Bin/../regen";
use HeaderParser;

my $usage= <<'EOF';
Usage: perl Porting/header-parser-audit.pl [options]

Compare HeaderParser output with the original input using a C compiler.
The audit compiles generated C and never links or runs it.
You can run it with an installed Perl from an unbuilt checkout.
Set PERL_HEADER_PARSER_PARANOID=1 to audit source-order formatting,
including guards whose macro expansions rely on short-circuiting.

  --suite NAME  all, expressions, boolean, mixed, stateful, or visibility
                (default all)
  --cc COMMAND  Use a compiler compatible with this Perl's compiler flags
                (default $CC or the compiler from Config)
  --seed N      Override the selected suite's default seed
  --cases N     Override the number of cases per selected suite
  --keep        Keep the generated C after a successful run
  --help        Show this help

The default suites use 1600 expression cases (seed 48118), 1200 Boolean
blocks (451), 500 mixed blocks (25122), 500 stateful blocks (25122), and
100 visibility blocks (8713). The visibility suite checks that the original
and regrouped entries' reduced conditions select the same entries as the
original directives.
The script prints the compiler, seed, and configurations. It keeps the
generated C and prints the failing configuration if compilation fails.
EOF

my ($cc, $seed, $cases, $keep, $help);
my $suite= 'all';
GetOptions(
    'suite=s' => \$suite,
    'cc=s'    => \$cc,
    'seed=i'  => \$seed,
    'cases=i' => \$cases,
    'keep'    => \$keep,
    'help'    => \$help,
) or die $usage;
die $usage if @ARGV;

if ($help) {
    print $usage;
    exit;
}

my @suites= qw(expressions boolean mixed stateful visibility);
my %defaults= (
    expressions => [ 48118, 1600 ],
    boolean     => [ 451,   1200 ],
    mixed       => [ 25122, 500 ],
    stateful    => [ 25122, 500 ],
    visibility  => [ 8713,  100 ],
);
die "Unknown suite '$suite'\n$usage"
    unless $suite eq 'all' || exists $defaults{$suite};
die "--cases must be positive\n"      if defined($cases) && $cases < 1;
die "--cc needs a compiler command\n" if defined($cc)    && $cc !~ /\S/;
die "HeaderParser requires an ASCII-compatible interpreter\n" if ord('A') != 65;

my @macros= qw(HPA_A HPA_B HPA_C);
my @defined_guards= map { "defined($_)" } @macros;

my @expression_leaves= ('0', '1', '2', '3', '4U', '0x10UL', @defined_guards);
my @binary= qw(+ - * & ^ | == != < <= > >= && ||);
my @unary= qw(! ~ + -);

my @boolean= (
    @defined_guards,
    '0',
    '1',
    '!defined(HPA_A)',
    '!defined(HPA_B)',
    'defined(HPA_A) && defined(HPA_B)',
    'defined(HPA_A) || defined(HPA_B)',
    '!(defined(HPA_A) && defined(HPA_B))',
    '!defined(HPA_A) && defined(HPA_C)',
);

my $short_circuit_guard=
    $ENV{PERL_HEADER_PARSER_PARANOID}
    ? 'HPA_TRUE || HPA_DIVZERO'
    : 'HPA_TRUE || (1 / 0)';

my @mixed= (
    @boolean,

    'HPA_A',              '!HPA_B', 'HPA_A >= 2', '!(HPA_A>=2)', 'HPA_A < 2',
    'HPA_A + HPA_A == 2', 'HPA_A * HPA_A > 3',   'HPA_A - (HPA_B-HPA_C) == 1',
    'HPA_A == (HPA_B == HPA_C)', '!!HPA_A == 1', '(HPA_A && HPA_A) == 1',
    'HPA_A ? HPA_B : HPA_C',

    'HPA_C || HPA_B || HPA_A',
    'HPA_C && HPA_B && HPA_A',
    '(HPA_A == 2 || HPA_A == 0 || HPA_A == 1)',

    'HPA_B && 1/HPA_B',   'HPA_B && HPA_CHECK(HPA_B)',
    'HPA_A % 2 == HPA_B', 'HPA_A << 1 == HPA_B', 'HPA_A >> 1 == HPA_B',
    '!HPA_B || 1/HPA_B',  $short_circuit_guard,
);

my @stateful= (
    @boolean,                            'defined(HPA_X)',
    '!defined(HPA_X)',                   'defined(HPA_Y)',
    'defined(HPA_A) || !defined(HPA_Y)', 'defined(HPA_B) && defined(HPA_X)',
    'HPA_ALIAS',
);

$ENV{CC}= $cc if defined $cc;
my $builder= ExtUtils::CBuilder->new(quiet => 1);
my $dir= File::Temp->newdir;
$dir->unlink_on_destroy(0) if $keep;
$|= 1;
print "Compiler: ", ($ENV{CC} // $Config{cc}), "\n";

for my $name ($suite eq 'all' ? @suites : ($suite)) {
    my $run_seed= $seed   // $defaults{$name}[0];
    my $run_cases= $cases // $defaults{$name}[1];
    srand $run_seed;
    my $source= File::Spec->catfile("$dir", "$name.c");
    my $visibility= $name eq 'visibility';
    my $mixed= $name eq 'mixed' || $visibility;
    my @values= $mixed ? (undef, 0, 1, 2) : (undef, 1);
    print "$name: $run_cases cases, seed $run_seed, ", @values**@macros,
        " configurations\n";

    eval {
        open my $out, '>', $source or die "Can't write $source: $!\n";
        print {$out} <<'EOF';
#define HPA_CHECK(x) ((x) > 0)
#define HPA_ALIAS HPA_X
#define HPA_TRUE 1
#define HPA_DIVZERO (1 / 0)
extern int header_parser_audit(void);
EOF
        my $parser= HeaderParser->new;
        if ($name eq 'expressions') {
            for my $case (1 .. $run_cases) {
                my $input= expression(4);
                my $output= $parser->tidy_cond($input);
                print {$out} <<"EOF";
#if !!($input) != !!($output)
#error expression_value_changed_in_case_$case
#endif
EOF
            }
        }
        else {
            for my $case (1 .. $run_cases) {
                my $writes= $name eq 'stateful';

                # Both halves of the stateful suite write macros. Only the
                # odd cases can test those macros in a later guard.
                my $guards=
                      $mixed               ? \@mixed
                    : $writes && $case % 2 ? \@stateful
                    :                        \@boolean;

                my $marker= 0;
                my $input=
                    block($visibility ? 2 : 3, $guards, $writes, \$marker);

                emit_block_check($out, $parser, $input, $case, $writes,
                    $visibility);
            }
        }
        close $out or die "Can't close $source: $!\n";

        for my $index (0 .. @values**@macros - 1) {
            my %defines;
            my $configuration= $index;

            for my $macro (@macros) {
                my $value= $values[ $configuration % @values ];
                $configuration= int($configuration / @values);
                $defines{$macro}= $value if defined $value;
            }

            eval {
                $builder->compile(source => $source, defines => \%defines);
                1;
            } or die "Configuration "
                . join(', ',
                map { "$_=" . ($defines{$_} // 'undefined') } @macros)
                . " failed: $@";
        }
        1;
    } or do {
        my $error= $@;
        $dir->unlink_on_destroy(0);
        die "$name failed with seed $run_seed. Generated C: $source\n$error";
    };
    print "$name passed\n";
}
print "Generated C: $dir\n" if $keep;

sub pick {
    return $_[ int rand @_ ];
}

sub expression {
    my ($depth)= @_;
    return pick(@expression_leaves) if !$depth || rand() < 0.25;

    my $next= $depth - 1;
    my $kind= rand();
    return pick(@unary) . '(' . expression($next) . ')' if $kind < 0.20;

    if ($kind < 0.35) {
        return
              '('
            . expression($next) . ' ? '
            . expression($next) . ' : '
            . expression($next) . ')';
    }

    if ($kind < 0.45) {

        # A nonzero divisor keeps the source expression valid.
        return
              '('
            . expression($next) . ' '
            . pick('/', '%') . ' '
            . pick(1, 2, 3) . ')';
    }

    if ($kind < 0.55) {

        # Keep the shifted value small and unsigned, even for a negative
        # operand.
        return
              '(('
            . expression($next)
            . ' & 15U) '
            . pick('<<', '>>') . ' '
            . pick(0, 1, 2, 3) . ')';
    }

    return
          '('
        . expression($next) . ' '
        . pick(@binary) . ' '
        . expression($next) . ')';
}

sub block {
    my ($depth, $guards, $writes, $marker)= @_;
    my $text= '';

    # Leave some conditional arms empty to exercise regrouping without payload.
    return $text if rand() < 0.10;

    for (1 .. 1 + int rand 3) {
        if ($depth && rand() < 0.55) {
            $text .= '#if '
                . pick(@$guards) . "\n"
                . block($depth - 1, $guards, $writes, $marker);

            for (1 .. int rand 4) {
                $text .=
                      '#elif '
                    . pick(@$guards) . "\n"
                    . block($depth - 1, $guards, $writes, $marker);
            }
            if (rand() < 0.6) {
                $text .=
                    "#else\n" . block($depth - 1, $guards, $writes, $marker);
            }

            $text .= "#endif\n";
        }
        elsif ($writes && rand() < 0.55) {
            my $symbol= pick(qw(HPA_X HPA_Y));
            $text .= "#undef $symbol\n";
            $text .= "#define $symbol " . pick(0, 1, 2) . "\n" if rand() < 0.5;
        }
        else {
            $text .= 'HPA_MARK_' . ++$$marker . "\n";
        }
    }

    return $text;
}

sub emit_block_check {
    my ($out, $parser, $input, $case, $writes, $visibility)= @_;

    my $source_lines= $parser->parse_text($input);
    my $grouped_lines= $parser->group_content;
    my $output= $parser->lines_as_str($grouped_lines);

    # CPP would treat repeated identical defines as a single marker. Check
    # the complete marker list here so a duplicated line counts as a failure.
    my @original= sort { $a <=> $b } $input  =~ /^HPA_MARK_(\d+)$/mg;
    my @grouped= sort  { $a <=> $b } $output =~ /^HPA_MARK_(\d+)$/mg;
    die
        "Case $case lost or duplicated entries\nInput:\n$input\nOutput:\n$output"
        unless "@original" eq "@grouped";

    # After preprocessing, the remaining defines record the selected entries.
    for my $version ([ 'before', $input ], [ 'after', $output ]) {
        my ($prefix, $text)= @$version;

        print {$out} "#undef HPA_X\n#undef HPA_Y\n" if $writes;
        print {$out} $text =~
            s/^HPA_MARK_(\d+)$/#define ${prefix}_${case}_$1 1/mgr;

        if ($writes) {
            for my $symbol (qw(HPA_X HPA_Y)) {
                my $value= "${prefix}_${case}_$symbol";

                # An enum captures the expanded value before the next
                # version resets the macros. The generated writes use 0..2.
                print {$out} <<"EOF";
#ifdef $symbol
enum { $value = $symbol };
#else
enum { $value = -1 };
#endif
EOF
            }
        }
    }

    if ($visibility) {

        # Use the original directives as the oracle for both sets of guards.
        check_visibility($out, $case, 'source',  $source_lines);
        check_visibility($out, $case, 'grouped', $grouped_lines);
    }

    for my $marker (@original) {
        print {$out} <<"EOF";
#if defined(before_${case}_$marker) != defined(after_${case}_$marker)
#error selection_changed_in_case_${case}_entry_$marker
#endif
#undef before_${case}_$marker
#undef after_${case}_$marker
EOF
    }

    if ($writes) {
        for my $symbol (qw(HPA_X HPA_Y)) {
            print {$out} <<"EOF";
typedef char state_changed_in_case_${case}_${symbol}[
    (int)before_${case}_$symbol == (int)after_${case}_$symbol ? 1 : -1];
EOF
        }
    }
}

sub check_visibility {
    my ($out, $case, $version, $lines)= @_;

    for my $line (@$lines) {
        next unless $line->is_content;

        my ($marker)= $line->flat =~ /^HPA_MARK_(\d+)$/;
        die "Case $case has an unexpected $version entry\n"
            unless defined $marker;

        for my $known (0, 1) {
            my $guard=
                $line->reduce_conds(qr/defined\((HPA_A)\)/, { HPA_A => $known },
                );

            # Compare only when the compiler configuration matches the assumption.
            print {$out} <<"EOF";
#if defined(HPA_A) == $known
#if !!($guard) != defined(before_${case}_$marker)
#error ${version}_visibility_changed_in_case_${case}_entry_$marker
#endif
#endif
EOF
        }
    }
}
