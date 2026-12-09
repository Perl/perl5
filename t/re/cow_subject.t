#!./perl

# A scalar //g match keeps the subject available for $1, $& and friends by
# sharing its buffer copy-on-write.  A subject that cannot be shared used to
# be copied in full for every match.  These tests cover subjects which only
# lack sharing because of how their buffer happens to be laid out, such as
# after removing a prefix with four-argument substr.

BEGIN {
    chdir 't' if -d 't';
    require './test.pl';
    set_up_inc('../lib');
}

use strict;
use warnings;

# Remove a one-character prefix in place.  This leaves the string with an
# offset into its buffer, which rules out copy-on-write sharing.
sub chopped {
    my $s = 'x' . shift;
    substr($s, 0, 1, '');
    return \$s;
}

{
    # Tokenising such a string was quadratic: minutes at this size, rather
    # than about a second.
    my $words = 2_000_000;
    my $ref = chopped('ab ' x $words);
    my $count = 0;
    watchdog(120);
    $count++ while $$ref =~ /\S+/g;
    watchdog(0);
    is($count, $words, 'scalar //g over a subject with a removed prefix');
}

# Whatever is done to make the subject shareable must not be visible.
for my $utf8 (0, 1) {
    my $text = 'alpha beta gamma';
    my $label = $utf8 ? 'UTF-8' : 'byte';

    my $fresh = sub {
        my $ref = chopped($text);
        utf8::upgrade($$ref) if $utf8;
        return $ref;
    };

    {
        my $s = $fresh->();
        my @words;
        push @words, $1 while $$s =~ /(\w+)/g;
        is("@words", 'alpha beta gamma', "$label: words from scalar //g");
        is($$s, $text, "$label: subject is unchanged by matching");
        is(length $$s, length $text, "$label: subject length is unchanged");
    }

    {
        my $s = $fresh->();
        $$s =~ /(\w+)/g or die;
        is(pos $$s, 5, "$label: pos after the first match");
        $$s =~ /(\w+)/g or die;
        is("$1:$-[1]:$+[1]:" . pos $$s, 'beta:6:10:10',
           "$label: second match continues from pos");
    }

    # Captures must keep their text when the subject is changed afterwards.
    my %edits = (
        'assignment'        => sub { ${$_[0]} = '' },
        'append'            => sub { ${$_[0]} .= ' delta' },
        'substr assignment' => sub { substr(${$_[0]}, 0, 1) = 'A' },
        'four-arg substr'   => sub { substr(${$_[0]}, 0, 3, '') },
        'transliteration'   => sub { ${$_[0]} =~ tr/a-z/A-Z/ },
        'chop'              => sub { chop ${$_[0]} },
        'undef'             => sub { undef ${$_[0]} },
        'utf8::upgrade'     => sub { utf8::upgrade(${$_[0]}) },
    );
    for my $edit (sort keys %edits) {
        my $s = $fresh->();
        $$s =~ /(\w+) (?<second>\w+)/g or die;
        $edits{$edit}->($s);
        is("$1|$2|$&|$+{second}|$`|$'", 'alpha|beta|alpha beta|beta|| gamma',
           "$label: captures survive $edit of the subject");
    }

    {
        # Each iteration removes what it matched, restoring the offset.
        my $s = $fresh->();
        my @words;
        while ($$s =~ /\G\s*(\w+)/gc) {
            push @words, $1;
            substr($$s, 0, pos $$s, '');
            pos($$s) = 0;
        }
        is("@words", 'alpha beta gamma',
           "$label: lexer that removes each token from the front");
        is($$s, '', "$label: lexer consumes the whole subject");
    }

    {
        # The subject must stay where it is while another match is using
        # it, including a match made from a code block of that match.
        my $s = $fresh->();
        my @inner;
        my $outer = $$s =~ /(\w+) (?{ push @inner, $$s =~ m{(g\w+)}g ? $1 : 'none' })(\w+)/;
        is(join('|', $outer, $1, $2, @inner), '1|alpha|beta|gamma',
           "$label: match on the subject from inside a code block");

        $s = $fresh->();
        @inner = ();
        my $n = $$s =~ s/(\w+)(?{ push @inner, $$s =~ m{^(\w)} ? $1 : 'none' }) /<$1>/g;
        is("$n|$$s|@inner", '2|<alpha><beta>gamma|a a',
           "$label: match on the subject from inside a substitution's code block");
    }
}

done_testing();
