#!perl

# Tests for the special %p formats of sv_vcatpvfn(), such as SVf32 and
# HEKf256, applied to ASCII, Latin-1 and UTF-8 strings. The expected
# result is always what the equivalent Perl-level operation gives on
# the same string: a precision counts characters, as in "%.32s".

use strict;
use warnings;

use Test::More;

use XS::APItest;

binmode Test::More->builder->$_, ":utf8"
    for qw(output failure_output todo_output);

our $TODO;

sub upgraded {
    my $s = shift;
    utf8::upgrade($s);
    return $s;
}

sub downgraded {
    my $s = shift;
    utf8::downgrade($s);
    return $s;
}

# Format the single argument $str with the named format, appended to
# $target, and compare with $target . $want.
sub check {
    my ($name, $kind, $target, $str, $want, $desc) = @_;
    my $fmt = '%' . special_pformat($name);
    my $got = test_sv_catpvf_arg($target, $fmt, $kind, $str);
    is($got, $target . $want, "$name: $desc");
}

# The formats with a precision. A UTF-8 string that is longer in bytes
# than the precision is truncated in bytes, which can split a character.

my @precision = (
    [ SVf_1   => sv  => 1   ],
    [ SVf_3   => sv  => 3   ],
    [ SVf32   => sv  => 32  ],
    [ SVf256  => sv  => 256 ],
    [ HEKf256 => hek => 256 ],
);

for my $case (@precision) {
    my ($name, $kind, $n) = @$case;

    my @strings = (
        [ ascii             => "a" x ($n + 5)                         ],
        [ 'ascii short'     => "a" x $n                               ],
        [ 'Latin-1 bytes'   => downgraded("\xE9" x ($n + 5))          ],
        [ 'Latin-1 upgraded'=> upgraded("\xE9" x ($n + 5))            ],
        [ 'UTF-8 split'     => upgraded("a" x ($n - 1) . "\xE9b")     ],
        [ 'UTF-8 2-byte'    => "\x{100}" x ($n + 5)                   ],
        [ 'UTF-8 4-byte'    => "a" x ($n - 1) . "\x{1F600}" x 3       ],
        [ 'UTF-8 fits'      => "\x{100}" x $n                         ],
        [ 'UTF-8 empty'     => upgraded("")                           ],
    );

    for my $s (@strings) {
        my ($desc, $str) = @$s;
        my $want = substr($str, 0, $n);
        my $bytes = do { use bytes; length $str };
        local $TODO = utf8::is_utf8($str) && $bytes > $n
            ? "precision counts bytes on UTF-8 strings" : undef;
        check($name, $kind, "", $str, $want, $desc);
        check($name, $kind, "\x{100}:", $str, $want, "$desc, UTF-8 target");
    }
}

# Formats without a precision: the argument is appended whole, and a
# UTF-8 argument or target upgrades the other.

my @whole = (
    [ SVf     => 'sv'      ],
    [ HEKf    => 'hek'     ],
    [ UTF8f   => 'utf8f'   ],
    [ PNf     => 'padname' ],
);

for my $case (@whole) {
    my ($name, $kind) = @$case;
    for my $s ([ ascii              => "abc"                  ],
               [ 'Latin-1 bytes'    => downgraded("caf\xE9")  ],
               [ 'Latin-1 upgraded' => upgraded("caf\xE9")    ],
               [ 'UTF-8'            => "\x{442}\x{1F600}"     ])
    {
        my ($desc, $str) = @$s;
        for my $target ("x:", downgraded("\xE9:"), "\x{100}:") {
            check($name, $kind, $target, $str, $str,
                  sprintf "%s, target %vx", $desc, $target);
        }
    }
}

# HvNAMEf takes the name from a stash.

for my $pkg ("Plain::Pkg", downgraded("Caf\xE9"), "P\x{442}k\x{1F600}") {
    my $obj = bless {}, $pkg;
    for my $target ("x:", "\x{100}:") {
        check(HvNAMEf => hv => $target, $obj, $pkg,
              sprintf "%vx, target %vx", $pkg, $target);
    }
}

done_testing();
