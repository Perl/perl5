use warnings;
use strict;

use Test::More;

BEGIN { $^H |= 0x20000; }

my $t;

$t = "";
eval q{
	use XS::APItest qw(stmtasexpr);
	$t .= "a";
	$t .= "b" . stmtasexpr "c"; . "d";
	$t .= "e";
};
is $@, "";
is $t, "abcde";

$t = "";
eval q{
	use XS::APItest qw(stmtasexpr);
	$t .= "a";
	$t .= "b" . stmtasexpr if($t eq "a") { "c"; } else { "d"; } . "e";
	$t .= "f";
};
is $@, "";
is $t, "abcef";

$t = "";
eval q{
	use XS::APItest qw(stmtasexpr);
	$t .= "a";
	$t .= "b" . stmtasexpr if($t eq "z") { "c"; } else { "d"; } . "e";
	$t .= "f";
};
is $@, "";
is $t, "abdef";

$t = "";
eval q{
	use XS::APItest qw(stmtasexpr);
	no warnings "void";
	$t .= "a";
	$t .= "b" . stmtasexpr { "z"; "c"; } . "d";
	$t .= "e";
};
is $@, "";
is $t, "abcde";

$t = "";
eval q{
	use XS::APItest qw(stmtasexpr);
	$t .= "a";
	$t .= "b" . stmtasexpr x: "c"; . "d";
	$t .= "e";
};
isnt $@, "";
is $t, "";

ok(!eval q{
        use XS::APItest qw(stmtasexpr);
        $t .= stmtasexpr $unknown_variable = 123;
        1;
        }, 'stmtasexpr fails to compile with strict failure');
like($@, qr/^Global symbol "\$unknown_variable" requires explicit package name /,
    'exception from stmtasexpr');

done_testing;
