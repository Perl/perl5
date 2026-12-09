use strict;
use warnings;
use Test::More;
use JSON::PP;
#SKIP_ALL_UNLESS_PP 4.19
#SKIP_ALL_UNLESS_XS 4.06
#SKIP_ALL_IF_CPANEL

# collect every value, calling incr_parse in the given context per chunk;
# an exception is returned in place of the values
sub feed {
    my ($json, $context, @chunks) = @_;
    my $values = eval { _feed($json, $context, @chunks) };
    return defined $values ? $values : "error: $@";
}

sub _feed {
    my ($json, $context, @chunks) = @_;
    my @values;
    for my $chunk (@chunks) {
        if ($context eq 'list') {
            push @values, $json->incr_parse($chunk);
        }
        else {
            $json->incr_parse($chunk);
            while (defined(my $value = $json->incr_parse)) {
                push @values, $value;
            }
        }
    }
    return \@values;
}

# a top-level number used to be returned as soon as it reached the end of
# the buffer, so its value depended on where the input was split
for my $context ('list', 'scalar') {
    for my $text ("12345 ", "-1.25e+3\n") {
        (my $number = $text) =~ s/\s+\z//;
        for my $split (0 .. length $text) {
            my $values = feed(JSON::PP->new, $context,
                              substr($text, 0, $split), substr($text, $split));
            is_deeply $values, [0 + $number],
                "$number split at $split is one value ($context)";
        }
    }

    is_deeply feed(JSON::PP->new, $context, '1', '2'), [],
        "a number at the end of the buffer waits for a delimiter ($context)";
    is_deeply feed(JSON::PP->new, $context, '1', '2', "\n"), [12],
        "appending whitespace completes it ($context)";
    is_deeply feed(JSON::PP->new, $context, '1 2 3 '), [1, 2, 3],
        "whitespace-separated numbers are unchanged ($context)";
    is_deeply feed(JSON::PP->new, $context, "1\n2\n"), [1, 2],
        "newline-delimited numbers are unchanged ($context)";
    is_deeply feed(JSON::PP->new, $context, '[1]2', '[3]'), [[1], 2, [3]],
        "a following JSON text delimits a number ($context)";
    is_deeply feed(JSON::PP->new, $context, '-1e', '5 '), [-100000],
        "an exponent split across chunks is completed ($context)";
    is_deeply feed(JSON::PP->new, $context, '"s"', 'true', ' '), ['s', JSON::PP::true],
        "strings and literals are unchanged ($context)";
    is_deeply feed(JSON::PP->new, $context, '[1', '2]'), [[12]],
        "numbers inside arrays are unchanged ($context)";
}

{
    my $json = JSON::PP->new->utf8;
    is_deeply feed($json, 'list', '4', '2', "\n"), [42], 'utf8 mode waits for a delimiter too';
}

{
    my $json = JSON::PP->new->max_size(3);
    eval { my $value = $json->incr_parse('1234') };
    like $@, qr/max_size/, 'a pending number still counts against max_size';
}

{
    my $json = JSON::PP->new->allow_nonref(0);
    is scalar $json->incr_parse('1'), undef, 'a pending number is not an error yet';
    eval { scalar $json->incr_parse(' ') };
    like $@, qr/JSON text must be an object or array/, 'allow_nonref(0) rejects it once complete';
}

{
    my $json = JSON::PP->new;
    is $json->decode('12'), 12, 'decode is unchanged';
    is_deeply [$json->decode_prefix('12')], [12, 2], 'decode_prefix is unchanged';
}

done_testing;
