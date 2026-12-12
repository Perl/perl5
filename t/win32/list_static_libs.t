#!./perl

# Tests win32/list_static_libs.pl, which gives the list of libraries that
# ALL_STATIC builds link, and with -o writes it to a file when the list or
# one of the extension libraries has changed.

BEGIN {
    chdir 't' if -d 't';
    @INC = '../lib';
    require "./test.pl";
}

use strict;
use warnings;
use Cwd qw( getcwd abs_path );
use File::Basename qw(dirname);
use File::Path qw( make_path rmtree );
use File::Spec;

run();

sub run {
    my $proj_root = abs_path "..";
    my $tempdir = File::Spec->rel2abs(tempfile);
    my $cwd = getcwd;
    mkdir $tempdir or die "Can't create $tempdir: $!";

    # Give list_static_libs.pl a fixed set of extensions with a stub
    # Config.pm, because it takes them from %Config.
    write_file( "$tempdir/fakelib/Config.pm", <<'EOF' );
package Config;
our %Config = ( static_ext => "Foo Bar/Baz", _a => ".a" );
sub import { no strict "refs"; *{caller() . "::Config"} = \%Config }
1;
EOF
    write_file( "$tempdir/lib/auto/Foo/extralibs.ld",
        'C:\gcc\lib\libadvapi32.a C:\gcc\lib\libwinhttp.a' . "\n" );
    write_file( "$tempdir/lib/auto/Bar/Baz/extralibs.ld",
        'C:\gcc\lib\libadvapi32.a' . "\n" );
    make_path "$tempdir/win32";
    # Find the perl before the chdir, because which_perl() loads
    # Config_heavy.pl through the relative ../lib in @INC.
    which_perl;

    chdir "$tempdir/win32" or die "Can't chdir to $tempdir/win32: $!";

    {
        local $::TODO = "system libraries go through the lib/auto map";
        is list_static_libs( $proj_root, $tempdir ),
            '..\lib\auto\Foo\Foo.a ..\lib\auto\Bar\Baz\Baz.a'
            . ' C:\gcc\lib\libadvapi32.a C:\gcc\lib\libwinhttp.a',
            "system libraries come after the extensions, as they are";
    }

    my @ext_libs = ( "../lib/auto/Foo/Foo.a", "../lib/auto/Bar/Baz/Baz.a" );
    write_file( $_, "" ) for @ext_libs;
    list_static_libs( $proj_root, $tempdir, "-o", "Extensions_static" );
    like list_static_libs( $proj_root, $tempdir, "-o", "Extensions_static" ),
        qr/No changes/, "an unchanged list isn't written again";

    # Move Foo.a's timestamp into the future, so that it is newer than
    # Extensions_static without a sleep.
    my $later = time + 1000;
    utime $later, $later, $ext_libs[0];
    {
        local $::TODO = "\@libnames is a single joined string";
        is list_static_libs( $proj_root, $tempdir, "-o", "Extensions_static" ), "",
            "a newer extension library makes it write the list again";
    }

    chdir $cwd or die "Can't chdir back to $cwd: $!";
    rmtree $tempdir;
    done_testing;
    return;
}

sub write_file {
    my ( $file, $content ) = @_;
    make_path dirname $file;
    open my $fh, ">", $file or die "Can't create $file: $!";
    print $fh $content;
    close $fh or die "Can't close $file: $!";
    return;
}

sub list_static_libs {
    my ( $proj_root, $tempdir, @args ) = @_;
    return runperl nolib => 1, stderr => 1,
        switches => [ "-I$tempdir/fakelib", "-I$proj_root/lib" ],
        progfile => "$proj_root/win32/list_static_libs.pl", args => \@args;
}
