package bytes 1.10;

use v5.38;

BEGIN { $bytes::hint_bits = 0x0000_0008 }

sub   import { $^H |=  $bytes::hint_bits }
sub unimport { $^H &= ~$bytes::hint_bits }

sub chr    :prototype(_)     { BEGIN { import() } &CORE::chr    }
sub index  :prototype($$;$)  { BEGIN { import() } &CORE::index  }
sub length :prototype(_)     { BEGIN { import() } &CORE::length }
sub ord    :prototype(_)     { BEGIN { import() } &CORE::ord    }
sub rindex :prototype($$;$)  { BEGIN { import() } &CORE::rindex }
sub substr :prototype($$;$$) { BEGIN { import() } &CORE::substr }

__END__

=head1 NAME

bytes - Perl pragma to expose the individual bytes of characters

=head1 NOTICE

Because the bytes pragma breaks encapsulation (i.e. it exposes the innards of
how the perl executable currently happens to store a string), the byte values
that result are in an unspecified encoding.

B<Use of this module for anything other than debugging purposes is
strongly discouraged.>  If you feel that the functions here within
might be useful for your application, this possibly indicates a
mismatch between your mental model of Perl Unicode and the current
reality. In that case, you may wish to read some of the perl Unicode
documentation: L<perluniintro>, L<perlunitut>, L<perlunifaq> and
L<perlunicode>.

=head1 SYNOPSIS

    use bytes;
    ... chr(...);       # or bytes::chr
    ... index(...);     # or bytes::index
    ... length(...);    # or bytes::length
    ... ord(...);       # or bytes::ord
    ... rindex(...);    # or bytes::rindex
    ... substr(...);    # or bytes::substr
    no bytes;


=head1 DESCRIPTION

Perl's characters are stored internally as sequences of one or more bytes.
This pragma allows for the examination of the individual bytes that together
comprise a character.

Originally the pragma was designed for the loftier goal of helping incorporate
Unicode into Perl, but the approach that used it was found to be defective,
and the one remaining legitimate use is for debugging when you need to
non-destructively examine characters' individual bytes.  Just insert this
pragma temporarily, and remove it after the debugging is finished.

The original usage can be accomplished by explicit (rather than this pragma's
implicit) encoding using the L<Encode> module:

    use Encode qw/encode/;

    my $utf8_byte_string   = encode "UTF8",   $string;
    my $latin1_byte_string = encode "Latin1", $string;

Or, if performance is needed and you are only interested in the UTF-8
representation:

    utf8::encode(my $utf8_byte_string = $string);

C<no bytes> can be used to reverse the effect of C<use bytes> within the
current lexical scope.

As an example, when Perl sees C<$x = chr(400)>, it encodes the character
in UTF-8 and stores it in C<$x>. Then it is marked as character data, so,
for instance, C<length $x> returns C<1>. However, in the scope of the
C<bytes> pragma, C<$x> is treated as a series of bytes - the bytes that make
up the UTF8 encoding - and C<length $x> returns C<2>:

 $x = chr(400);
 print "Length is ", length $x, "\n";     # "Length is 1"
 printf "Contents are %vd\n", $x;         # "Contents are 400"
 {
     use bytes; # or "require bytes; bytes::length()"
     print "Length is ", length $x, "\n"; # "Length is 2"
     printf "Contents are %vd\n", $x;     # "Contents are 198.144 (on
                                          # ASCII platforms)"
 }

C<chr()>, C<ord()>, C<substr()>, C<index()> and C<rindex()> behave similarly.

Pattern matching works on the bytes too, which again is useful only for
debugging.  In the scope of the pragma, a match, substitution or
C<split> takes the bytes of a string as the characters to match, and
gives the same result as matching the encoded string outside the pragma.
C<@-> and C<@+> count bytes, and C<$&>, C<$1> and the other captures are
byte strings.  One case still differs: a UTF-8 string interpolated into
a pattern before an object with overloaded concatenation is encoded a
second time, because the overload runs outside the pragma.

Where a pattern was compiled decides how its text is read.  A pattern
compiled in the scope, including one built by interpolating variables,
is taken as bytes, and an escape above 0xFF in it, such as C<\x{100}>,
means the octets of its UTF-8 encoding, as it does in a string literal.
A pattern compiled outside the pragma, such as a C<qr//> object used in
its scope, keeps its characters, so it does not match the encoded
string in the scope, just as it does not match it outside:

 $x = chr(400);
 $re = qr/^\x{190}\z/;            # compiled outside: one character
 {
     use bytes;
     print "yes\n" if $x =~ /^\xC6\x90\z/;  # the octets, on ASCII
     print "yes\n" if $x =~ /^\x{190}\z/;   # the same octets
     print "yes\n" if $x =~ /^..\z/s;       # two bytes
     print "no\n" unless $x =~ $re;         # not one character
 }

Any escape above 0xFF counts, such as C<\x{...}>, C<\o{...}>,
C<\N{U+...}> or a legacy octal escape like C<\777>, and so does a
C<\N{NAME}> in a pattern interpolated at run time.  A sequence, written
as C<\N{U+...}> or named, that contains a code point above 0xFF means
the octets of all of it, its Latin-1 members included, as in a string
literal.  A C<\N{NAME}> above 0xFF written literally in the pattern is
still a compile-time error under the pragma.

A C<qr//> object interpolated with other text is compiled again where
it is joined, so it is read by that scope, in either direction.

A bracketed character class matches a single octet, so it cannot contain
a code point above 0xFF, though a character interpolated into it, as in
C<[$c]>, adds each of its octets.

A property such as C<\p{L}> matches one octet, taken as the Latin-1
character it would be, so no code point above 0xFF can match it.
C<\p{Name=...}> is the exception: it names a character or sequence as
C<\N{}> does, and means the same, so above 0xFF it is the octets outside
a bracketed class and an error inside one, as is C<\P{Name=...}>.  A
wildcard, C<\p{name=/.../}>, is a set of code points like any other
property.

Case-insensitive matching is reliable only for ASCII: C</i> folds ASCII
letters only, unless the pattern contains something that requires
Unicode rules, such as a property like C<\p{L}>, or C<\N{}> or
C<\p{Name=...}> for a character below 0x100; above 0xFF those two are
octets and do not.  With Unicode rules, as with C</u> and C</a>, each
byte folds as a Latin-1 character.  C</l> folds it as the locale says.

C<pos()> counts bytes in the scope of the pragma and characters outside it,
whichever scope set it.  An lvalue C<pos()>, such as one passed to a sub
or aliased by C<for>, keeps the unit of the scope where C<pos()> was
written, wherever it is read or assigned.  Under the pragma C<pos()> can
record a byte offset inside a character.  That offset has no position in
characters, so outside the pragma C<pos()> returns C<undef> for it.

For more on the implications, see L<perluniintro> and L<perlunicode>.

C<bytes::length()> is admittedly handy if you need to know the
B<byte length> of a Perl scalar.  But a more modern way is:

   use Encode 'encode';
   length(encode('UTF-8', $scalar))

=head1 LIMITATIONS

C<bytes::substr()> does not work as an I<lvalue()>.

Changing a string in place under the pragma, with an lvalue C<substr()> or
with C<s///>, can split a character.  The string keeps its UTF-8 flag, so
the result is malformed.

=head1 SEE ALSO

L<perluniintro>, L<perlunicode>, L<utf8>, L<Encode>
