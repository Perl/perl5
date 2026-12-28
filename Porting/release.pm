use v5.20;
use warnings;
use experimental 'signatures';

package Porting::release;

use overload
  '""'     => \&as_string,
  '0+'     => \&as_number,
  fallback => 1;

sub new ( $class, $v ) {
    $v =~ m{^ v? 5\. (\d{1,2}) \. (\d{1,2}) (?: -RC(\d+) )? $}xms
      or die "Version must be 5.x.y or 5.x.y-RC#\n";
    my ( $version, $subversion, $rc ) = ( $1, $2, $3 );    # see patchlevel.h
    if ( $version % 2 != 0 ) {
        defined $rc
          and die "Cannot have BLEAD-POINT RC release\n";
    }
    return bless {
        revision   => 5,
        version    => $version,
        subversion => $subversion,
        rc         => $rc,
    }, $class;
}

sub revision   ($self) { $self->{revision} }
sub version    ($self) { $self->{version} }
sub subversion ($self) { $self->{subversion} }
sub rc         ($self) { $self->{rc} }

sub is_rc ($self) { defined $self->rc }

sub without_rc ($self) {
    __PACKAGE__->new( join '.', $self->revision, $self->version,
        $self->subversion );
}

sub as_string ( $self, @ ) {
    join( '.', $self->revision, $self->version, $self->subversion )
      . ( $self->is_rc && "-RC" . $self->rc );
}

sub as_number ( $self, @ ) {
    return sprintf( "%d.%03d%03d",
        $self->revision, $self->version, $self->subversion );
}

sub type ($self) {

    # 5.26.0       BLEAD-FINAL
    # 5.26.0-RC1   RC
    # 5.26.1       MAINT
    # 5.27.0       BLEAD-POINT
    # 5.27.1       BLEAD-POINT
    return
        $self->version % 2 ? 'BLEAD-POINT'
      : $self->is_rc       ? 'RC'
      : $self->subversion  ? 'MAINT'
      :                      'BLEAD-FINAL';
}

sub previous ($self) {
    my $version = $self->version;
    return __PACKAGE__->new(
        join( '.',
            $self->revision,
            $self->subversion ? ( $version, $self->subversion - 1 )
            : $version % 2    ? ( $version - 1, 0 )
            :                   ( $version - 2, 0 ) )
    );
}

sub next ($self) {
    my ( $type, $version, $subversion ) =
      ( $self->type, $self->version, $self->subversion );
    return __PACKAGE__->new(
        join( '.',
            $self->revision,
            $type eq 'RC'                           ? ( $version, $subversion )
            : $subversion == 0 && $version % 2 == 0 ? ( $version + 1, 0 )
            :   ( $version, $subversion + 1 ) )
    );
}

sub base ($self) {
    return join( '.', $self->revision, $self->version );
}

sub old_support ($self) {
    my $version = $self->version;
    return join( '.',
        $self->revision,
        $self->type eq 'BLEAD-POINT' ? $version - 3
        : $self->type eq 'MAINT'     ? $version - 2
        :                              $version - 4 );
}

1;

__END__

=head1 NAME

Porting::release - Helper class to manage Perl release versions

=head1 SYNOPSIS

    use lib './';
    use Porting::release;

=head1 DESCRIPTION

This module makes it easier to manipulate Perl release version numbers
and obtain various information about them.

=head1 METHODS

=head2 new

    my $version = Porting::release->new( $v );

Return an object representing a Perl release version.

Dies with C<Version must be 5.x.y or 5.x.y-RC#> if the argument
does not look like a Perl version number.

=head2 revision

The revision (see C<PERL_REVISION> in F<patchlevel.h>).

Note: always C<5>.

=head2 version

The version (see C<PERL_VERSION> in F<patchlevel.h>).

=head2 subversion

The subversion (see C<PERL_SUBVERSION> in F<patchlevel.h>).

=head2 rc

The release candidate number, or C<undef>.

=head2 is_rc

A boolean if the version is a release candidate.

=head2 without_rc

A C<Porting::release> object representing the release,
with the RC marker removed (if any).

=head2 as_string

The full version number.

(This method is used for stringification.)

=head2 as_number

The full version number, as a zero-padded float, without the RC component.
(This is similar to C<$]>.)

(This method is used for numification.)

=head2 type

The release type.

One of C<BLEAD-POINT>, C<BLEAD-FINAL>, C<MAINT>, C<RC>.

=head2 previous

A C<Porting::release> object representing the previous release.

=head2 next

A C<Porting::release> object representing the next release.

=head2 base

A string representing the base version (C<revision.version>).

=head2 old_support

A string representing the oldest version ("previous stable") that still
has full support. This is supposed to match the "Version Support Status"
table in F<perlpolicy.pod>.

=cut
