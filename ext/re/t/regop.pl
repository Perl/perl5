use re Debug=>qw(DUMP EXECUTE TRIEC TEST);
require '../../t/charset_tools.pl';
my $sharp_s = sprintf '\\x{%X}', utf8::unicode_to_native(0xDF);
my $e_acute = sprintf '\\x{%X}', utf8::unicode_to_native(0xE9);
my @tests=(
  XY     =>  'X(A|[B]Q||C|D)Y' ,
  foobar =>  '[f][o][o][b][a][r]',
  x  =>  '.[XY].',
  'ABCD' => '(?:ABCP|ABCG|ABCE|ABCB|ABCA|ABCD)',
  'D:\\dev/perl/ver/28321_/perl.exe'=>
  '/(\\.COM|\\.EXE|\\.BAT|\\.CMD|\\.VBS|\\.VBE|\\.JS|\\.JSE|\\.WSF|\\.WSH|\\.pyo|\\.pyc|\\.pyw|\\.py)$/i',
  'q'=>'[q]',
  "path_sep:\t8490" => '^(\\S{1,9}):\\s*(\\d+)$',
  '' => '(?(DEFINE)(?<foo>foo))(?(DEFINE)(?<bar>(?&foo)bar))(?(DEFINE)(?<baz>(?&bar)baz))(?(DEFINE)(?<bop>(?&baz)bop))',
  'xfoo_bar_bazfoo_bar_baz' => '/x(?:foo_bar_baz|bloop_er)foo_bar_baz/i',
  'xfoo_bar_bazfoo_bar_baz' => 'x(?:foo_bar_baz|bloop_er)foo_bar_baz',
  'a_word' => '/foo|bar|a_word|_qux/i',
  '_' => '/_|#/i',
  uni_to_native("\x{00DF}") . '_' => '/(?a:[\x{1E9E}_]_)/i',
  '_a' => '/_a|_b/i',
  '\x{100}\x{100}' => '\A(\x{100}){2}\z',
  '\x{212B}\x{212B}' => '/\A(\x{212B}){2}\z/i',
  "${sharp_s}xx" => "/${sharp_s}(x)+/id",
  "${sharp_s}xyxy" => "/${sharp_s}(xy)+/id",
  "${e_acute}${e_acute}x${e_acute}x" => "/($e_acute)((?1)x){2}/id",
);
while (@tests) {
    my ($str,$pat)=splice @tests,0,2;
    warn "\n";
    $pat="/$pat/" if substr($pat,0,1) ne '/';
    # string eval to get the free regex message in the right place.
    eval qq[
        warn "$str"=~$pat ? "%MATCHED%" : "%FAILED%","\n";
    ];
    die $@ if $@;
}
