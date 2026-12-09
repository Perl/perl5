use strict;
use warnings;
use Test::More;
use JSON::PP;
#SKIP_ALL_UNLESS_PP 4.19

eval { require Math::BigFloat; 1 }
    or plan skip_all => 'Math::BigFloat is not available';

my $json = JSON::PP->new->allow_bignum;
for my $text ('1e65', '1e-65', '-1.234567890123456789e100',
              '1e-100', '1e100') {
    my $number = $json->decode($text);
    my $before = $number->bsstr;
    my ($encoded, $error);
    {
        no warnings qw(redefine once);
        local *Math::BigFloat::bstr = sub { die "decimal expansion attempted\n" };
        $encoded = eval { $json->encode([$number]) };
        $error = $@;
    }
    is $error, '', "$text does not expand decimal digits";
    is $encoded, '[' . $before . ']', "$text uses compact numeric notation";
    SKIP: {
        skip 'encoding failed', 1 unless defined $encoded;
        my $decoded = $json->decode($encoded)->[0];
        is $decoded->bcmp($number), 0, "$text retains its exact numeric value";
    }
    is $number->bsstr, $before, 'encoding does not mutate the input';
}

for my $case (['1e64', '1' . ('0' x 64)],
              ['1e-64', '0.' . ('0' x 63) . '1'],
              ['2.0000000000000000001', '2.0000000000000000001'],
              ['0e100', '0']) {
    is $json->encode($json->decode($case->[0])), $case->[1],
        "$case->[0] retains ordinary decimal output";
}

my $precise = Math::BigFloat->new('1.23');
$precise->accuracy(5);
is $json->encode($precise), '1.2300', 'ordinary precision padding is preserved';

{
    package Compact::Float;
    our @ISA = ('Math::BigFloat');
}
my $subclass = Compact::Float->new('1e65');
is $json->encode({ number => $subclass }), '{"number":1e+65}',
    'inherited BigFloat behavior is bounded in object values';

for my $special ('NaN', 'inf', '-inf') {
    my $number = Math::BigFloat->new($special);
    is $json->encode($number), "$number", 'non-finite handling is unchanged';
}

done_testing;
