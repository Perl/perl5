#!perl

# Test the API that finds the capture buffer a capture number or a name
# refers to: reg_logical_capture(), reg_named_capture() and
# RX_OFFS_COUNT(). XS::APItest is built like any other extension, so
# this also checks that extensions can use them.

use warnings;
use strict;

use Test::More;
use XS::APItest;

# Each result is RX_OFFS_COUNT(), the text of each capture number, and
# the text of the name given.

is_deeply([ XS::APItest::capture_api(qr/(a)(?<x>b)/, "ab", "x") ],
          [ 3, "a", "b", "b" ],
          "without a branch reset a number is its buffer");

is_deeply([ XS::APItest::capture_api(qr/(?|(a)|(b))(c)/, "bc", "x") ],
          [ 6, "b", "c", undef ],
          "a number shared in a branch reset refers to the buffer set");

is_deeply([ XS::APItest::capture_api(qr/\A(?|(?<x>a)|(?<x>b))+\z/,
                                     "ab", "x") ],
          [ 4, "b", "b" ],
          "a repeated branch reset refers to the buffer set last");

is_deeply([ XS::APItest::capture_api(qr/\A(?|(?<x>a)|(?<x>b))+\z/,
                                     "ba", "x") ],
          [ 4, "a", "a" ],
          "same in the other order");

is_deeply([ XS::APItest::capture_api(qr/(?|(?<x>a)|(?<y>b))/, "b", "x") ],
          [ 4, "b", "b" ],
          "a different name on the same number gives the same capture");

is_deeply([ XS::APItest::capture_api(qr/(?<x>a)?(?<x>b)/, "b", "x") ],
          [ 3, undef, "b", "b" ],
          "a name refers to the leftmost of its buffers that is set");

is_deeply([ XS::APItest::capture_api(qr/(a)/, "b", "x") ],
          [ ],
          "no match returns nothing");

done_testing();
