#!perl

use v5.26;
use warnings;
use autodie;
use Getopt::Long;
use Encode qw(decode_utf8);
use POSIX qw(ceil);
use Text::Wrap;
use Time::Piece;
use Time::Seconds;
use CPAN::Meta::YAML qw( LoadFile );
use List::Util qw( uniq );
use version;
use experimental 'signatures';

use lib './';
use Porting::release;

binmode STDOUT, ':encoding(UTF-8)';
binmode STDERR, ':encoding(UTF-8)';

$Text::Wrap::columns = 77;
my $Usage = "Usage: perl Porting/acknowledgements.pl [ --email ] --version 5.X.Y-RC#\n";

GetOptions(
    'version=s' => \my $version,
    'email'     => \my $no_pod,
) or die $Usage;

die $Usage unless defined $version;

# compute version variables
my $rel = Porting::release->new($version);
my ( $base_version, $cycle_target );
if ( $rel->type eq 'BLEAD-POINT' ) {
    $base_version = $rel->base . '.0';
    $cycle_target =
      Porting::release->new( join '.', $rel->revision, $rel->version + 1, 0 )
      ->base;
}
else {
    $base_version =
      Porting::release->new( join '.', $rel->revision, $rel->version - 1, 0 )
      ->as_string;
    $cycle_target = $rel->base;
}
$version = $rel->without_rc;
my $previous_version = $rel->previous;
my $start_tag        = "v$previous_version";

# development statistics
my $development_time = development_time($start_tag);

my ( $changes, $files, $code_changes, $code_files ) = changes_files($start_tag);
my $formatted_changes = commify( round($changes) );
my $formatted_files   = commify( round($files) );
my $formatted_code_changes = commify( round($code_changes) );
my $formatted_code_files   = commify( round($code_files) );

my $authors = authors($start_tag);
my $nauthors = $authors =~ tr/,/,/;
$nauthors++;
my $authors_file = $no_pod ? 'AUTHORS' : 'F<AUTHORS>';

# the acknowledgements
my $text
    = "Perl $version represents approximately $development_time of development
since Perl $previous_version and contains approximately $formatted_changes
lines of changes across $formatted_files files from $nauthors authors.

Excluding auto-generated files, documentation and release tools, there
were approximately $formatted_code_changes lines of changes to
$formatted_code_files .pm, .t, .c and .h files.

Perl continues to flourish into its fourth decade thanks to a vibrant
community of users and developers. The following people are known to
have contributed the improvements that became Perl $version:

$authors
The list above is almost certainly incomplete as it is automatically
generated from version control history. In particular, it does not
include the names of the (very much appreciated) contributors who
reported issues to the Perl bug tracker.";

my $wrapped = fill( '', '', $text );
print "$wrapped\n\n";

# acknowledge the sponsors for the Perl Development Fund, if any
if ( my @sponsors = sponsors( $base_version, $version->as_string ) ) {
    my $sponsors = join ",\n",
      map $no_pod
      ? "$_->{name} <$_->{url}>"
      : "L<$_->{name}|$_->{url}>",
      @sponsors;
    my $pcdf_link = '<https://perlfoundation.org/perl-core-development-fund.html>';
    $pcdf_link = "L$pcdf_link" unless $no_pod;
    $text =
"The Perl Core Development Fund, managed by the Perl and Raku Foundation,
financially supports the work of several core developers.
$pcdf_link

During the development cycle leading up to Perl $cycle_target, the following
organizations each contributed the equivalent of one or more months of
full-time core developer work to the Perl Core Development Fund:

<SPONSORS>.

We would like to thank them here for their support to the continued
development of Perl.";

    my $wrapped = fill( '', '', $text );
    $wrapped =~ s/<SPONSORS>/$sponsors/;
    print "$wrapped\n\n";
}

# the rest of the acknowledgements
$text =
"Many of the changes included in this version originated in the CPAN
modules included in Perl's core. We're grateful to the entire CPAN
community for helping Perl to flourish.

For a more complete list of all of Perl's historical contributors,
please see the $authors_file file in the Perl source distribution.";

$wrapped = fill( '', '', $text );
print "$wrapped\n";

# returns the development time since the previous version in weeks
# or months
sub development_time ( $since ) {
    my $first_timestamp = qx(git log -1 --pretty=format:%ct --summary $since);
    my $last_timestamp  = qx(git log -1 --pretty=format:%ct --summary HEAD);

    die "Missing first timestamp" unless $first_timestamp;
    die "Missing last timestamp" unless $last_timestamp;

    my $seconds = localtime($last_timestamp) - localtime($first_timestamp);
    my $weeks   = _round( $seconds / ONE_WEEK );
    my $months  = _round( $seconds / ONE_MONTH );

    my $development_time;
    if ( $months < 2 ) {
        return "$weeks @{[$weeks == 1 ? q(week) : q(weeks)]}";
    } else {
        return "$months months";
    }
}

sub _round {
    my $val = shift;

    my $int = int $val;
    my $remainder = $val - $int;

    return $remainder >= 0.5 ? $int + 1 : $int;
}

# returns the number of changed lines and files since the previous
# version
sub changes_files ( $since ) {
    my $output = qx(git diff --shortstat $since..HEAD);
    my $q = ($^O =~ /^(?:MSWin32|VMS)$/io) ? '"' : "'";
    my @filenames = qx(git diff --numstat $since..HEAD | $^X -anle ${q}next if m{^dist/Module-CoreList} or not /\\.(?:pm|c|h|t)\\z/; print \$F[2]$q);
    chomp @filenames;
    my $output_code_changed = qx# git diff --shortstat $since..HEAD -- @filenames #;

    return ( _changes_from_cmd ( $output ),
             _changes_from_cmd ( $output_code_changed ) );
}

sub _changes_from_cmd {
    my $output = shift || die "No git diff command output";

    # 585 files changed, 156329 insertions(+), 53586 deletions(-)
    my ( $files, $insertions, $deletions )
        = $output
        =~ /(\d+) files changed, (\d+) insertions\(\+\), (\d+) deletions\(-\)/;
    my $changes = $insertions + $deletions;
    return ( $changes, $files );
}

# rounds an integer to two significant figures
sub round {
    my $int     = shift;
    my $length  = length($int);
    my $divisor = 10**( $length - 2 );
    return ceil( $int / $divisor ) * $divisor;
}

# adds commas to a number at thousands, millions
sub commify {
    local $_ = shift;
    1 while s/^([-+]?\d+)(\d{3})/$1,$2/;
    return $_;
}

# returns a list of the authors
sub authors ( $since ) {
    return decode_utf8
        qx($^X Porting/updateAUTHORS.pl --who $since..HEAD);
}

sub sponsors ($from, $until) {
    $from  = version::->parse($from);
    $until = version::->parse($until);

    # pick sponsors for the versions concerned
    my $sponsors = LoadFile('Porting/sponsors.yaml');
    my @acknowledged_sponsors;
    for my $sponsor (@$sponsors) {
        for my $when ( map version::->parse($_), $sponsor->{when}->@* ) {
            push @acknowledged_sponsors, $sponsor
              if $from <= $when && $when <= $until;
        }
    }

    return uniq sort { lc $a->{name} cmp lc $b->{name} } @acknowledged_sponsors;
}

__END__

=head1 NAME

Porting/acknowledgements.pl - Generate perldelta acknowledgements text

=head1 SYNOPSIS

  perl Porting/acknowledgements.pl [ --email ] --version <version>

=head1 DESCRIPTION

This generates the text which goes in the Acknowledgements section in
a perldelta. You pass in the release version and it computes the previous
version, fetches information from the repository and outputs the
text.

Typical use:

=over 4

=item Release Candidate (RC)

  perl Porting/acknowledgements.pl --version v5.46.0-RC1

=item Stable/Maint release (MAINT)

For example, version 5.42.2:

  perl Porting/acknowledgements.pl --version v5.42.2

=item Blead point release (BLEAD-POINT)

For example, version 5.43.9:

  perl Porting/acknowledgements.pl --version v5.43.9

For the first BLEAD-POINT in the new cycle, for example 5.45.0:

  perl Porting/acknowledgements.pl --version v5.45.0

=item Blead final release (BLEAD-FINAL)

For example, for version 5.46.0:

  perl Porting/acknowledgements.pl --version v5.46.0

=back

Commits are processed between the C<version> argument and its computed
predecessor.

Use the C<--email> option to strip the POD markers from the output.

=cut
