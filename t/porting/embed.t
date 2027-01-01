#!./perl -w

BEGIN {
    push @INC, '.'  if -f './TestInit.pm';
    push @INC, '..' if -f '../TestInit.pm';
}
use TestInit qw(T A);
use strict;
use Cwd        qw(getcwd);
use File::Temp qw(tempdir);

# The style of this file is determined by:
#
# perltidy -w -ple -bbb -bbc -bbs -nolq -l=80 -noll -nola \
#   -isbc -nolc -otr -kis -ci=4 -se -sot -sct -nsbl -pt=2 -fs  \
#   -fsb='#start-no-tidy' -fse='#end-no-tidy' -cpb -bfvt=2

require './t/test.pl';

our $IS_EBCDIC;
skip_all("HeaderParser hasn't been ported to EBCDIC") if $IS_EBCDIC;

# Load HeaderParser only after the platform check above.
require './regen/embed.pl';

my $dir       = tempdir(CLEANUP => 1);
my $embed_fnc = "$dir/embed.fnc";
my $crlf_fnc  = "$dir/crlf-embed.fnc";

# Pointer size controls both the arguments and whether a context is needed.
my $fixture = <<'POINTER_SIGNATURES';
#if PTRSIZE >= 8
pT|int|embed_test_guarded|NN const char *str
#else
p|int|embed_test_guarded|NN const char *str|int len
#endif
POINTER_SIGNATURES

# In the matrix, the context varies independently within each size branch.
# Use a fixture-only name in the C compiler's diagnostics.
$fixture .= <<'CONTEXT_MATRIX';
#if PTRSIZE >= 8
# if defined(MULTIPLICITY) && \
     (defined(PERL_IMPLICIT_SYS) || defined(PERL_TRACK_MEMPOOL) || defined(DEBUGGING))
h|int|embed_test_matrix|NN const char *str|int len|unsigned hash
# else
hT|int|embed_test_matrix|NN const char *str|int len|unsigned hash
# endif
#else
# if defined(MULTIPLICITY) && (defined(PERL_IMPLICIT_SYS) || defined(PERL_TRACK_MEMPOOL) || defined(DEBUGGING))
h|int|embed_test_matrix|NN const char *str|unsigned long packed
# else
hT|int|embed_test_matrix|NN const char *str|unsigned long packed
# endif
#endif
CONTEXT_MATRIX

# Each arm supplies a different signature for the same public macro wrapper.
$fixture .= <<'MACRO_WRAPPERS';
#if defined(EMBED_TEST_A)
ATmp|int|embed_test_macro|int arg
#elif defined(EMBED_TEST_B)
ATmp|int|embed_test_macro|int left|int right
#else
ATmp|int|embed_test_macro|int left|int middle|int right
#endif
MACRO_WRAPPERS

for my $file ($embed_fnc, $crlf_fnc) {
    my $input = $file eq $crlf_fnc ? $fixture =~ s/\n/\r\n/gr : $fixture;
    open my $fnc, '>:raw', $file or die "Can't write $file: $!";
    print {$fnc} $input or die "Can't write $file: $!";
    close $fnc          or die "Can't close $file: $!";
}

my @tidied;
for my $file ($embed_fnc, $crlf_fnc) {
    runperl(progfile => 'regen/tidy_embed.pl', args => [$file]);
    my $ending = $file eq $crlf_fnc ? 'CRLF' : 'LF';
    is($?, 0, "tidy_embed.pl accepts the $ending fixture");
    open my $fnc, '<:raw', $file or die "Can't read $file: $!";
    local $/;
    push @tidied, scalar <$fnc>;
    close $fnc or die "Can't close $file: $!";
}
is($tidied[1], $tidied[0], 'CRLF input tidies to the same bytes as LF input');
unlike($tidied[1], qr/\r/,
    'tidy_embed.pl writes changed output with LF endings');

like(
    runperl(progfile => 'regen/tidy_embed.pl', args => [ '--tap', $embed_fnc ]),
    qr/^ok - /,
    'tidying the fixture a second time makes no edits',
);

my $tidy_crlf = $tidied[1] =~ s/\n/\r\n/gr;
{
    open my $fnc, '>:raw', $crlf_fnc or die "Can't write $crlf_fnc: $!";
    print {$fnc} $tidy_crlf or die "Can't write $crlf_fnc: $!";
    close $fnc              or die "Can't close $crlf_fnc: $!";
}
like(
    runperl(progfile => 'regen/tidy_embed.pl', args => [ '--tap', $crlf_fnc ]),
    qr/^ok - /,
    'already tidy CRLF input passes the check',
);
{
    open my $fnc, '<:raw', $crlf_fnc or die "Can't read $crlf_fnc: $!";
    local $/;
    is(scalar <$fnc>,
        $tidy_crlf, 'already tidy CRLF input keeps its line endings');
    close $fnc or die "Can't close $crlf_fnc: $!";
}

mkdir "$dir/regen" or die "Can't make $dir/regen: $!";
open my $ops, '>', "$dir/regen/opcodes" or die "Can't create opcodes: $!";
close $ops or die "Can't close opcodes: $!";

my ($all, $api, $ext_re, $ext, $core) = setup_embed("$dir/");

my $root = getcwd();
chdir $dir or die "Can't chdir to $dir: $!";

my @warnings;
my $generated = eval {

    # Keep regen_lib.pl's final change summary out of the TAP stream.
    our $Verbose;
    local $Verbose = -1;
    local $SIG{__WARN__} = sub { push @warnings, @_ };

    generate_proto_h($all);
    generate_embed_h($all, $api, $ext, $ext_re, $core);
    generate_long_names_c();
    1;
};
my $error = $@;

chdir $root or die "Can't chdir to $root: $!";
die $error unless $generated;

is(join('', @warnings), '', 'generating the fixture produces no warnings');

sub guarded_lines {
    my ($file, $match) = @_;
    my $parser = HeaderParser->read_file("$dir/$file");

    return join "", map {
        my $guard = join " && ", map { @$_ } @{ $_->cond };
        "$guard: " . $_->flat . "\n";
    } grep { $_->is_content && $_->flat =~ $match } @{ $parser->lines };
}

is(guarded_lines('proto.h', qr/^Perl_embed_test_guarded\(/),
    <<'EOF', 'the guarded prototypes keep their arguments and context');
PTRSIZE >= 8: Perl_embed_test_guarded(const char *str)
!( PTRSIZE >= 8 ): Perl_embed_test_guarded(pTHX_ const char *str, int len)
EOF

my $assertions = guarded_lines('proto.h',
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

my $short_name_guard = '!defined(PERL_DO_UNDEFS) && defined(PERL_CORE)';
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

my @declarations = split /\n/,
    guarded_lines('proto.h', qr/^embed_test_matrix\(/);
is(scalar @declarations,
    4, 'each pointer-size and context variant has one declaration');

{
    require ExtUtils::CBuilder;
    my $compiler = ExtUtils::CBuilder->new(quiet => 1);

    my $file = "$dir/matrix.c";

    my $check = eval {
        for my $ptrsize (4, 8, 16) {
            for my $multiplicity (0, 1) {
                for my $mode ('',
                    qw(PERL_IMPLICIT_SYS PERL_TRACK_MEMPOOL DEBUGGING))
                {
                    my $context =
                        $multiplicity && length($mode) ? 'void *, ' : '';
                    my $key = $ptrsize >= 8 ? 'int, unsigned' : 'unsigned long';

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
typedef char matrix_declaration_exists[sizeof(&embed_test_matrix) ? 1 : -1];
int embed_test_matrix(${context}const char *, $key);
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
    my $matrix_error = $@;

    ok($check,
        'generated prototypes match the expected signature in every configuration'
    ) or diag($matrix_error);
}

done_testing();
