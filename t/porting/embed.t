#!./perl -w

BEGIN {
    push @INC, '.'  if -f './TestInit.pm';
    push @INC, '..' if -f '../TestInit.pm';
}
use TestInit qw(T A);
use strict;
use Cwd        qw(getcwd);
use File::Temp qw(tempdir);

require './t/test.pl';

our $IS_EBCDIC;
skip_all("HeaderParser hasn't been ported to EBCDIC") if $IS_EBCDIC;

require './regen/embed.pl';

local $ENV{PERL_HEADER_PARSER_PARANOID};

my $dir= tempdir(CLEANUP => 1);
my $embed_fnc= "$dir/embed.fnc";

open my $fnc, '>', $embed_fnc or die "Can't write $embed_fnc: $!";

# Pointer size controls both the arguments and whether a context is needed.
print {$fnc} <<'POINTER_SIGNATURES';
#if PTRSIZE >= 8
pT|int|embed_test_guarded|NN const char *str
#else
p|int|embed_test_guarded|NN const char *str|int len
#endif
POINTER_SIGNATURES

# In the matrix, the context varies independently within each size branch.
print {$fnc} <<'CONTEXT_MATRIX';
#if PTRSIZE >= 8
# if defined(MULTIPLICITY) && (defined(PERL_IMPLICIT_SYS) || defined(PERL_TRACK_MEMPOOL) || defined(DEBUGGING))
p|int|embed_test_matrix|NN const char *str|int len|unsigned hash
# else
pT|int|embed_test_matrix|NN const char *str|int len|unsigned hash
# endif
#else
# if defined(MULTIPLICITY) && (defined(PERL_IMPLICIT_SYS) || defined(PERL_TRACK_MEMPOOL) || defined(DEBUGGING))
p|int|embed_test_matrix|NN const char *str|unsigned long packed
# else
pT|int|embed_test_matrix|NN const char *str|unsigned long packed
# endif
#endif
CONTEXT_MATRIX

# Each arm supplies a different signature for the same public macro wrapper.
print {$fnc} <<'MACRO_WRAPPERS';
#if defined(EMBED_TEST_A)
ATmp|int|embed_test_macro|int arg
#elif defined(EMBED_TEST_B)
ATmp|int|embed_test_macro|int left|int right
#else
ATmp|int|embed_test_macro|int left|int middle|int right
#endif
MACRO_WRAPPERS

close $fnc or die "Can't close $embed_fnc: $!";

runperl(progfile => 'regen/tidy_embed.pl', args => [$embed_fnc]);
is($?, 0, 'tidy_embed.pl accepts the fixture');

like(
    runperl(progfile => 'regen/tidy_embed.pl', args => [ '--tap', $embed_fnc ]),
    qr/^ok - /,
    'tidying the fixture a second time makes no edits',
);

mkdir "$dir/regen" or die "Can't make $dir/regen: $!";
open my $ops, '>', "$dir/regen/opcodes" or die "Can't create opcodes: $!";
close $ops or die "Can't close opcodes: $!";

my ($all, $api, $ext_re, $ext, $core)= setup_embed("$dir/");

my $root= getcwd();
chdir $dir or die "Can't chdir to $dir: $!";

my @warnings;
my $generated= eval {

    # Keep regen_lib.pl's final change summary out of the TAP stream.
    our $Verbose;
    local $Verbose= -1;
    local $SIG{__WARN__}= sub { push @warnings, @_ };

    generate_proto_h($all);
    generate_embed_h($all, $api, $ext, $ext_re, $core);
    generate_long_names_c();
    1;
};
my $error= $@;

chdir $root or die "Can't chdir to $root: $!";
die $error unless $generated;

is(join('', @warnings), '', 'generating the fixture produces no warnings');

sub guarded_lines {
    my ($file, $match)= @_;
    my $parser= HeaderParser->read_file("$dir/$file");

    return join "", map {
        my $guard= join " && ", map { @$_ } @{ $_->cond };
        "$guard: " . $_->flat . "\n";
    } grep { $_->is_content && $_->flat =~ $match } @{ $parser->lines };
}

is(guarded_lines('proto.h', qr/^Perl_embed_test_guarded\(/),
    <<'EOF', 'the guarded prototypes keep their arguments and context');
PTRSIZE >= 8: Perl_embed_test_guarded(const char *str)
!( PTRSIZE >= 8 ): Perl_embed_test_guarded(pTHX_ const char *str, int len)
EOF

my $assertions= guarded_lines('proto.h',
    qr/^#define PERL_ARGS_ASSERT_EMBED_TEST_GUARDED\b/);

like(
    $assertions,
    qr/^PTRSIZE >= 8: .*assert\(str\)/m,
    'the wide prototype checks its pointer'
);
like(
    $assertions,
    qr/^!\( PTRSIZE >= 8 \): .*Perl_assert_aTHX;.*assert\(str\)/m,
    'the narrow prototype checks both its context and pointer'
);

my $short_name_guard= '!defined(PERL_DO_UNDEFS) && defined(PERL_CORE)';
is(guarded_lines('embed.h', qr/^#define embed_test_guarded\b/),
    <<"EOF", 'the short-name macros follow the prototypes');
$short_name_guard && PTRSIZE >= 8: #define embed_test_guarded Perl_embed_test_guarded
$short_name_guard && !( PTRSIZE >= 8 ): #define embed_test_guarded(a,b) Perl_embed_test_guarded(aTHX_ a,b)
EOF

is(guarded_lines('long_names.c', qr/^Perl_embed_test_macro\(/),
    <<'EOF', 'each arm of the if/elif/else produces its own long-name wrapper');
defined(EMBED_TEST_A): Perl_embed_test_macro(int arg)
!defined(EMBED_TEST_A) && defined(EMBED_TEST_B): Perl_embed_test_macro(int left, int right)
!defined(EMBED_TEST_A) && !defined(EMBED_TEST_B): Perl_embed_test_macro(int left, int middle, int right)
EOF

my @declarations= split /\n/,
    guarded_lines('proto.h', qr/^Perl_embed_test_matrix\(/);
is(scalar @declarations,
    4, 'each pointer-size and context variant has one declaration');

SKIP: {
    require ExtUtils::CBuilder;
    my $compiler= ExtUtils::CBuilder->new(quiet => 1);
    skip('no C compiler available', 1) unless $compiler->have_compiler();

    my $file= "$dir/matrix.c";

    my $check= eval {
        for my $ptrsize (4, 8) {
            for my $multiplicity (0, 1) {
                for my $mode ('',
                    qw(PERL_IMPLICIT_SYS PERL_TRACK_MEMPOOL DEBUGGING))
                {
                    my $context=
                        $multiplicity && length($mode) ? 'void *, ' : '';
                    my $key= $ptrsize == 8 ? 'int, unsigned' : 'unsigned long';

                    open my $fh, '>', $file or die "Can't write $file: $!";

                    # The compiler can inherit flags such as -DDEBUGGING
                    # from the Perl build. Each matrix row sets its own macros.
                    print {$fh} <<"EOF";
#undef PTRSIZE
#undef MULTIPLICITY
#undef PERL_IMPLICIT_SYS
#undef PERL_TRACK_MEMPOOL
#undef DEBUGGING

#define PTRSIZE $ptrsize
EOF
                    print {$fh} "#define MULTIPLICITY 1\n" if $multiplicity;
                    print {$fh} "#define $mode 1\n"        if length $mode;

                    # Taking the address requires proto.h to declare the function.
                    # The redeclaration checks the selected argument types.
                    print {$fh} <<"EOF";

#define START_EXTERN_C
#define END_EXTERN_C
#define PERL_CALLCONV
#define __attribute__nonnull__(which)
#define __attribute__visibility__(mode)
#define pTHX_ void *context,
#include "proto.h"
typedef char matrix_declaration_exists[sizeof(&Perl_embed_test_matrix) ? 1 : -1];
int Perl_embed_test_matrix(${context}const char *, $key);
EOF
                    close $fh or die "Can't close $file: $!";

                    eval {
                        $compiler->compile(source => $file);
                        1;
                    } or die
                        "PTRSIZE=$ptrsize MULTIPLICITY=$multiplicity mode='$mode': $@";
                }
            }
        }
        1;
    };
    my $matrix_error= $@;

    ok($check,
        'generated prototypes match the expected signature in every configuration'
    ) or diag($matrix_error);
}

{
    my $parser= HeaderParser->new;
    my %visibility_by_file;

    # The same guard is known in its own header and unresolved elsewhere.
    for my $case (
        [ 'embed_test.h', '0' ],
        [ 'other_test.h', 'defined(PERL_EMBED_TEST_H)' ],
        [ 'embed_test.h', '0' ],
    ) {
        my ($file, $expected)= @$case;
        my $line= HeaderLine->new(
            source   => $file,
            type     => 'content',
            sub_type => '#define',
            cond     => [ ['defined(PERL_EMBED_TEST_H)'] ],
        );

        is(
            get_and_set_cpp_visibility(
                'embed_guard_probe', $line, $parser, \%visibility_by_file
            ),
            $expected,
            "reduce the guard with assumptions for $file"
        );
    }
}

{
    my $parser= HeaderParser->new;
    my %visibility_by_file;

    # PERL_EXT is only defined when probing visibility for extensions.
    # Keep both the selected visibility and the residual guard on cache hits.
    my $extension= 'defined(PERL_EXT)';
    my $first= 'defined(FIRST)';
    my $second= 'defined(SECOND)';

    for my $case (
        [ [],                                    1,   '1' ],
        [ [ [$extension] ],                      'E', '1' ],
        [ [ [ $extension, $first ], [$second] ], 'E', "$first && $second" ],
        [ [ [ $extension, $second ], [$first] ], 'E', "$second && $first" ],
        [ [ [ $extension, $first ], [$second] ], 'E', "$first && $second" ],

        # Lengths distinguish these sequences even though both spell ABC.
        [ [ [ 'A',  'BC' ] ], 1, '( A ) && ( BC )' ],
        [ [ [ 'AB', 'C' ] ],  1, '( AB ) && ( C )' ],
    ) {
        my ($guards, $code, $condition)= @$case;
        my $line= HeaderLine->new(source => 'embed_test.h', cond => $guards);

        my ($visible, $remaining)=
            cpp_visibility($line, $parser, \%visibility_by_file);
        my $guards_as_text= join ' && ', map { @$_ } @$guards;

        is($visible,   $code,      "visibility for '$guards_as_text'");
        is($remaining, $condition, "remaining guard for '$guards_as_text'");
    }
}

done_testing();
