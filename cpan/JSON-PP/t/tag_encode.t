use strict;
use warnings;
use Test::More;
use JSON::PP;
#SKIP_ALL_UNLESS_PP 4.19
#SKIP_ALL_UNLESS_XS 3.0

{
    package Tagged::Values;
    our @freeze;
    sub FREEZE { map { ref eq q{CODE} ? $_->() : $_ } @freeze }
    sub THAW { my ($class, $format, @values) = @_; bless [@values], $class }
}

my $json = JSON::PP->new->allow_tags->canonical;
my $obj = bless {}, 'Tagged::Values';

# FREEZE results are encoded like array elements
{
    local @Tagged::Values::freeze = ('text', 'a "b" [c]', undef, 3, [1, {a => 1}]);
    my $enc = $json->encode([$obj]);
    is $enc, '[("Tagged::Values")["text","a \"b\" [c]",null,3,[1,{"a":1}]]]',
        'FREEZE results are encoded as JSON values';
    is_deeply $json->decode($enc),
        [bless(['text', 'a "b" [c]', undef, 3, [1, {a => 1}]], 'Tagged::Values')],
        'the encoded tag round-trips';
}

{
    local @Tagged::Values::freeze = ();
    is $json->encode([$obj]), '[("Tagged::Values")[]]', 'an empty FREEZE result';
}

# as in JSON::XS, a tag takes no nesting level of its own when encoding,
# but arrays and hashes among the FREEZE results still do
{
    local @Tagged::Values::freeze = ([1]);
    my $shallow = JSON::PP->new->allow_tags->max_depth(1);
    is $shallow->encode($obj), '("Tagged::Values")[[1]]', 'a tag takes no nesting level';
    local @Tagged::Values::freeze = ([[1]]);
    eval { $shallow->encode($obj) };
    like $@, qr/maximum nesting/, 'FREEZE results still obey max_depth';
}

{
    local @Tagged::Values::freeze = ("a\x{263a}");
    is $json->ascii->encode($obj), '("Tagged::Values")["a\u263a"]', 'strings follow the encoder settings';
}

{
    my $class = 'Tagged"Values';
    no strict 'refs';
    *{"${class}::FREEZE"} = sub { () };
    is $json->encode(bless {}, $class), '("Tagged\"Values")[]', 'the class name is escaped';
}

done_testing;
