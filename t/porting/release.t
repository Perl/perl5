#!./perl -w

BEGIN {
    chdir 't' if -d 't';
    require "./test.pl";
    set_up_inc( '../lib', '..' );
}

use TestInit qw(T);    # T is chdir to the top level
use strict;

use lib './';
use Porting::release;

# expected attributes per version
my %test = (
    '5.26.0' => {
        revision    => 5,
        version     => 26,
        subversion  => 0,
        as_number   => '5.026000',
        type        => 'BLEAD-FINAL',
        previous    => '5.24.0',
        next        => '5.27.0',
        base        => '5.26',
        old_support => '5.22',
    },
    '5.26.0-RC1' => {
        revision    => 5,
        version     => 26,
        subversion  => 0,
        rc          => 1,
        without_rc  => '5.26.0',
        as_number   => '5.026000',
        type        => 'RC',
        previous    => '5.24.0',
        next        => '5.26.0',
        base        => '5.26',
        old_support => '5.22',
    },
    '5.26.1' => {
        revision    => 5,
        version     => 26,
        subversion  => 1,
        as_number   => '5.026001',
        type        => 'MAINT',
        previous    => '5.26.0',
        next        => '5.26.2',
        base        => '5.26',
        old_support => '5.24',
    },
    '5.27.0' => {
        revision    => 5,
        version     => 27,
        subversion  => 0,
        as_number   => '5.027000',
        type        => 'BLEAD-POINT',
        previous    => '5.26.0',
        next        => '5.27.1',
        base        => '5.27',
        old_support => '5.24',
    },
    '5.27.1' => {
        revision    => 5,
        version     => 27,
        subversion  => 1,
        as_number   => '5.027001',
        type        => 'BLEAD-POINT',
        previous    => '5.27.0',
        next        => '5.27.2',
        base        => '5.27',
        old_support => '5.24',
    },
    '5.46.0-RC0' => {
        revision    => 5,
        version     => 46,
        subversion  => 0,
        rc          => 0,
        without_rc  => '5.46.0',
        as_number   => '5.046000',
        type        => 'RC',
        previous    => '5.44.0',
        next        => '5.46.0',
        base        => '5.46',
        old_support => '5.42',
    },
);

# full tests
for my $v ( sort keys %test ) {
    my $t   = $test{$v};
    my $rel = Porting::release->new("v$v");
    is( $rel->as_string, $v, "v$v -> $v" );
    $rel = Porting::release->new($v);
    is( $rel,             $v,               "$v -> $v" );
    is( $rel->as_number,  $t->{as_number},  "$v -> $t->{as_number}" );
    is( $rel->revision,   $t->{revision},   "$v revision $t->{revision}" );
    is( $rel->version,    $t->{version},    "$v version $t->{version}" );
    is( $rel->subversion, $t->{subversion}, "$v subversion $t->{subversion}" );
    is( $rel->rc,         $t->{rc}, "$v rc " . ( $t->{rc} // '<undef>' ) );
    is( $rel->without_rc, $t->{without_rc} // $rel,
        "$v without_rc " . ( $t->{without_rc} // '<undef>' ) );
    is( $rel->type,     $t->{type},     "$v is a $t->{type}" );
    is( $rel->previous, $t->{previous}, "$v previous $t->{previous}" );
    is( $rel->next,     $t->{next},     "$v next $t->{next}" );
    is( $rel->base,     $t->{base},     "$v base $t->{base}" );
    is( $rel->old_support, $t->{old_support},
        "$v old_support $t->{old_support}" );
}

# current version
{
    my $rel = Porting::release->new($^V);
    is( "v$rel",         $^V, "$rel vs \$^V" );
    is( $rel->as_number, $],  "$rel vs \$]" );
}

# examples from the RMG

# 5.X.Y -> 5.LAST
my %previous = qw(
  5.41.9  5.41.8
  5.40.1  5.40.0
  5.40.0  5.38.0
  5.41.0  5.40.0
);
for my $v ( sort keys %previous ) {
    is( Porting::release->new($v)->previous->as_string,
        $previous{$v}, "previous: $v -> $previous{$v}" );
}

# 5.X.Y -> 5.NEXT
my %next = qw(
  5.41.9  5.41.10
  5.40.1  5.40.2
  5.40.0  5.41.0
  5.41.0  5.41.1
);
for my $v ( sort keys %next ) {
    is( Porting::release->new($v)->next->as_string,
        $next{$v}, "next: $v -> $next{$v}" );
}

done_testing();
