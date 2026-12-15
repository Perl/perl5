#!./perl

BEGIN {
    chdir 't' if -d 't';
    require './test.pl';
    set_up_inc('../lib');
}

# This is purposefully simple - hence the O(n) linear searches.
package TestIterators {
    sub TIEHASH {
        bless [], $_[0];
    }

    sub STORE {
        my ($self, $key, $value) = @_;
        push @{$self->[0]}, $key;
        push @{$self->[1]}, $value;
        return $value;
    }

    sub FETCH {
        my ($self, $key) = @_;
        my $i = 0;
        while ($i < @{$self->[0]}) {
            return $self->[1][$i]
                if $self->[0][$i] eq $key;
            ++$i;
        }
        die "$key not found in FETCH";
    }

    sub FIRSTKEY {
        my $self = shift;
        $self->[0][0];
    }

    # As best I can tell, none of our other tie tests actually use the first
    # parameter to nextkey. It's actually (a copy of) the previously returned
    # key. We're not *so* thorough here as to actually hide some state and
    # cross-check that, but the longhand tests below should effectively validate
    # it.
    sub NEXTKEY {
        my ($self, $key) = @_;
        my $i = 0;
        while ($i < @{$self->[0]}) {
            return $self->[0][$i + 1]
                if $self->[0][$i] eq $key;
            ++$i;
        }
        die "$key not found in NEXTKEY";
    }
};

{
    my %h;
    tie %h, 'TestIterators';

    $h{beer} = "foamy";
    $h{perl} = "rules";

    is($h{beer}, "foamy", "found first key");
    is($h{perl}, "rules", "found second key");
    is(eval {
        my $k = $h{decaf};
        1;
    }, undef, "missing key was not found");
    like($@, qr/\Adecaf not found in FETCH/, "with the correct error");

    is(each %h, 'beer', "first iterator");
    is(each %h, 'perl', "second iterator");
    is(each %h, undef, "third iterator is undef");
}

{
    require Tie::Hash;

    my %h = (
        lolcat => "OH HAI!",
        lolrus => "I HAS A BUCKET",
    );

    my @want = sort keys %h;

    my @have;
    while (1) {
        my $k = each %h;
        last
            unless defined $k;
        push @have, $k;
    }
    @have = sort @have;

    # This is a sanity test:
    is("@have", "@want", "get all keys from a loop");

    @have = ();
    keys %h;

    my $k1 = each %h;

    ok(defined $k1, "Got a key");

    # no tie/untie here

    while(1) {
        my $k = each %h;
        last
            unless defined $k;
        push @have, $k;
    }

    # As are these:
    is(scalar @have, 1, "just 1 key from the loop this time");
    isnt($k1, $have[0], "two different keys");

    @have = sort @have, $k1;
    is("@have", "@want", "get all keys just once");

    # And this is the real test.
    #
    # Previously pp_tie would mangle the hash iterator state - it would reset
    # EITER but not RITER, meaning that if the iterator happened to be partway
    # down a chain of entries, the rest of that chain would be skipped, but if
    # the iterator's next position was the start of a (new) chain, nothing would
    # be skipped.
    # We don't have space to store the complete older iterator state (and really
    # nothing should be relying on it), so it seems better to correctly reset
    # the iterator (every time), than leave it in a mess just occasionally.

    @have = ();
    keys %h;

    my $k1 = each %h;

    ok(defined $k1, "Got a key");

    tie %h, 'Tie::StdHash';
    untie %h;

    while(1) {
        my $k = each %h;
        last
            unless defined $k;
        push @have, $k;
    }

    @have = sort @have;
    is(scalar @have, 2, "2 keys from the loop this time");
    is("@have", "@want", "tie/untie resets the hash iterator");
}

{
    require Tie::Hash;
    my $count;

    package Tie::Count {
        use parent -norequire, 'Tie::StdHash';
        sub FETCH {
            ++$count;
            return $_[0]->SUPER::FETCH($_[1]);
        }
    }

    $count = 0;
    my %tied;
    tie %tied, "Tie::Count";
    %tied = qw(perl rules beer foamy);
    my @a = %tied;
    if ($a[0] eq 'beer') {
        is("@a", "beer foamy perl rules", "tied hash in list context");
    } else {
        is("@a", "perl rules beer foamy", "tied hash in list context");
    }
    is($count, 2, "two FETCHes for tied hash in list context");

    $count = 0;

    @a = keys %tied;
    @a = sort @a;
    is("@a", "beer perl", "tied hash keys in list context");
    is($count, 0, "no FETCHes for tied hash keys in list context");

    $count = 0;
    @a = values %tied;
    @a = sort @a;

    is("@a", "foamy rules", "tied hash values in list context");
    is($count, 2, "two FETCHes for tied hash values in list context");
}

# GH #13679: a REGEXP value passes through a tied hash element.  The
# element is a PVLV which carries the regexp body to STORE and back from
# FETCH, and the regexp checks must treat it as a REGEXP.
{
    package RegexpStore {
        our ($reftype, $fetches);

        sub TIEHASH { bless {}, $_[0] }
        sub FETCH   { $fetches++; $_[0]{$_[1]} }

        # Inspect the value before saving it, as a validating STORE would.
        sub STORE {
            $reftype = ref \$_[2];
            $_[0]{$_[1]} = $_[2];
        }
    }

    require Tie::Hash;
    require Tie::Array;

    my $qr = qr/foo/;
    our $count = 0;
    my $code_qr = qr/(?{ $count++ })a/;

    my %plain;
    $plain{x} = $$qr;
    is(ref \$plain{x}, "REGEXP", "plain hash element holds a REGEXP");

    tie my %h, 'Tie::StdHash';
    $h{x} = $$qr;
    is(ref \tied(%h)->{x}, "REGEXP", "STORE saves a REGEXP");

    my $copy = $h{x};
    is(ref \$copy, "REGEXP", "a copy of the fetched value is a REGEXP");
    is("$h{x}", "$qr", "fetched value stringifies like the qr//");
    ok("xfooy" =~ $h{x}, "fetched value matches");

    # Only tied elements report REGEXP.  Other lvalues stay LVALUE.
    my $str = "abc";
    is(ref \substr($str, 0, 1), "LVALUE", "substr lvalue reports LVALUE");
    my $lv = \substr($str, 0, 1);
    $$lv = $$qr;
    is(ref $lv, "LVALUE", "substr lvalue assigned a regexp reports LVALUE");
    like("$lv", qr/^LVALUE\(0x[0-9a-f]+\)\z/,
         "reference to that substr lvalue stringifies as LVALUE");
    ok("xfoo" !~ /^x$lv\z/,
       "reference to that substr lvalue does not interpolate as a regexp");
    ok(!re::is_regexp($lv), "re::is_regexp rejects that substr lvalue");

    tie my %checked, 'RegexpStore';
    $checked{x} = $$qr;
    is(ref \tied(%checked)->{x}, "REGEXP",
       "a value checked in STORE is saved as a REGEXP");

    tie my %code, 'Tie::StdHash';
    $code{x} = $$code_qr;

    tie my @a, 'Tie::StdArray';
    $a[0] = $$qr;

    # regexp_pattern copies the regexp it is given in scalar context, so a
    # regexp returned in place of the element would FETCH a second time.
    $RegexpStore::fetches = 0;
    my $pattern = re::regexp_pattern($checked{x});
    is($RegexpStore::fetches, 1,
       "scalar regexp_pattern fetches the element once");

    is($RegexpStore::reftype, "REGEXP", "ref in STORE reports REGEXP");

    ok(re::is_regexp($h{x}), "fetched element is a REGEXP");
    is(join("/", re::regexp_pattern($h{x})), "foo/",
       "regexp_pattern sees the fetched element");

    is($pattern, "$qr", "scalar regexp_pattern sees the fetched element");

    my $ref = \$h{x};
    my $fetched = $$ref;
    is(ref $ref, "REGEXP", "ref to a fetched element reports REGEXP");

    ok(re::is_regexp($a[0]), "fetched array element is a REGEXP");

    my $aref = \$a[0];
    $fetched = $$aref;
    is(ref $aref, "REGEXP", "ref to a fetched array element reports REGEXP");

    $count = 0;
    ok(eval { "a" =~ $code{x} },
       "element with a code block matches as a compiled regexp")
        or diag($@);
    is($count, 1, "the code block ran");

    # Interpolated into a larger pattern, the element keeps its code
    # blocks, as an untied element does.
    $count = 0;
    ok(eval { "xa" =~ /x$code{x}/ },
       "element with a code block interpolated into a pattern")
        or diag($@);
    is($count, 1, "the interpolated code block ran");

    $code{y} = ${ qr/b(?{ $count++ })/ };
    $count = 0;
    my @got = eval { "xab" =~ /(x)$code{x}$code{y}/ };
    is("@got", "x", "two interpolated elements match in list context");
    is($count, 2, "both interpolated code blocks ran");
}

# A reference to a fetched tied element holding a regexp interpolates and
# stringifies as the regexp, as one to an untied element does.  As with an
# untied variable, the string follows the value the element holds.  Taking
# the reference does not fetch the element, so until it is read through
# that reference it is empty, and it is a plain SCALAR reference.
{
    require Tie::Hash;
    tie my %h, 'Tie::StdHash';
    our $ran;
    my $qr = qr/foo/;
    $h{x} = $$qr;
    $h{c} = ${ qr/a(?{ $ran++ })/ };

    like("" . \$h{x}, qr/^SCALAR\(0x[0-9a-f]+\)\z/,
         "reference to an unfetched element is a SCALAR reference");

    my $r = \$h{x};
    my $read = $h{x};
    like("$r", qr/^SCALAR\(0x[0-9a-f]+\)\z/,
         "... also after the element is read without the reference");

    my $fetched = $$r;
    is("$r", "$qr",
       "reference to a fetched element stringifies as the regexp");
    SKIP: {
        skip_if_miniperl("no Scalar::Util under miniperl", 1);
        require Scalar::Util;
        is(Scalar::Util::reftype($r), "REGEXP",
           "reftype of a reference to a fetched element is REGEXP");
    }
    ok("xfoo" =~ /x$r/,
       "reference to a fetched element interpolates as the regexp");

    my $rc = \$h{c};
    $fetched = $$rc;
    $ran = 0;
    ok(eval { "xa" =~ /x$rc/ },
       "interpolated reference keeps the code block")
        or diag($@);
    is($ran, 1, "the code block ran");

    $ran = 0;
    ok(eval { "xa" =~ /x(??{ $rc })/ },
       "reference returned from (??{ }) keeps the code block")
        or diag($@);
    is($ran, 1, "that code block ran");

    $$r = "plain";
    like("$r", qr/^SCALAR\(0x[0-9a-f]+\)\z/,
         "reference to an element given a plain value is a SCALAR reference");

    my $qr_u = qr/\x{100}/;
    $h{u} = $$qr_u;
    my $ru = \$h{u};
    $fetched = $$ru;
    is("$ru", "$qr_u",
       "reference to a fetched element holding a UTF-8 regexp stringifies");
    ok("x\x{100}" =~ /^x$ru\z/,
       "reference to a fetched element holding a UTF-8 regexp interpolates");
}

# Get-magic on the string being matched can assign to the element holding
# the pattern after the pattern is compiled, but before the match copies
# the regexp.  The match uses the regexp as it was when it was read.
{
    package AssignPattern {
        our ($r, $done);

        sub TIESCALAR { bless [], $_[0] }

        sub FETCH {
            ${$r} = ${ qr/bar/ } unless $done++;
            return "foo bar";
        }
    }

    require Tie::Hash;
    tie my %h, 'Tie::StdHash';
    $h{x} = ${ qr/foo/ };
    local $AssignPattern::r = \$h{x};
    local $AssignPattern::done = 0;
    tie my $target, 'AssignPattern';

    ok($target =~ ${$AssignPattern::r},
       "target whose FETCH assigns to the pattern element matches");
    is($&, "foo", "the match uses the regexp read before that FETCH");
}

# A tied array element holding a regexp behaves as a tied hash element does.
{
    require Tie::Array;
    tie my @a, 'Tie::StdArray';
    our $ran;
    my $qr = qr/foo/;
    $a[0] = $$qr;
    $a[1] = ${ qr/a(?{ $ran++ })/ };

    ok("xfooy" =~ $a[0], "tied array element matches");

    $ran = 0;
    ok(eval { "a" =~ $a[1] },
       "tied array element with a code block matches as a compiled regexp")
        or diag($@);
    is($ran, 1, "its code block ran");

    $ran = 0;
    ok(eval { "xa" =~ /x$a[1]/ },
       "tied array element with a code block interpolated into a pattern")
        or diag($@);
    is($ran, 1, "the interpolated code block ran");

    my $r = \$a[0];
    my $fetched = $$r;
    is("$r", "$qr",
       "reference to a fetched tied array element stringifies as the regexp");
    ok("xfoo" =~ /x$r/,
       "reference to a fetched tied array element interpolates as the regexp");
}

{
    # tie/untie on a hash resets the iterator

    # This is not intended as a test of *correctness*. This behaviour is
    # observable by code on CPAN, so potentially some of it will inadvertently
    # be relying on it (and likely not in any regression test). Hence this
    # "test" here is intended as a way to alert us if any core code change has
    # the side effect of alerting this observable behaviour.

    my @keys = qw(bactrianus dromedarius ferus);
    my %Camelus;
    ++$Camelus{$_}
        for @keys;

    my @got;
    push @got, scalar each %Camelus;
    push @got, scalar each %Camelus;
    push @got, scalar each %Camelus;
    is(scalar each %Camelus, undef, 'Fourth each returned undef');
    is(join(' ', sort @got), "@keys", 'The correct three keys');

    @got = ();
    keys %Camelus;

    push @got, scalar each %Camelus;

    # This resets the hash iterator:
    tie %Camelus, 'Tie::StdHash';
    my @all = keys %Camelus;
    is(scalar @all, 0, 'Zero keys when tied');
    untie %Camelus;

    push @got, scalar each %Camelus;
    push @got, scalar each %Camelus;
    my $fourth = scalar each %Camelus;
    isnt($fourth, undef, 'Fourth each did not return undef');
    push @got, $fourth;
    is(scalar each %Camelus, undef, 'Fifth each returned undef');
    my %have;
    @have{@got} = ();
    is(join(' ', sort keys %have), "@keys", 'Still the correct three keys');
}
done_testing();
