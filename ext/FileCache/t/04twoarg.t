#!./perl

use FileCache;

END { unlink('foo_2arg', 'foo_false') }

use Test::More;

{# Test 4: that 2 arg format works, and that we cycle on mode change
     cacheout '>', "foo_2arg";
     print foo_2arg "foo 4\n";
     cacheout '+>', "foo_2arg";
     print foo_2arg "foo 44\n";
     seek(foo_2arg, 0, 0);
     ok(<foo_2arg> eq "foo 44\n");
     close foo_2arg;
}

{# An invalid mode is rejected before the file that is open is closed
     local $TODO = "the check for an invalid mode matches every string";
     for my $mode ('bogus', 'x>y', '>>>', '<+', '<9x', '>&', '>&=', '<&') {
	 cacheout '>', "foo_2arg";
	 eval { cacheout $mode, "foo_2arg" };
	 like($@, qr/^Invalid mode for cacheout at \Q$0\E line/,
	      "mode '$mode' is rejected");
	 ok(defined fileno(foo_2arg), "... and the file stays open");
     }
     cacheout_close("foo_2arg");
}

{# open() takes these for STDIN and STDOUT, and ignores the file name
     local $TODO = "the check for an invalid mode matches every string";
     for my $mode ('<-', '>-') {
	 eval { cacheout $mode, "foo_2arg" };
	 like($@, qr/^Invalid mode for cacheout/, "mode '$mode' is rejected");
	 cacheout_close("foo_2arg");
     }
}

{# A mode that is false but defined is invalid, as it is for open()
     local $TODO = "a false mode is taken as the default";
     for my $mode ('', '0') {
	 open my $fh, '>', "foo_false" or die "Can't create foo_false: $!";
	 print $fh "data\n";
	 close $fh;
	 local $FileCache::saw{foo_false};
	 cacheout '<', "foo_false";
	 eval { cacheout $mode, "foo_false" };
	 like($@, qr/^Invalid mode for cacheout/, "mode '$mode' is rejected");
	 ok(-s "foo_false", "... and the file is not truncated");
	 cacheout_close("foo_false");
     }
}

{# An undefined mode means the default
     for my $n (1, 2) {
	 is(eval { cacheout undef, "foo_2arg" }, "foo_2arg",
	    "an undefined mode is accepted");
	 print foo_2arg "undef $n\n";
	 cacheout_close("foo_2arg");
     }
     cacheout '<', "foo_2arg";
     is(join('', <foo_2arg>), "undef 1\nundef 2\n",
	"... and opens the file for writing, then for appending");
     cacheout_close("foo_2arg");
}

{# The supported file modes are accepted, also with a layer.
 # The colon before the first layer is optional.
     my @modes = ('>', '>>', '+>', '+>>', '<', '+<', ' > ',
		  '<:raw', '> :utf8', '>utf8', '< crlf', '+<raw:utf8');
     push @modes, '<:encoding(UTF-8)', '<encoding(UTF-8)'
	 if eval { require PerlIO::encoding };
     for my $mode (@modes) {
	 is(eval { cacheout $mode, "foo_2arg" }, "foo_2arg",
	    "mode '$mode' is accepted");
	 cacheout_close("foo_2arg");
     }
}

SKIP: {# The pipe modes are accepted, also with a layer
     skip("VMS too picky about line endings for record-oriented pipes", 12)
	 if $^O eq 'VMS';

     my $reader = qq{"$^X" -e "print 44"};
     for my $mode ('-|', '-|:utf8', '-|utf8') {
	 my $fh = eval { cacheout $mode, $reader };
	 is($fh, $reader, "mode '$mode' is accepted");
	 is($fh && <$fh>, "44", "... and reads from the command");
	 cacheout_close($reader);
     }

     my $writer = qq{"$^X" -e "exit(<STDIN> != 44)"};
     for my $mode ('|-', '|-:utf8', '|-utf8') {
	 my $fh = eval { cacheout $mode, $writer };
	 is($fh, $writer, "mode '$mode' is accepted");
	 print $fh "44\n" if $fh;
	 cacheout_close($writer);
	 is($?, 0, "... and writes to the command");
     }
}

done_testing();
