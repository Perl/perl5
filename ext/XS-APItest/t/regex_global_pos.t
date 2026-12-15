#!perl

use v5.40;

use Test::More;
use Config ();

use XS::APItest;

# get
{
    my $sv = "hello";
    is(sv_regex_global_pos_get($sv), undef, 'pos_get before setting');

    $sv =~ m/.../gc;
    is(sv_regex_global_pos_get($sv), 3, 'pos_get after successful match');
}

# set
{
    my $sv = "hello";
    sv_regex_global_pos_set($sv, 2);
    is(pos($sv), 2, 'pos() after pos_set');

    $sv =~ m/(.)/gc;
    is($1, "l", 'regexp match after pos_set');
    is(pos($sv), 3, 'pos() updated after match');

    sv_regex_global_pos_set($sv, -1);
    is(pos($sv), 4, 'pos() after pos_set to -1');
    $sv =~ m/(.)/gc;
    is($1, "o", 'regexp match after pos_set to -1');

    sv_regex_global_pos_clear($sv);
    $sv =~ m/(.)/gc;
    is($1, "h", 'regexp match after pos clear');
}

# characters vs bytes
{
    use utf8;
    my $sv = "café here";

    # pos should be 5 characters even though it is 6 bytes
    $sv =~ m/ /gc;
    is(sv_regex_global_pos_get($sv), 5, 'pos_get returns count in chars');
    # can query position in bytes directly
    is(sv_regex_global_pos_get($sv, SV_POSBYTES), 6, 'pos_get with SV_POSBYTES returns count in bytes');

    pos($sv) = 0;
    sv_regex_global_pos_set($sv, 4);
    $sv =~ m/(.)/gc;
    is($1, " ", 'regexp match after pos_set in chars');

    pos($sv) = 0;
    sv_regex_global_pos_set($sv, 5, SV_POSBYTES);
    $sv =~ m/(.)/gc;
    is($1, " ", 'regexp match after pos_set in bytes');
}

# A character offset stored by pos() can be read back in bytes
{
    use utf8;
    my $sv = "café here";

    pos($sv) = 5;
    is(sv_regex_global_pos_get($sv), 5, 'pos_get after pos() assignment counts chars');
    is(sv_regex_global_pos_get($sv, SV_POSBYTES), 6,
        'pos_get with SV_POSBYTES converts a stored character offset');
}

# The caller's use bytes does not change the unit: flags of zero always
# mean characters
{
    use utf8;
    my $sv = "café here";

    $sv =~ m/ /gc;
    {
        use bytes;
        is(sv_regex_global_pos_get($sv, SV_POSBYTES), 6,
            'pos_get with SV_POSBYTES called under use bytes counts bytes');
        is(sv_regex_global_pos_get($sv), 5,
            '... and without flags still counts chars');
        sv_regex_global_pos_set($sv, 4);
    }
    is(pos($sv), 4, 'pos_set called under use bytes takes a char offset');

    {
        use bytes;
        pos($sv) = 6;
    }
    is(sv_regex_global_pos_get($sv), 5,
        'pos() under use bytes stores bytes, which pos_get converts');

    # Clipped to the length in characters, and counted back from it
    {
        use bytes;
        sv_regex_global_pos_set($sv, 100);
    }
    is(pos($sv), 9, 'pos_set under use bytes clips to the length in chars');
    {
        use bytes;
        sv_regex_global_pos_set($sv, -1);
    }
    is(pos($sv), 8, '... and counts a negative value back from it');
}

# A byte offset inside a character has no position in characters
{
    use utf8;
    my $sv = "café here";

    sv_regex_global_pos_set($sv, 4, SV_POSBYTES);
    is(sv_regex_global_pos_get($sv, SV_POSBYTES), 4,
        'pos_get in bytes gives a byte offset inside a character');
    is(sv_regex_global_pos_get($sv), undef,
        '... but fails in chars, where it has no position');
}

# These setters deliberately omit SvSETMAGIC.  The pre-write THINKFIRST
# path must invalidate borrowed captures before a setter replaces the PV.
# Read-only subjects prevent matching from making their buffers shareable.
for my $setter (0 .. 2) {
    no warnings 'regexp';
    my $subject = new_uncowable_string('prefoopost', 0);
    Internals::SvREADONLY($$subject, 1);
    ok(!SvCANCOW($$subject), 'read-only subject cannot use normal COW');
    $$subject =~ /(foo)/g or die 'borrowed match failed';
    is($1, 'foo', 'borrowed capture before XS write');
    Internals::SvREADONLY($$subject, 0);
    sv_set_deref($subject, 'prebarpost', $setter);

    # Read the captures here, where the regexp warning is disabled.
    # Passing $1 to is() would read it inside Test::Builder instead.
    my ($capture, $offset) = ($1, $-[1]);
    is($capture, undef, "XS setter $setter invalidates captures without set-magic");
    is($offset, undef, 'XS write invalidates offsets');
}

SKIP: {
    no warnings 'regexp';
    skip 'PERL_NO_COW', 12 if $Config::Config{ccflags} =~ /PERL_NO_COW/;
    for my $setter (0 .. 2) {
        my $subject = new_uncowable_string('prefoopost', 0);
        ok(!SvCANCOW($$subject), 'exact-size buffer starts without COW space');
        $$subject =~ /(foo)/g or die 'exact-size match failed';
        ok(SvIsCOW($$subject), 'matching makes the exact-size buffer shareable');
        sv_set_deref($subject, 'prebarpost', $setter);
        is($1, 'foo', "XS setter $setter preserves shared captures");
        is($-[1], 3, 'XS write preserves shared offsets');
    }
}

SKIP: {
    no warnings 'regexp';
    skip 'no ithreads', 3 unless $Config::Config{useithreads};
    require threads;
    my $subject = new_uncowable_string('prefoopost', 0);
    Internals::SvREADONLY($$subject, 1);
    $$subject =~ /(foo)/g or die 'borrowed match failed';
    is($1, 'foo', 'parent capture before clone');
    my $child = threads->create(sub { return defined($1) ? $1 : 'invalid' });
    is($child->join, 'invalid', 'child cannot read parent borrowed captures');
    is($1, 'foo', 'cloning does not invalidate parent captures');
}

done_testing;
