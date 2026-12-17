package Filter::Simple::UnimportTest;

use Filter::Simple;

our $import_calls   = 0;
our $unimport_calls = 0;

sub import   { $import_calls++ }
sub unimport { $unimport_calls++ }

FILTER { s/REPRO_TOKEN/OK/g };

1;

