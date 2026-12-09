#!./perl

BEGIN {
    chdir 't' if -d 't';
    require './test.pl';
    set_up_inc('../lib');
}

use strict;
use warnings;
# Most cases below deliberately read invalidated captures.
no warnings 'regexp';
use Config;

sub make_noncow {
    # Break any existing COW sharing before making the buffer read-only.
    substr($_[0], 0, 1) = substr($_[0], 0, 1);
    Internals::SvREADONLY($_[0], 1);
}

for my $mode ('scalar /g', 'scalar /gp', 'qr /p', 'inline /p',
              'non-global', 'list /g', 'count /g') {
    my $s = 'foo' x 4;
    make_noncow($s);
    my $plain = qr/(foo)/;
    my $preserved = qr/(foo)/p;
    my $inline = qr/(?p)(foo)/;

    my (@matches, $count);
    my $matched = $mode eq 'scalar /g'  ? scalar($s =~ /$plain/g)
                : $mode eq 'scalar /gp' ? scalar($s =~ /$plain/gp)
                : $mode eq 'qr /p'      ? scalar($s =~ /$preserved/g)
                : $mode eq 'inline /p'  ? scalar($s =~ /$inline/g)
                : $mode eq 'non-global' ? scalar($s =~ /$plain/)
                : $mode eq 'list /g'    ? (@matches = $s =~ /$plain/g)
                : ($count = () = $s =~ /$plain/g);
    $matched or die 'match failed';

    if ($mode eq 'list /g') {
        is(join('', @matches), $s, 'list /g returns all captures');
    }
    elsif ($mode eq 'count /g') {
        is($count, 4, 'count /g returns the match count');
    }

    Internals::SvREADONLY($s, 0);
    substr($s, 0, length($s)) = 'bar' x 4;
    is($1, $mode eq 'scalar /g' ? undef : 'foo',
       "$mode capture after changing a non-COW subject");
}

SKIP: {
    skip 'PERL_NO_COW', 1 if $Config{ccflags} =~ /PERL_NO_COW/;
    my $s = 'foo' x 4;
    $s =~ /(foo)/g or die 'match failed';
    substr($s, 0, 3) = 'bar';
    is($1, 'foo', 'COW subjects preserve scalar /g captures');
}

{
    sub temporary_subject {
        my $s = 'foo' x 4;
        make_noncow($s);
        return $s;
    }
    temporary_subject() =~ /(foo)/g or die 'temporary match failed';
    my $overwrite = 'bar' x 1000;
    is($1, 'foo', 'temporary subjects preserve scalar /g captures');
}

{
    package StringifiedSubject;
    use overload '""' => sub { $_[0][0] }, fallback => 1;
}

{
    my $object = bless ['foo' x 4], 'StringifiedSubject';
    make_noncow($object->[0]);
    $object =~ /(foo)/g or die 'overloaded match failed';
    Internals::SvREADONLY($object->[0], 0);
    substr($object->[0], 0, 3) = 'bar';
    is($1, 'foo', 'overloaded subjects preserve scalar /g captures');
}

{
    my $re = qr/(foo)/;
    for my $preserve (0, 1, 0, 1, 0) {
        my $s = 'foo' x 4;
        make_noncow($s);
        ($preserve ? $s =~ /$re/gp : $s =~ /$re/g)
            or die 'reused pattern failed';
        Internals::SvREADONLY($s, 0);
        substr($s, 0, 3) = 'bar';
        is($1, $preserve ? 'foo' : undef,
           "reused pattern, preservation=$preserve");
    }
}

for my $cache (-1, 0, 1) {
    local ${^UTF8CACHE} = $cache;
    my $s = "\x{100}\x{100}foo";
    make_noncow($s);
    $s =~ /(foo)/g or die 'UTF-8 match failed';
    is($-[1], 2, "borrowed UTF-8 start, cache=$cache");
    is($+[1], 5, "borrowed UTF-8 end, cache=$cache");

    Internals::SvREADONLY($s, 0);
    substr($s, 0, 2) = 'abcd';
    is($-[1], undef, "changed borrowed UTF-8 start, cache=$cache");
    is($+[1], undef, "changed borrowed UTF-8 end, cache=$cache");
}

for my $operation (
    ['lvalue substr', sub { substr($_[0], 3, 3) = 'bar' }],
    ['four-argument substr', sub { substr($_[0], 3, 3, 'bar') }],
    ['assignment', sub { $_[0] = 'new subject' }],
    ['append', sub { $_[0] .= 'x' x 1000 }],
    ['chop', sub { chop $_[0] }],
    ['undef', sub { undef $_[0] }],
    ['UTF-8 upgrade', sub { utf8::upgrade($_[0]) }],
    ['UTF-8 encode', sub { utf8::encode($_[0]) }],
) {
    my ($name, $modify) = @$operation;
    my $s = 'prefoopost';
    make_noncow($s);
    $s =~ /(foo)/g or die 'borrowed match failed';
    is($1, 'foo', "$name: capture before modification");
    Internals::SvREADONLY($s, 0);
    $modify->($s);
    is($1, undef, "$name: capture invalidated");
    is($&, undef, "$name: whole match invalidated");
    is($`, undef, "$name: prematch invalidated");
    is($', undef, "$name: postmatch invalidated");
    is($-[1], undef, "$name: start invalidated");
    is($+[1], undef, "$name: end invalidated");
    is(length($1), undef, "$name: capture length invalidated");
}

{
    my $s = 'foofoo';
    make_noncow($s);
    $s =~ /(foo)/g or die 'borrowed match failed';
    {
        Internals::SvREADONLY($s, 0);
        substr($s, 0, 1) = 'f';
        make_noncow($s);
        $s =~ /(foo)/g or die 'fresh borrowed match failed';
        is($1, 'foo', 'a later match creates valid borrowed results');
    }
    is($1, undef, 'restoring an earlier match does not revive its token');
}

{
    my $re = qr/(foo)/;
    my $owner = \('foo' x 4);
    make_noncow($$owner);
    $$owner =~ /$re/g or die 'borrowed match failed';
    is($1, 'foo', 'capture valid while subject lives');
    undef $owner;
    is($1, undef, 'capture invalidated when subject is destroyed');
}

{
    my $s = "\x{100}foo";
    make_noncow($s);
    $s =~ /(foo)/g or die 'borrowed match failed';
    Internals::SvREADONLY($s, 0);
    ok(!utf8::downgrade($s, 1), 'downgrade fails');
    is($1, 'foo', 'failed downgrade preserves borrowed captures');
    utf8::upgrade($s);
    is($1, 'foo', 'no-op upgrade preserves borrowed captures');
}

for my $convert ('downgrade', 'decode') {
    my $s = "\N{U+00E9}foo";
    $convert eq 'downgrade' ? utf8::upgrade($s) : utf8::encode($s);
    make_noncow($s);
    $s =~ /(foo)/g or die 'borrowed match failed';
    Internals::SvREADONLY($s, 0);
    ok($convert eq 'downgrade' ? utf8::downgrade($s) : utf8::decode($s),
       "$convert succeeds");
    is($1, undef, "successful $convert invalidates borrowed captures");
}

{
    my $s = "\x{100}foo";
    make_noncow($s);
    use bytes;
    $s =~ /(foo)/g or die 'byte match failed';
    is($1, 'foo', 'byte match on a UTF-8 subject can borrow captures');
    is($-[1], length("\x{100}"), 'byte match uses byte offsets');
}

for my $wide_first (0, 1) {
    my $encoded = "\x{19f}";
    utf8::encode($encoded);
    my $byte = substr($encoded, -1);
    my $s = $wide_first ? "\x{19f}x" : $byte . 'x';
    my $other = $wide_first ? 'zz' : "\x{100}x";
    make_noncow($s);
    my $subject = \$s;
    my $retried = 0;
    my @captures;
  RETRY_ENCODING:
    $$subject =~ /\A([^\x{100}])(?:x|y)\z/g;
    push @captures, $1;
    goto RETRY_ENCODING if !$retried++ && ($subject = \$other);
    is($_, $wide_first ? "\x{19f}" : $byte,
       'failed attempt with another encoding preserves borrowed capture')
        for @captures;
}

{
    my $s = 'prefoopost';
    make_noncow($s);
    $s =~ /(?<word>foo)/g or die 'borrowed named match failed';
    pos($s) = 0;
    is($+{word}, 'foo', 'changing pos does not invalidate capture text');
    Internals::SvREADONLY($s, 0);
    substr($s, 3, 3) = 'bar';
    is($+{word}, undef, 'subject write invalidates named capture');
    is($-[0], undef, 'subject write invalidates whole-match start');
    is($+[0], undef, 'subject write invalidates whole-match end');
}

{
    use warnings 'regexp';
    my $diagnostic = qr/Cannot read a capture after its subject changed or became unavailable/;
    my @readers = (
        ['numbered capture', sub { my $value = $1 }],
        ['defined capture', sub { my $value = defined($1) }],
        ['capture length', sub { my $value = length($1) }],
        ['capture start', sub { my $value = $-[1] }],
        ['capture end', sub { my $value = $+[1] }],
        ['named capture', sub { my $value = $+{word} }],
        ['named capture list', sub { my $value = $-{word} }],
        ['whole match', sub { my $value = $& }],
        ['prematch', sub { my $value = $` }],
        ['postmatch', sub { my $value = $' }],
    );
    for my $reader (@readers) {
        my ($name, $read) = @$reader;
        my $s = 'prefoopost';
        make_noncow($s);
        $s =~ /(?<word>foo)/g or die 'borrowed match failed';
        warning_is($read, undef, "$name is readable before modification");
        Internals::SvREADONLY($s, 0);
        substr($s, 3, 3) = 'bar';
        for my $when ('after modification', 'on another read') {
            my @warnings = capture_warnings($read);
            ok(@warnings && !grep({ $_ !~ $diagnostic } @warnings),
               "$name warns $when");
        }
    }

    {
        my $s = 'foo' x 4;
        make_noncow($s);
        $s =~ /(?<word>foo)/g or die 'borrowed match failed';
        Internals::SvREADONLY($s, 0);
        substr($s, 0, 3) = 'bar';
        warning_is(sub { exists $+{word} or die 'capture disappeared' }, undef,
                   'capture existence does not read the invalidated text');
    }

    {
        my $owner = \('foo' x 4);
        make_noncow($$owner);
        $$owner =~ /(foo)/g or die 'borrowed match failed';
        undef $owner;
        warning_like(sub { my $value = $1 }, $diagnostic,
                     'capture read warns after subject destruction');
    }

    {
        no warnings 'regexp';
        my $s = 'foo' x 4;
        make_noncow($s);
        $s =~ /(foo)/g or die 'borrowed match failed';
        Internals::SvREADONLY($s, 0);
        substr($s, 0, 3) = 'bar';
        warning_is(sub { my $value = $1 }, undef,
                   'disabled regexp warnings allow a silent undef result');
    }

    {
        use warnings FATAL => 'regexp';
        my $s = 'foo' x 4;
        make_noncow($s);
        $s =~ /(foo)/g or die 'borrowed match failed';
        Internals::SvREADONLY($s, 0);
        substr($s, 0, 3) = 'bar';
        eval { my $value = $1 };
        like($@, $diagnostic, 'fatal regexp warnings reject invalid capture reads');
    }
}

done_testing();
