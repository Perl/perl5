#!./perl
# Tests to ensure that we don't unexpectedly change prototypes of builtins

BEGIN {
    chdir 't' if -d 't';
    require './test.pl';
    set_up_inc('../lib');
}
use strict;
use warnings;
use File::Spec::Functions qw(catfile updir);

my %untested_keywords;
{
    my $keywords_file = catfile(updir, 'regen', 'keywords.pl');
    open my $kh, '<', $keywords_file
        or die "$0: cannot open $keywords_file: $!";
    my $seen_end;
    while (readline $kh) {
        chomp;
        if (/^\s*__(END|DATA)__\s*\z/n) {
            $seen_end = 1;
            next;
        }
        next if !$seen_end || $_ eq '' || /^#/;;
        s/^[ +\-]//;
        next if $_ eq 'NULL';
        $untested_keywords{$_} = 1;
    }
}

while (<DATA>) {
    chomp;
    (my $keyword, my $proto, local our $TODO) = split " ", $_, 3;
    delete $untested_keywords{$keyword};
    if ($proto eq 'undef') {
	ok( !defined prototype "CORE::".$keyword, $keyword );
    }
    elsif ($proto eq 'unknown') {
	() = eval { prototype "CORE::".$keyword };
	like( $@, qr/^Can't find an opnumber for/, $keyword );
    }
    else {
	is(
	    "(".(prototype("CORE::".$keyword) // 'undef').")", $proto,
	    $keyword
	);
    }
}

is
    join(', ', sort keys %untested_keywords),
    '',
    "no untested keyword prototypes";

done_testing;

# the keyword list :

__DATA__
__CLASS__ ()
__DATA__ undef
__END__ undef
__FILE__ ()
__LINE__ ()
__PACKAGE__ ()
__SUB__ ()
ADJUST undef
AUTOLOAD undef
BEGIN undef
CHECK undef
CORE unknown
DESTROY undef
END undef
INIT undef
UNITCHECK undef
abs (_)
accept (**)
alarm (_)
all (&@)
and undef
any (&@)
atan2 ($$)
bind (*$)
binmode (*;$)
bless ($;$)
break ()
caller (;$)
catch undef
chdir (;$)
chmod (@)
chomp undef
chop undef
chown (@)
chr (_)
chroot (_)
class undef
close (;*)
closedir (*)
cmp undef
connect (*$)
continue ()
cos (_)
crypt ($$)
dbmclose (\%)
dbmopen (\%$$)
default undef
defer undef
defined undef
delete undef
die (@)
do undef
dump ()
each (\[%@])
else undef
elsif undef
endgrent ()
endhostent ()
endnetent ()
endprotoent ()
endpwent ()
endservent ()
eof (;*)
eq undef
equ undef
eval undef
evalbytes (_)
exec undef
exists undef
exit (;$)
exp (_)
fc (_)
fcntl (*$$)
field undef
fileno (*)
finally undef
flock (*$)
for undef
foreach undef
fork ()
format undef
formline ($@)
ge undef
getc (;*)
getgrent ()
getgrgid ($)
getgrnam ($)
gethostbyaddr ($$)
gethostbyname ($)
gethostent ()
getlogin ()
getnetbyaddr ($$)
getnetbyname ($)
getnetent ()
getpeername (*)
getpgrp (;$)
getppid ()
getpriority ($$)
getprotobyname ($)
getprotobynumber ($;)
getprotoent ()
getpwent ()
getpwnam ($)
getpwuid ($)
getservbyname ($$)
getservbyport ($$)
getservent ()
getsockname (*)
getsockopt (*$$)
given undef
glob (_;)
gmtime (;$)
goto undef
grep undef
gt undef
hex (_)
if undef
index ($$;$)
int (_)
ioctl (*$$)
isa undef
join ($@)
keys (\[%@])
kill (@)
last undef
lc (_)
lcfirst (_)
le undef
length (_)
link ($$)
listen (*$)
local undef
localtime (;$)
lock (\[$@%&*])
log (_)
lstat (;*)
lt undef
m undef
map undef
method undef
mkdir (_;$)
msgctl ($$$)
msgget ($$)
msgrcv ($$$$$)
msgsnd ($$$)
my undef
ne undef
neu undef
next undef
no undef
not ($;)
oct (_)
open (*;$@)
opendir (*$)
or undef
ord (_)
our undef
pack ($@)
package undef
pipe (**)
pop (;\@)
pos (;\[$*])
print undef
printf undef
prototype (_)
push (\@@)
q undef
qq undef
qr undef
quotemeta (_)
qw undef
qx undef
rand (;$)
read (*\$$;$)
readdir (*)
readline (;*)
readlink (_)
readpipe (_)
recv (*\$$$)
redo undef
ref (_)
rename ($$)
require undef
reset (;$)
return undef
reverse (@)
rewinddir (*)
rindex ($$;$)
rmdir (_)
s undef
say undef
scalar ($)
seek (*$$)
seekdir (*$)
select undef
semctl ($$$$)
semget ($$$)
semop ($$)
send (*$$;$)
setgrent ()
sethostent ($)
setnetent ($)
setpgrp (;$$)
setpriority ($$$)
setprotoent ($)
setpwent ()
setservent ($)
setsockopt (*$$$)
shift (;\@)
shmctl ($$$)
shmget ($$$)
shmread ($$$$)
shmwrite ($$$$)
shutdown (*$)
sin (_)
sleep (;$)
socket (*$$$)
socketpair (**$$$)
sort undef
splice (\@;$$@)
split undef
sprintf ($@)
sqrt (_)
srand (;$)
stat (;*)
state undef
study (_)
sub undef
substr ($$;$$)
symlink ($$)
syscall ($@)
sysopen (*$$;$)
sysread (*\$$;$)
sysseek (*$$)
system undef
syswrite (*$;$$)
tell (;*)
telldir (*)
tie (\[$@%*]$@)
tied (\[$@%*])
time ()
times ()
tr undef
truncate ($$)
try undef
uc (_)
ucfirst (_)
umask (;$)
undef (;\[$@%&*])
unless undef
unlink (@)
unpack ($_)
unshift (\@@)
untie (\[$@%*])
until undef
use undef
utime (@)
values (\[%@])
vec ($$$)
wait ()
waitpid ($$)
wantarray ()
warn (@)
when undef
while undef
write (;*)
x undef
xor undef
y undef
