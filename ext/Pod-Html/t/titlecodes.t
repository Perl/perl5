BEGIN {
    use File::Spec::Functions ':ALL';
    @INC = map { rel2abs($_) }
             (qw| ./lib ./t/lib ../../lib |);
}

use strict;
use warnings;
use Test::More;
use Testing qw( setup_testing_dir xconvert );
use Cwd;

my $debug = 0;
my $startdir = cwd();
END { chdir($startdir) or die("Cannot change back to $startdir: $!"); }
my ($expect_raw, $args);
{ local $/; $expect_raw = <DATA> . "\n\n"; }

my $tdir = setup_testing_dir( {
    debug       => $debug,
} );

$args = {
    podstub => "titlecodes",
    description => "title from a NAME with formatting codes",
    expect => $expect_raw,
    debug => $debug,
};

xconvert($args);

done_testing;

__DATA__
<?xml version="1.0" ?>
<!DOCTYPE html PUBLIC "-//W3C//DTD XHTML 1.0 Strict//EN" "http://www.w3.org/TR/xhtml1/DTD/xhtml1-strict.dtd">
<html xmlns="http://www.w3.org/1999/xhtml">
<head>
<title>Title::Codes - test a NAME with codes &amp; escapes</title>
<meta http-equiv="content-type" content="text/html; charset=utf-8" />
<link rev="made" href="mailto:[PERLADMIN]" />
</head>

<body>



<ul id="index">
  <li><a href="#NAME">NAME</a></li>
  <li><a href="#DESCRIPTION">DESCRIPTION</a></li>
</ul>

<h1 id="NAME">NAME</h1>

<p><code>Title::Codes</code> - test a <a href="#DESCRIPTION"><b>NAME</b></a> with codes &amp; escapes</p>

<h1 id="DESCRIPTION">DESCRIPTION</h1>

<p>The title is the plain text of the NAME paragraph.</p>


</body>

</html>
