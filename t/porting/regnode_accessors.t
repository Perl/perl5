#!./perl

BEGIN {
    chdir 't' if -d 't';
    require './test.pl';
    set_up_inc('../lib');
}

use strict;
use warnings;
use Config;

# Keep raw field access in header macros so opcode layouts can change
# without changing their callers.
my $low_level = qr/
    \b(?:
        ARG[123][uiab](?:_AFTERCC)?(?:_(?:SET|LOC))?
        | ARGp(?:_SET)?
        | FLAGS | FIRST_BYTE | STR_LEN_U8
        | NEXT_OFF(?:_set|_base)?
    )\s*\(
    | (?: -> | \. ) \s* (?:
        head \s* \. \s* (?:data|data_u32) \b
        | arg[123] \s* \. \s* (?:i32|u32|hi_lo) \b
    )
    | \(\s*(?:const\s+)?struct\s+regnode_(?:anyofhs|bbm)\s*\*\s*\)
/x;

sub direct_accesses {
    my ($source, $header) = @_;

    # Keep newlines so diagnostics refer to the original source.
    $source =~ s{
        /\* .*? \*/ | // [^\n]*
        | " (?: \\. | [^"\\] )* "
        | ' (?: \\. | [^'\\] )* '
    }{' ' . ("\n" x ($& =~ tr/\n//)) . ' '}gsex;

    if ($header) {
        # A macro can span several lines. Do not exempt code after its
        # definition.
        $source =~ s{
            ^ [\t ]* \# [\t ]* define \b
            (?: [^\n]* \\ \r? \n )* [^\n]* (?: \n | \z )
        }{"\n" x ($& =~ tr/\n//)}gmex;
    }

    my @found;
    while ($source =~ /$low_level/g) {
        my $offset = $-[0];
        my $name = $&;
        $name =~ s/\s*\(\z//;
        my $line = 1 + (substr($source, 0, $offset) =~ tr/\n//);
        push @found, "$name at line $line";
    }
    return @found;
}

for my $call (qw(ARG1u ARG2i_SET ARG3a_LOC ARG2u_AFTERCC ARGp ARGp_SET FLAGS
                 NEXT_OFF NEXT_OFF_set FIRST_BYTE STR_LEN_U8)) {
    my @found = direct_accesses("$call(node);", 0);
    is(scalar @found, 1, "reject direct $call use");
}
my @comment = direct_accesses("/* FLAGS(node)\n */\nARG1u(node);", 0);
is($comment[0], 'ARG1u at line 3', 'report the original source line');

for my $source (
    '/* ARG1u(node) */ return REF_CAPTURE(node);',
    'warn("FLAGS(node)");',
    "// NEXT_OFF(node)\nreturn REGNODE_NEXT_OFFSET(node);",
    'worklist->head = next_item;',
) {
    my @found = direct_accesses($source, 0);
    is(scalar @found, 0, 'ignore comments, literals, and semantic accessors');
}
my $wrapper = "#define REF_CAPTURE(p) \\\n    ARG1u(p)\n";
my @wrapped = direct_accesses($wrapper, 1);
is(scalar @wrapped, 0, 'allow a header wrapper definition');
my @inline = direct_accesses($wrapper . "inline int f() { return ARG1u(p); }", 1);
is(scalar @inline, 1, 'a wrapper does not exempt following inline code');

for my $source (
    '((struct regnode_anyofhs *)scan)->string',
    '((struct regnode_bbm *)p)->bitmap',
    'p->head.data.u_8.flags',
    'p->arg1.hi_lo.u16a',
    'node.head.data.u_8.flags',
    'node.arg1.u32',
) {
    my @found = direct_accesses($source, 0);
    is(scalar @found, 1, "reject direct storage access: $source");
}

my @files = (glob('../regcomp*.c'), glob('../regcomp*.h'),
             '../regexec.c', '../reginline.h', '../regexp.h');

SKIP: {
    skip('Source files are unavailable when cross-compiling', scalar @files)
        if $Config{usecrosscompile};

    for my $file (@files) {
        open my $fh, '<', $file or die "Cannot open $file: $!";
        my $source = do { local $/; <$fh> };
        close $fh or die "Cannot close $file: $!";

        my @found = direct_accesses($source, $file =~ /\.h\z/);
        is(scalar @found, 0, "$file uses semantic regnode accessors")
            or diag(join "\n", @found);
    }
}

done_testing();
