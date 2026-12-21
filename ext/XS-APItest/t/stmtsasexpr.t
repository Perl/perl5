use warnings;
use strict;

use Test::More;

BEGIN { $^H |= 0x20000; }

my $t;

$t = "";
eval q{
	use XS::APItest qw(stmtsasexpr);
	$t .= "a";
	$t .= "b" . stmtsasexpr { "c"; } . "d";
	$t .= "e";
};
is $@, "";
is $t, "abcde";

$t = "";
eval q{
	use XS::APItest qw(stmtsasexpr);
	no warnings "void";
	$t .= "a";
	$t .= "b" . stmtsasexpr { "z"; "c"; } . "d";
	$t .= "e";
};
is $@, "";
is $t, "abcde";

$t = "";
eval q{
	use XS::APItest qw(stmtsasexpr);
	$t .= "a";
	$t .= "b" . stmtsasexpr { if($t eq "a") { "c"; } else { "d"; } } . "e";
	$t .= "f";
};
is $@, "";
is $t, "abcef";

$t = "";
eval q{
	use XS::APItest qw(stmtsasexpr);
	$t .= "a";
	$t .= "b" . stmtsasexpr { if($t eq "z") { "c"; } else { "d"; } } . "e";
	$t .= "f";
};
is $@, "";
is $t, "abdef";

$t = "";
eval q{
	use XS::APItest qw(stmtsasexpr);
	no warnings "void";
	$t .= "a";
	$t .= "b" . stmtsasexpr { { "z"; "c"; } } . "d";
	$t .= "e";
};
is $@, "";
is $t, "abcde";

ok(!eval q{
        use XS::APItest qw(stmtsasexpr);
        $t .= stmtsasexpr { $unknown_variable = 123; };
        1;
        }, 'stmtsasexpr fails to compile with strict failure');
like($@, qr/^Global symbol "\$unknown_variable" requires explicit package name /,
    'exception from stmtsasexpr');

done_testing;
