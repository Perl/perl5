# wait_children.pl: an auxiliary script called from t/win32/wait.t
#
# Starts children until perl refuses, then releases them and prints how many
# started, the error of the refused start, and what wait() returned, as
# "name=value" lines. $ARGV[0] is the kind of child: "spawn" for
# system(1, ...), "fork" for pseudo-processes. The children wait until the
# file named in $ARGV[1] exists, so that all of them still run when wait() is
# called. They give up after 20 seconds in case this script dies before
# releasing them, because runperl() in wait.t waits for them too, as they
# inherit its output pipe, and wait.t should end before its watchdog does.

use strict;
use warnings;

my ($kind, $release) = @ARGV;
die "usage: wait_children.pl spawn|fork RELEASE_FILE\n"
    unless defined $release and $kind =~ /\A(?:spawn|fork)\z/;
my %children;
my $error = "none";
while (keys %children < 70) {
    my $pid = start_child($kind, $release);
    if (!$pid or $pid == -1) {
        $error = $!{EAGAIN} ? "EAGAIN" : ($! + 0) . " $!";
        last;
    }
    $children{$pid} = 1;
}
open my $fh, ">", $release or die "Can't create $release: $!";
close $fh;
my $pid = wait;
print "started=", scalar keys %children, "\n", "error=$error\n",
    "wait=", exists $children{$pid} ? "child" : "$pid $!", "\n";
delete $children{$pid};
waitpid $_, 0 for keys %children;

sub start_child {
    my ($kind, $release) = @_;
    return system 1, $^X, "-e", 'select undef, undef, undef, 0.1 until -e $ARGV[0] or time - $^T > 20', $release
        if $kind eq "spawn";
    my $pid = fork;
    return $pid if !defined $pid or $pid;
    select undef, undef, undef, 0.1 until -e $release or time - $^T > 20;
    exit 0;
}
