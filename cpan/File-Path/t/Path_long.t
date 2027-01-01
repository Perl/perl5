use strict;
use Test::More;
use File::Path qw(make_path remove_tree);
use File::Spec::Functions;
use POSIX qw();

my $tmp_base = catdir(
    curdir(),
    sprintf( 'test-%x-%x-%x', time, $$, rand(99999) ),
);

# far longer than PATH_MAX, in many short components
my $long = join '/', $tmp_base, ('a') x 3000;
$! = 0;
-d $long;
plan skip_all => 'over-long paths do not fail with ENAMETOOLONG here'
    unless $!{ENAMETOOLONG};
my $expected_msg = "$!";
# Above means all tests are skipped on MSWin32.

make_path($tmp_base);
make_path( $long, { error => \my $err } );
is( scalar @{$err}, 1, 'one error for an over-long path' );
ok( !-e catdir( $tmp_base, 'a' ), 'nothing created for an over-long path' );
undef $err;

remove_tree($tmp_base);

#SKIP: {
#    skip "Not Linux", 6 unless $^O eq 'linux';

    # Modification of one-liner provided by submitter

    my $tmp_base = catdir(
        curdir(),
        sprintf( 'test-%x-%x-%x', time, $$, rand(99999) ),
    );

    make_path($tmp_base);
    my $long = join '/', $tmp_base, ('a') x 32000;

    my $path_max = POSIX::pathconf( ".", &POSIX::_PC_PATH_MAX ) || 'undefined';
    note("PC_PATH_MAX on this filesystem is: $path_max");

    make_path( $long, { error => \my $err } );

    # $err is a reference to an array of hash references
    # The array contains only one element: a reference to a hash
    # whose key should be '$long' and whose value should match the OS
    # ENAMETOOLONG message (e.g. 'File name too long' on glibc,
    # 'Filename too long' on musl).

    is( scalar @{$err}, 1, 'Recorded one error for an over-long path');
    my $error_ref = $err->[0];
    is(ref $error_ref, 'HASH', 'That one error is a hash reference');
    my @keys = keys %{$error_ref};
    is($keys[0], $long, "Got expected key");
    is($error_ref->{$keys[0]}, $expected_msg, "Got expected error message");

    ok( !-e catdir( $tmp_base, 'a' ), 'nothing created for an over-long path' );

    # TODO: Figure out how to test appropriate growth in memory usage.
    #     my ($hwm) = `grep VmHWM /proc/$$/status 2>/dev/null` =~ /(\d+)/;
    #     my $msg = sprintf "%s peak RSS %d MiB, %.0f s CPU\n", $@
    #         ? "croaked,"
    #         : "ok,", $hwm/1024, (times)[0];
    #     like( $msg,
    #         qr/^ok,\speak\sRSS/,
    #         "peak RSS ok"
    #     );

    undef $err;
    remove_tree($tmp_base);
#}

done_testing();
