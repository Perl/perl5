BEGIN {
    unshift @INC, 't/lib';
}

BEGIN { print "1..2\n" }

use Filter::Simple::UnimportTest;

print $Filter::Simple::UnimportTest::import_calls == 1
    ? "ok 1\n" : "not ok 1\n";

no Filter::Simple::UnimportTest;

print $Filter::Simple::UnimportTest::unimport_calls == 1
    ? "ok 2\n" : "not ok 2\n";

