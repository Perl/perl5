use strict;
use warnings;
use Test::More;
use JSON::PP;
#SKIP_ALL_UNLESS_PP 4.19
#SKIP_ALL_UNLESS_XS 4.05

{
    package Tagged::Values;
    sub THAW { my ($class, $format, @values) = @_; bless \@values, $class }
}

my $json = JSON::PP->new->allow_tags;
is_deeply $json->decode('("Tagged::Values")[1,"text"]'),
    bless([1, 'text'], 'Tagged::Values'), 'tagged values still decode';

# as in JSON::XS 4.05, a tag is one level and its argument array another
is_deeply $json->max_depth(2)->decode('("Tagged::Values")[1]'),
    bless([1], 'Tagged::Values'), 'a tag and its array take two levels';
eval { $json->max_depth(1)->decode('("Tagged::Values")[1]') };
{ #SKIP_IF_CPANEL
like $@, qr/maximum nesting level .*, at character offset 19 /, 'the argument array exceeds a max_depth of 1';
}

my $nested = '("Tagged::Values")[("Tagged::Values")[1]]';
is_deeply $json->max_depth(4)->decode($nested),
    bless([bless([1], 'Tagged::Values')], 'Tagged::Values'),
    'nested tags take two levels each';
{ #SKIP_IF_CPANEL
eval { $json->max_depth(2)->decode($nested) };
like $@, qr/maximum nesting level .*, at character offset 19 /, 'the inner tag is reported at its "("';
eval { $json->max_depth(3)->decode($nested) };
like $@, qr/maximum nesting/, 'the inner argument array still obeys max_depth';
}

$json->max_depth(32);
{ #SKIP_IF_CPANEL
eval { $json->decode('(' x 33) };
like $@, qr/maximum nesting/, 'nested tag names are charged against max_depth';
eval { $json->decode('("Tagged::Values")' x 33) };
like $@, qr/maximum nesting/, 'nested tag values are charged against max_depth';
}

done_testing;
