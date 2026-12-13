#!./perl

BEGIN {
    require Config;
    if (($Config::Config{'extensions'} !~ /\bre\b/) ){
        print "1..0 # Skip -- Perl configured without re module\n";
        exit 0;
    }
}

use strict;

# must use a BEGIN or the prototypes wont be respected meaning
# tests could pass that shouldn't.
BEGIN { require "../../t/test.pl"; }

my $out = runperl(progfile => "t/intflags.pl", stderr => 1 );
like($out,qr/-OK-\n/, "intflags.pl ran to completion");

my %seen;
foreach my $line (split /\n/, $out) {
    $line=~s/^r->intflags:\s+// or next;
    length($_) and $seen{$_}++ for split /\s+/, $line;
}

# Ensure that all PREGf_* flags are covered by at least one pattern in
# t/intflags.pl. Reading from regnodes.h provides detection of flags
# added in the future should t/intflags.pl not get updated.
open my $regnodes_h, '<', '../../regnodes.h'
        or die "Can't open regnodes.h: $!\n";
my $content;
{
    local $/;
    $content = <$regnodes_h>;
}
close $regnodes_h;
my %PREGf;
$PREGf{$1}++ while ($content =~ /PREGf_([A-Za-z_]+)/g);

my @missing = grep { !exists $seen{$_} } keys %PREGf;
my @unknown = grep { !exists $PREGf{$_} } keys %seen;
is((join ',', sort @missing), "", "every PREGf_* flag gets produced by t/intflags.pl");
is((join ',', sort @unknown), "", "t/intflags.pl emitted PREGf_* flags all exist in regnodes.h");
done_testing;
