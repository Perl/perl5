#!perl -X

use strict;
use warnings;

use Test::More;
use Data::Dumper;

my $XS = defined &Data::Dumper::Dumpxs;
my $dollar = '${\q($)}';
my $at = '${\q(@)}';
my $dollar_brace = '${\q(${)}';
my $at_brace = '${\q(@{)}';
my $dollar_brace_bracket = '${\q(${[)}';
my $at_brace_bracket = '${\q(@{[)}';
my $dollar_brace_two_brackets = '${\q(${[[)}';
my $at_brace_two_brackets = '${\q(@{[[)}';
my $dollar_two_braces = '${\q(${{)}';
my $at_two_braces = '${\q(@{{)}';
my $dollar_bracket = '${\q($[)}';
my $at_bracket = '${\q(@[)}';

{
    my $q = q| \/ |;
    use Data::Dumper;
    my $qr = qr{$q};
    {
        no strict 'vars';
        eval Dumper $qr;
    }
    ok(!$@, "Dumping $qr with XS") or diag $@, Dumper $qr;
    local $Data::Dumper::Useperl = 1;
    {
        no strict 'vars';
        eval Dumper $qr;
    }
    ok(!$@, "Dumping $qr with PP") or diag $@, Dumper $qr;
}

{
    our $DUMP_INTERPOLATED;
    for my $case (
        [ q(@{[ $main::DUMP_INTERPOLATED++ ]}), $at_brace_bracket ],
        [ q(${[ $main::DUMP_INTERPOLATED++ ]}), $dollar_brace_bracket ],
        [ q(${[1]}), $dollar_brace_bracket ],
        [ q(${ [ $main::DUMP_INTERPOLATED++ ]}), $dollar_brace ],
        [ q(@{2}), $at_brace . '2}' ],
        [ q(${2}), $dollar_brace . '2}' ],
        [ q(@{ 1,2 }), $at_brace . ' 1,2 }' ],
        [ q(${ 1,2 }), $dollar_brace . ' 1,2 }' ],
        [ q(@{1,}), $at_brace . '1,}' ],
        [ q(${1,}), $dollar_brace . '1,}' ],
        [ q(@[1]), $at_bracket . '1]' ],
        [ q($[1]), $dollar_bracket . '1]' ],
        [ q(@{[[1]]}), $at_brace_two_brackets . '1]]}' ],
        [ q(${[[1]]}), $dollar_brace_two_brackets . '1]]}' ],
        [ q(@{{2}), $at_two_braces . '2}' ],
        [ q(${{2}), $dollar_two_braces . '2}' ],
        [ q(@foo), $at . 'foo' ],
        [ q($foo), $dollar . 'foo' ],
        [ q($|), '$|' ],
        [ q($\w), '$\w' ],
        [ q($\\w), '$\\w' ],
        [ q($!), $dollar . '!' ],
        [ q(\@{x}), '\@{x}' ],
        [ q(\${x}), '\${x}' ],
        [ ('\\' x 2) . '@foo', ('\\' x 2) . $at . 'foo' ],
        [ ('\\' x 2) . '$foo', ('\\' x 2) . $dollar . 'foo' ],
        [ ('\\' x 3) . '@foo', ('\\' x 3) . '@foo' ],
        [ ('\\' x 3) . '$foo', ('\\' x 3) . '$foo' ],
        [ ('\\' x 4) . '@foo', ('\\' x 4) . $at . 'foo' ],
        [ ('\\' x 4) . '$foo', ('\\' x 4) . $dollar . 'foo' ],
        [ ('\\' x 2) . '@{x}', ('\\' x 2) . $at_brace . 'x}' ],
        [ ('\\' x 2) . '$' . '{x}', ('\\' x 2) . $dollar_brace . 'x}' ],
        [ ('\\' x 3) . '@{x}', ('\\' x 3) . '@{x}' ],
        [ ('\\' x 3) . '$' . '{x}', ('\\' x 3) . '$' . '{x}' ],
        [ ('\\' x 4) . '@{x}', ('\\' x 4) . $at_brace . 'x}' ],
        [ ('\\' x 4) . '$' . '{x}', ('\\' x 4) . $dollar_brace . 'x}' ],
        [ ('\\' x 2) . '@[1]', ('\\' x 2) . $at_bracket . '1]' ],
        [ ('\\' x 2) . '$[1]', ('\\' x 2) . $dollar_bracket . '1]' ],
        [ ('\\' x 3) . '@[1]', ('\\' x 3) . '@[1]' ],
        [ ('\\' x 3) . '$[1]', ('\\' x 3) . '$[1]' ],
        [ ('\\' x 4) . '@[1]', ('\\' x 4) . $at_bracket . '1]' ],
        [ ('\\' x 4) . '$[1]', ('\\' x 4) . $dollar_bracket . '1]' ],
        [ q[($)], '($)' ],
        [ q[$(a)], '$(a)' ],
        [ q[$ ], '$ ' ],
        [ q[$], '$/' ],
    ) {
        my ($source, $escaped) = @$case;
        my $regexp = eval { qr/$source/ };
        if (my $error = $@) {
            die $error unless $] >= 5.026 && $] < 5.033006
                             && $error =~ /^Unescaped left brace in regex is illegal here/;
          SKIP: {
                skip "Perl $^V rejects an unescaped brace in $source", 1;
            }
            next;
        }
        for my $useperl (1, 0) {
            next if !$XS && !$useperl;
            local $Data::Dumper::Useperl = $useperl;
            local $DUMP_INTERPOLATED = 0;
            my $implementation = $useperl ? 'PP' : 'XS';
            my $dump = Dumper($regexp);
            like($dump, qr{qr/\Q$escaped\E},
                 "$implementation dumps $source");
            my $restored;
            {
                no strict 'vars';
                $restored = eval $dump;
            }
            is($@, '', "$implementation output evaluates for $source");
            is($DUMP_INTERPOLATED, 0,
               "$implementation does not interpolate $source");
            if (!$@) {
                for my $subject ('', '@', '@@', '@@@', '$', '$$',
                                 '@{2}', '@{{', '${2}', '${[1]}',
                                 '@{[1]}', '@[1]', '1', 'foo', '@foo', '$foo') {
                    is(!!($subject =~ $restored), !!($subject =~ $regexp),
                       "$implementation preserves $source against $subject");
                }
            }
            if ($source eq '$|') {
                ok('' =~ $restored, "$implementation preserves the anchor");
            }
        }
    }
}

done_testing();
