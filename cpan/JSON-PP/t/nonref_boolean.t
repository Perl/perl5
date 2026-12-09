use strict;
use warnings;
use Test::More;
use JSON::PP;
#SKIP_ALL_UNLESS_PP 4.19
#SKIP_ALL_UNLESS_XS 4.0
#SKIP_ALL_IF_CPANEL

# true and false decode to JSON::PP::Boolean objects, which slipped past
# the allow_nonref check that only looked for non-references
my $nonref = qr/JSON text must be an object or array/;
my $json = JSON::PP->new->allow_nonref(0);

for my $text ('true', 'false', ' true ') {
    eval { $json->decode($text) };
    like $@, $nonref, "decode rejects top-level $text";
    eval { $json->decode_prefix($text) };
    like $@, $nonref, "decode_prefix rejects top-level $text";
    $json->incr_reset;
    eval { my $value = $json->incr_parse($text) };
    like $@, $nonref, "scalar incr_parse rejects top-level $text";
    $json->incr_reset;
    eval { my @values = $json->incr_parse($text) };
    like $@, $nonref, "list incr_parse rejects top-level $text";
}
$json->incr_reset;

is_deeply $json->decode('[true,false]'), [JSON::PP::true, JSON::PP::false], 'nested booleans are accepted';
ok( JSON::PP->new->decode('true'), 'allow_nonref (default) accepts top-level true' );

# like JSON::XS, only the decoded value's type matters, not what a hook returns
{
    my $decoded = JSON::PP->new->allow_nonref(0)->boolean_values([0], [1])->decode('true');
    is_deeply $decoded, [1], 'reference boolean_values are accepted as JSON::XS does';
    eval { JSON::PP->new->allow_nonref(0)->boolean_values(0, 1)->decode('true') };
    like $@, $nonref, 'scalar boolean_values are still rejected';
}

done_testing;
