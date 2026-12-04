package HeaderParser;
use strict;
use warnings;

BEGIN {
    if ($] < 5.010) {
        die <<EOFMSG;
The regen code in the perl repo needs at least version 5.10 to run.
You are currently using $], we recommend you install a more modern
version of perl before you try to build this version of perl.
EOFMSG
    }
}

use Carp       qw(confess);
use Text::Tabs qw(expand unexpand);

my $quoted_pat= qr/
    "(?:\\.|[^"\\])*" | '(?:\\.|[^'\\])*'
/xs;
my $parenthesized_pat= qr/
    (?<group> \( (?: $quoted_pat | [^()'"]++ | (?&group) )* \) )
/x;
my $closed_comment_pat= qr{/(?:\\\n)*\*.*?\*(?:\\\n)*/}s;
my $open_comment_pat= qr{/(?:\\\n)*\*}s;
my $unclosed_comment_pat= qr{
    (?:$quoted_pat|$closed_comment_pat) (*SKIP)(*F) | $open_comment_pat
}x;
my $raw_comment_pat= qr{
    $quoted_pat (*SKIP)(*F) | /(?:\\\n)*\*(.*?)(\*(?:\\\n)*/|\z)
}xs;
my $flat_comment_pat= qr{$quoted_pat(*SKIP)(*F)|/\*.*?\*/}s;
my $flat_space_pat= qr{$quoted_pat(*SKIP)(*F)|\s+};
my $position_macro_pat= qr/\b(__LINE__|__COUNTER__)\b/;

# The style of this file is determined by:
#
# perltidy -w -ple -bbb -bbc -bbs -nolq -l=80 -noll -nola -nwls='=' \
#   -isbc -nolc -otr -kis -ci=4 -se -sot -sct -nsbl -pt=2 -fs  \
#   -fsb='#start-no-tidy' -fse='#end-no-tidy' -cpb -bfvt=2

my (
    %unop,              # unary operators and their precedence
    %binop,             # binary operators and their precedence
    %is_right_assoc,    # operators which are right associative
    %precedence,        # precedence of all operators.
    %logicalop,         # binary logical operators
    %cmpop,             # comparison operators
    $unop_pat,          # pattern to match unary operators
    $binop_pat,         # pattern to match binary operators
    %op_names,          # map of op to description, used in error messages
    $tokenize_pat       # a pattern which can tokenize an expression
);

BEGIN {
    # this is initialization for the operator precedence expression parser
    # we use for handling preprocessor conditions.
    %op_names= (
        '==' => 'equality',
        '!=' => 'inequality',
        '<<' => 'bit-shift-left',
        '>>' => 'bit-shift-right',
        '+'  => 'addition',
        '-'  => 'subtraction',
        '*'  => 'multiplication',
        '/'  => 'division',
        '%'  => 'modulo',
        '||' => 'logical-or',       # Lowest precedence
        '&&' => 'logical-and',
        '|'  => 'binary-or',
        '^'  => 'binary-xor',
        '&'  => 'binary-and',
        '<'  => 'less-than',        # split on spaces, all with equal precedence
        '>'  => 'greater-than',
        '<=' => 'less-than-or-equal',
        '>=' => 'greater-than-or-equal',
    );
    my @cmpop= (
        '== !=',                    # listed in lowest to highest precedence
        '< > <= >=',                # split on spaces, all with equal precedence
    );
    my @binop= (
        '||',                       # Lowest precedence
        '&&',
        '|',
        '^',
        '&',
        @cmpop,    # include the numerical comparison operators.
        '<< >>',
        '+ -',
        '* / %',    # highest precedence operators.
    );

    my @unop= qw( ! ~ + - );
    %unop= map  { $_ => 1 } @unop;
    %cmpop= map { $_ => 1 } map { split /\s+/, $_ } @cmpop;
    %binop= map { $_ => 1 } map { split /\s+/, $_ } @binop;

    my $make_pat= sub {
        my $pat= join "|", sort { length($b) <=> length($a) || $a cmp $b }
            map quotemeta($_), @_;
        return qr/$pat/;
    };
    $unop_pat= $make_pat->(@unop);
    foreach my $ix (0 .. $#binop) {
        my $sym= $binop[$ix];
        $precedence{$_}= (1 + $ix) * 10 for split /\s+/, $sym;
    }
    $is_right_assoc{"?"}= 1;
    $is_right_assoc{":"}= 1;
    $precedence{"?"}= 1;
    $precedence{":"}= 0;

    %logicalop= map { $_ => 1 } qw( || && );

    $binop_pat= $make_pat->(keys %precedence);

    # Note below that we don't use the 'multichar' capture currently
    # but, in a future patch we will add support for warning about
    # non-portable constructs like multichar constants, so I have added
    # the tokenizer support for it here so it is ready later.
    my $sq_const_pat= qr/[^\\']|\\(?:['"\\?abfnrtv]|[0-7]{1,3}|x[0-9A-Fa-f]+)/;
    $tokenize_pat= qr/
     ^(?:
        (?<comment> \/\*.*?\*\/ )
      | (?<ws>      \s+ )
      | (?<term>
            (?<literal>
                (?<define> defined\(\w+\) )
            |   (?<func>   [a-zA-Z_]\w*\s*\(\s*(?:\w+(?:\s*,\s*\w+)*)?\s*\) )
            |   (?<const>  (?:(?:0[xX][a-fA-F0-9]+|\d+)[LUlu]*
                           |'$sq_const_pat
                             (?<multichar>$sq_const_pat+)?'
                           )
                )
            |   (?<sym>    \w+ )
            )
        |   (?<op> $binop_pat | $unop_pat )
        |   (?<paren> [\(\)] )
        )
      )
    /xs;
}

# dump the arguments with dump. wraps loading Dumper
# as we are executed by miniperl where Dumper isnt available
sub dd {
    my $self= shift;
    local $self->{orig_content};
    my $ret= "(dump not available)";
    eval {
        require Data::Dumper;
        $ret= Data::Dumper->new(\@_)->Indent(1)->Sortkeys(1)->Useqq(1)->Dump();
    };
    return $ret;
}

# return the number characters that should go in between a '#' and
# the name of a c preprocessor directive. Returns 0 spaces for level
# 0, and 2 * ($level - 1) + 1 spaces for the rest. (1,3,5, etc)
# This might sound weird, but consider these are tab *stops* and the
# '#' is included in the total. which means indents of 2, 4, 6 etc.
sub indent_chars {
    my ($self, $level)= @_;
    my $ind= "";
    $ind .= " "                 if $level;
    $ind .= "  " x ($level - 1) if $level > 1;
    return $ind;
}

# we use OO to store state, etc.
sub new {
    my ($class, %args)= @_;
    $args{add_commented_expr_after} //= 10;
    $args{max_width}                //= 78;
    $args{min_break_width}          //= 70;
    $args{indent_define}            //= 1;
    $args{hug_define}               //= 0;
    $args{paranoid}                 //= $ENV{PERL_HEADER_PARSER_PARANOID};
    return bless \%args,;
}

# this parses the expression into an array of tokens
# this is somewhat crude, we could do this incrementally
# if we wanted and avoid the overhead. but it makes it
# easier to debug the tokenizer.
sub _tokenize_expr {
    my ($self, $expr)= @_;
    delete $self->{tokens};
    delete $self->{parse_tree};
    $self->{original_expr}= $expr;

    my @tokens;
    while ($expr =~ s/$tokenize_pat//xs) {
        push @tokens, {%+} if defined $+{'term'};
    }
    $self->{tokens}= \@tokens;
    $self->{has_macro_operand}=
        scalar grep { exists $_->{sym} || exists $_->{func} } @tokens;
    warn $self->dd($self) if $self->{debug};
    if (length $expr) {
        confess "Failed to tokenize_expr: $expr\n";
    }
    if ($self->{original_expr} =~ $position_macro_pat) {

        # A defined() test checks for the name without expanding it.
        for my $token (@tokens) {
            my $macro= $token->{sym} // $token->{func} // next;
            confess "Unsupported expansion of $1 in a preprocessor expression\n"
                if $macro =~ $position_macro_pat;
        }
    }
    return \@tokens;
}

sub _count_ops {
    my ($self, $term)= @_;
    my $count= 0;
    $count++ while $term =~ m/(?: \|\| | \&\& | \? )/gx;
    return $count;
}

# sort terms in an expression in a way that puts things
# in a sensible order. Anything starting with PERL_IN_
# should be on the left in alphabetical order. Digits
# should be on the right (eg 0), and ties are resolved
# by stripping non-alpha-numeric, thus removing underbar
# parens, spaces, logical operators, etc, and then by
# lc comparison of the result.
sub _sort_terms {
    my $self= shift;
    return @_ if $self->{paranoid};

    my (@terms)= map {
        [
            $_,                                # 0: raw
            lc($_) =~ s/[^a-zA-Z0-9]//gr,      # 1: "_" stripped and caseless
            $_     =~ m/PERL_IN_/  ? 1 : 0,    # 2: PERL_IN_ labeled define
            $_     =~ m/^\d/       ? 1 : 0,    # 3: digit
            $_     =~ m/DEBUGGING/ ? 1 : 0,    # 4: DEBUGGING?
            $self->_count_ops($_),             # 5: Number of ops (||, &&)
        ]
    } @_;
    #start-no-tidy
    @terms= map { $_->[0] }
        sort {
            $a->[5] <=> $b->[5]         ||    # least number of ops
            $b->[2] <=> $a->[2]         ||    # PERL_IN before others
            $a->[3] <=> $b->[3]         ||    # digits after others
            $a->[4] <=> $b->[4]         ||    # DEBUGGING after all else
            $a->[1] cmp $b->[1]         ||    # stripped caseless cmp
            lc($a->[0]) cmp lc($b->[0]) ||    # caseless cmp
            $a->[0] cmp $b->[0]         ||    # exact cmp
            0
        } @terms;
    #end-no-tidy
    return @terms;
}

sub _sortable_macro_guard {
    my ($tree)= @_;
    my ($logical, @terms)= @$tree;
    return 0 unless $logicalop{$logical};

    my $name_pat= qr/\A[A-Za-z_]\w*\z/;
    return 1 unless grep { @$_ != 1 || $_->[0] !~ $name_pat } @terms;

    # Compare one bare macro with literals using the same operator.
    my ($name, $operator);
    for my $term (@terms) {
        return 0 unless @$term == 3;
        my ($op, $left, $right)= @$term;
        return 0
            unless ($op eq '==' || $op eq '!=')
            && @$left == 1
            && $left->[0] =~ $name_pat
            && @$right == 1
            && $right->[0] =~ /\A(?:[0-9]|')/;

        $name     //= $left->[0];
        $operator //= $op;
        return 0 unless $name eq $left->[0] && $operator eq $op;
    }

    return 1;
}

# normalize a condition expression by parsing it and then stringifying
# the parse tree.
sub tidy_cond {
    my ($self, $expr)= @_;
    my $ret= $self->{_tidy_cond_cache}{$expr} //= do {
        $self->parse_expr($expr) if defined $expr;

        my $text;
        if (!$self->{has_macro_operand}) {
            $text= $self->_pt_as_str();
        }
        elsif (!$self->{paranoid} && _sortable_macro_guard($self->{parse_tree}))
        {
            my ($op, @terms)= @{ $self->{parse_tree} };
            $text= join " $op ",
                $self->_sort_terms(map { $self->_pt_as_str($_) } @terms);
        }
        else {
            # Macro replacement can change what the source parentheses enclose.
            $text= $self->{original_expr};
        }

        $self->{_macro_operand_cache}{$text}= $self->{has_macro_operand};
        $text;
    };
    $self->{last_expr}= $ret;
    return $ret;
}

sub _negate_cond {
    my ($self, $expr, $source_guard)= @_;
    $expr= $self->tidy_cond($expr);
    return $self->tidy_cond("!($expr)")
        unless $self->{_macro_operand_cache}{$expr};

    # A source guard can balance parentheses introduced by a macro.
    # Strip an outer negation only when looking up an existing tree key.
    if (!$source_guard && $expr =~ /\A!\s*$parenthesized_pat\z/) {
        return substr($+{group}, 1, -1) =~ s/\A\s+|\s+\z//gr;
    }
    return "!( $expr )";
}

# An unexpanded macro can hide operations that rely on short-circuiting.
# A defined() test only checks whether the name exists.
sub _order_sensitive {
    my ($node)= @_;
    my ($op, @args)= @$node;
    if (!@args) {

        # A skipped directive may contain an invalid octal integer. Keep
        # it separate so the compiler only checks it if it reaches this arm.
        return $op =~ /\A(?:0[0-7]*[89]|(?!defined\()[a-zA-Z_])/;
    }
    return scalar grep { _order_sensitive($_) } @{ $args[0] } if $op eq "?";
    return 1 if $op =~ /\A(?:[+*\/%-]|<<|>>)\z/;
    return scalar grep { _order_sensitive($_) } @args;
}

sub _ordered_guard {
    my ($self, $expr)= @_;
    return $self->{_ordered_guard_cache}{$expr} //=
        _order_sensitive($self->parse_expr($expr));
}

# convert a parse tree structure to a string recursively.
#
# Parse trees are currently made up of arrays, with the count
# of items in the object determining the type of op it represents.
# 1 argument:  literal value of some sort.
# 2 arguments: unary operator: 0 slot is the operator, 1 is a parse tree
#            : ternary: 0 slot holds '?', 1 is an array holding three
#                       parse trees: cond, true, false
# 3 arguments or more: binary operator. 0 slot is the op. 1..n are parse trees
#                    : "&&" and "||" can have multiple operands, so an expr
#                    : like "A && B && !C" would be represented as:
#                    : [ "&&", ["A"], ["B"], [ "!",["C"] ] ]
#
sub _pt_as_str {
    my ($self, $node, $parent_op, $depth)= @_;

    $node ||= $self->{parse_tree}
        or confess "No parse tree?";
    $depth ||= 0;
    my $truth_only= !$depth || $parent_op eq "!" || $logicalop{$parent_op};
    if (@$node == 1) {

        # its a literal
        return $node->[0];
    }
    elsif (@$node == 2) {

        # is this a ternary or an unop?
        if ($node->[0] eq '?') {

            # ternary, the three "parts" are tucked away in
            # an array in the payload slot
            my $expr=
                  $self->_pt_as_str($node->[1][0], "?", $depth + 1) . " ? "
                . $self->_pt_as_str($node->[1][1], "?", $depth + 1) . " : "
                . $self->_pt_as_str($node->[1][2], "?", $depth + 1);

            # stick parens on if this is a subexpression
            $expr= "( " . $expr . " )" if $depth;
            return $expr;
        }
        else {
            if (    $truth_only
                and $node->[0] eq "!"
                and @{ $node->[1] } == 2
                and $node->[1][0] eq "!")
            {
                # Double negation can change the value in an arithmetic context.
                return $self->_pt_as_str($node->[1][1], $parent_op, $depth);
            }

            my $op= $node->[0];
            my $arg= $self->_pt_as_str($node->[1], $op, $depth + 1);

            # Keep two unary operators from forming ++ or --.
            return "$op $arg" if $op =~ /^[+-]$/ && index($arg, $op) == 0;
            return $op . $arg;
        }
    }

    # if we get here we are dealing with a binary operator
    # the nodes are not necessarily binary, as we "collect"
    # the terms into a list, thus: A && B && C && D -> ['&&',A,B,C,D]
    my ($op, @terms)= @$node;

    # Sorting lets regrouping match logical guards whose operands are
    # written in different orders.
    my $sort_terms= $logicalop{$op} && !_order_sensitive($node);

    # convert the terms to strings
    @terms= map { $self->_pt_as_str($_, $op, $depth + 1) } @terms;

    if ($sort_terms) {
        @terms= $self->_sort_terms(@terms);

        # If A is 2, rewriting A && A as A changes the value from 1 to 2.
        # That rewrite is safe when all that matters is whether it is zero.
        if ($truth_only) {
            my %seen;
            @terms= grep { !$seen{$_}++ } @terms;
        }
    }
    my $expr= join " $op ", @terms;

    # Keep the comparison together when the parent could bind to one
    # operand. For example, !A >= B applies ! to A alone.
    if (
        $depth
        && (  !$cmpop{$op}
            || $unop{$parent_op}
            || $precedence{$parent_op} >= $precedence{$op})
    ) {
        $expr= "( " . $expr . " )";
    }

    # and we are done.
    return $expr;
}

# Returns the precedence of an operator, returns 0 if there is no token
# or the next token is not an op, or confess if it encounters an op it does not
# know.
sub _precedence {
    my $self= shift;
    my $token= shift // return 0;

    my $op= (ref $token ? $token->{op} : $token) // return 0;

    return $precedence{$op} // confess "Unknown op '$op'";
}

# entry point into parsing the tokens, checks that we actually parsed everything
# and didnt leave anything in the token stream (possible from a malformed expression)
# Performs some minor textual cleanups using regexes, but then does a proper parse
# of the expression.
sub parse_expr {
    my ($self, $expr)= @_;
    if (defined $expr) {
        $expr =~ s/\\\n//g;

        # Normalize both spellings of defined before tokenizing. The
        # (*SKIP)(*F) pair leaves quoted literals untouched.
        $expr =~ s{
            $quoted_pat (*SKIP)(*F)
          | \b defined \s* \( \s* (\w+) \s* \)
        }{defined($1)}gx;

        $expr =~ s{
            $quoted_pat (*SKIP)(*F)
          | \b defined \s+ (\w+)
        }{defined($1)}gx;

        $self->_tokenize_expr($expr);
    }
    my $ret= $self->_parse_expr();
    if (@{ $self->{tokens} }) {

        # if all was well with parsing we should not get here.
        confess "Unparsed tokens: ", $self->dd($self->{tokens});
    }
    $self->{parse_tree}= $ret;
    return $ret;
}

# this is just a wrapper around _parse_expr_assoc() which handles
# parsing an arbitrary expression.
sub _parse_expr {
    my ($self)= @_;
    return $self->_parse_expr_assoc($self->_parse_expr_primary(), 1);
}

# This handles extracting from the token stream
#  - simple literals
#  - unops (assumed to be right associative)
#  - parens (which reset the precedence acceptable to the parser)
#
sub _parse_expr_primary {
    my ($self)= @_;
    my $tokens= $self->{tokens}
        or confess "No tokens in _parse_expr_primary?";
    my $first= $tokens->[0]
        or confess "No primary?";
    if ($first->{paren} and $first->{paren} eq "(") {
        shift @$tokens;
        my $expr= $self->_parse_expr();
        $first= $tokens->[0];
        if (!$first->{paren} or $first->{paren} ne ")") {
            confess "Expecting close paren", $self->dd($tokens);
        }
        shift @$tokens;
        return $expr;
    }
    elsif ($first->{op} and $unop{ $first->{op} }) {
        my $op_token= shift @$tokens;
        return [ $op_token->{op}, $self->_parse_expr_primary() ];
    }
    elsif (defined $first->{literal}) {
        shift @$tokens;
        return [ $first->{literal} ];
    }
    else {
        die sprintf
            "Unexpected token '%s', expecting literal, unary, or expression.\n",
            $first->{term};
    }
}

# This is the heart of the expression parser. It uses
# a pair of nested loops to avoid excessive recursion during parsing,
# which should be a bit faster than other strategies. It only should
# recurse when the precedence level changes.
sub _parse_expr_assoc {
    my ($self, $lhs, $min_precedence)= @_;
    my $tokens= $self->{tokens}
        or confess "No tokens in _parse_expr_assoc";
    my $la= $tokens->[0];                  # lookahead
    my $la_pr= $self->_precedence($la);    # lookahead precedence
    while ($la && $la_pr >= $min_precedence) {
        my $op_token= shift @$tokens;
        my $op_pr= $la_pr;                 # op precedence
        if ($op_token->{op} eq "?") {
            my $mid= $self->_parse_expr();
            if (@$tokens and $tokens->[0]{op} and $tokens->[0]{op} eq ":") {
                shift @$tokens;
                my $tail= $self->_parse_expr();
                return [ '?', [ $lhs, $mid, $tail ] ];
            }
            confess "Panic: expecting ':'", $self->dd($tokens);
        }
        my $rhs;
        eval { $rhs= $self->_parse_expr_primary(); }
            or die "Error in $op_names{$op_token->{op}} expression: $@";
        $la= $tokens->[0];
        $la_pr= $self->_precedence($la);
        while (
            $la_pr > $op_pr ||    # any and larger
            (       $is_right_assoc{ $op_token->{op} }
                and $la_pr == $op_pr)    # right and equal
        ) {
            my $new_precedence= $op_pr + ($la_pr > $op_pr ? 1 : 0);
            $rhs= $self->_parse_expr_assoc($rhs, $new_precedence);
            $la= $tokens->[0];
            $la_pr= $self->_precedence($la);
        }
        my $op= $op_token->{op};

        # Flattening A && (B && C) preserves short-circuit order. Keep
        # the grouping of other operators, as in A - (B - C).
        if ($logicalop{$op}) {
            my @right=
                @$rhs >= 3 && $rhs->[0] eq $op ? @$rhs[ 1 .. $#$rhs ] : ($rhs);
            if (@$lhs >= 3 && $lhs->[0] eq $op) {
                push @$lhs, @right;
            }
            else {
                $lhs= [ $op, $lhs, @right ];
            }
        }
        else {
            $lhs= [ $op, $lhs, $rhs ];
        }
    }
    return $lhs;
}

#entry point for normalizing and if/elif statements
#returns the line and condition in normalized form.
sub normalize_if_elif {
    my ($self, $line, $line_info)= @_;
    if (my $dat= $self->{cache_normalize_if_elif}{$line}) {
        return $dat->{line}, $dat->{cond};
    }
    my ($cond);
    eval {
        ($line, $cond)= $self->_normalize_if_elif($line);
        1;
    } or die sprintf "Error at line %d\nLine %d: %s\n%s",
        ($line_info->start_line_num()) x 2, $line, $@;
    $self->{cache_normalize_if_elif}{$line}= { line => $line, cond => $cond };
    return ($line, $cond);
}

#guts of the normalize_if_elif() - cleans up the line, extracts
#the condition, and then tidies it with tidy_cond().
sub _normalize_if_elif {
    my ($self, $line)= @_;
    my $nl= "";
    $nl= $1 if $line =~ s/(\n+)\z//;
    $line =~ s/\s+\z//;
    my @comment;
    push @comment, $1 while $line =~ s!\s*(/\*.*?\*/)\z!!;

    if ($line =~ /^#((?:el)?if)(n?)def\s+(\w+)/) {
        my $if= $1;
        my $not= $2 ? "!" : "";
        $line= "#$if ${not}defined($3)";
    }
    $line =~ s/#((?:el)?if)\b\s*//
        or confess "Bad cond: $line";
    my $if= $1;

    my $old_cond= $line;
    my $cond= $self->tidy_cond($old_cond);

    warn "cond - $old_cond\ncond + $cond\n"
        if $old_cond ne $cond and $self->{debug};

    $line= "#$if $cond";
    $line .= "  " . join " ", reverse @comment if @comment;

    $line .= $nl;
    return ($line, $cond);
}

# parses a text buffer as though it was a file on disk
# calls parse_fh()
sub parse_text {
    my ($self, $text)= @_;
    local $self->{parse_source}= "(buffer)";
    open my $fh, "<", \$text
        or die "Failed to open buffer for read: $!";
    return $self->parse_fh($fh);
}

# takes a readable filehandle and parses whatever contents is
# returned by reading it. Returns an array of HeaderLine objects.
# this is the main routing for parsing a header file.
sub parse_fh {
    my ($self, $fh)= @_;
    local $/= "\n";
    my @lines;
    my @cond;
    my @cond_line;
    my $last_cond;
    local $self->{parse_source}= $self->{parse_source} || "(unknown)";
    my $cb= $self->{pre_process_content};
    $self->{orig_content}= "";
    my $line_num= 1;

    while (defined(my $line= readline($fh))) {
        my $start_line_num= $line_num++;
        $self->{orig_content} .= $line;
        while ($line =~ /\\\n\z/
            || (index($line, '/') >= 0 && $line =~ $unclosed_comment_pat))
        {
            defined(my $read_line= readline($fh))
                or last;
            $self->{orig_content} .= $read_line;
            $line_num++;
            $line .= $read_line;
        }
        while (index($line, '/') >= 0 && $line =~ /$raw_comment_pat/g) {
            my ($inner, $tail)= ($1, $2);
            if ($tail eq "") {
                confess
                    "Unterminated comment starting at line $start_line_num\n";
            }
            elsif ($inner =~ m!/(?:\\\n)*\*!) {
                confess
                    "Nested/broken comment starting at line $start_line_num\n";
            }
        }

        my $raw= $line;
        my $type= "content";
        my $sub_type= "text";
        my $level= @cond;
        my $do_pop= 0;
        my $flat= $line;
        $flat =~ s/\\\n//g;
        $flat =~ s/$flat_comment_pat/ /g if index($flat, '/*') >= 0;

        # A quoted literal can contain significant whitespace.
        if ($flat =~ /['"]/) {
            $flat =~ s/$flat_space_pat/ /g;
        }
        else {
            $flat =~ s/\s+/ /g;
        }

        $flat =~ s/\s+\z//;
        $flat =~ s/^\s*(?:#|%:(?!%:))\s*/#/;

        my $line_info=
            HeaderLine->new(start_line_num => $start_line_num, raw => $raw);
        my $do_cond_line;
        if ($flat =~ /^#/) {
            if ($flat =~ m/^(#(?:el)?if)(n?)def\s+(\w+)/) {
                my $if= $1;
                my $not= $2 ? "!" : "";
                my $sym= $3;
                $flat =~
                    s/^(#(?:el)?if)(n?)def\s+(\w+)/$if ${not}defined($sym)/;
            }
            my $cond;    # used in various expressions below
            if ($flat =~ /^#endif\b/) {
                if (!@cond) {
                    confess "Not expecting $flat";
                }
                $do_pop= 1;
                $level--;
                $type= "cond";
                $sub_type= "#endif";
            }
            elsif ($flat =~ /^#if\b/) {
                ($flat, $cond)= $self->normalize_if_elif($flat, $line_info);
                push @cond,      [$cond];
                push @cond_line, $line_info;
                $type= "cond";
                $sub_type= "#if";
            }
            elsif ($flat =~ /^#elif\b/) {
                if (!@cond) {
                    confess "No if for $flat";
                }
                $level--;
                ($flat, $cond)= $self->normalize_if_elif($flat, $line_info);
                $cond[-1][-1]= $self->_negate_cond($cond[-1][-1], 1);
                $cond_line[-1]= $line_info;
                push @{ $cond[-1] }, $cond;
                $type= "cond";
                $sub_type= "#elif";
            }
            elsif ($flat =~ /^#else\b/) {
                if (!@cond) {
                    confess "No if for $flat";
                }
                $level--;
                $cond[-1][-1]= $self->_negate_cond($cond[-1][-1], 1);
                $cond_line[-1]= $line_info;
                $type= "cond";
                $sub_type= "#else";
            }
            elsif ($flat =~ /^#undef\b/) {
                $type= "content";
                $sub_type= "#undef";
            }
            elsif ($flat =~ /^#pragma\b/) {
                $type= "content";
                $sub_type= "#pragma";
            }
            elsif ($flat =~ /^#include\b/) {
                $type= "content";
                $sub_type= "#include";
            }
            elsif ($flat =~ /^#define\b/) {
                $type= "content";
                $sub_type= "#define";
            }
            elsif ($flat =~ /^#error\b/) {
                $type= "content";
                $sub_type= "#error";
            }
            elsif ($flat =~ /^#\s*\z/) {

                # deal with the null directive
                # see: https://en.cppreference.com/w/c/preprocessor
                # and: https://stackoverflow.com/questions/35207515
                $type= "content";
                $sub_type= "text";
            }
            else {
                confess "Do not know what to do with $line";
            }
            if ($type eq "cond") {

                # normalize conditional lines
                $line= $flat;
                $last_cond= $line_info;
            }
        }
        $line =~ s/\n?\z/\n/;

        # Later arms can replace the strings in a condition frame.
        %$line_info= (
            cond           => [ map { [@$_] } @cond ],
            type           => $type,
            sub_type       => $sub_type,
            raw            => $raw,
            flat           => $flat,
            line           => $line,
            level          => $level,
            source         => $self->{parse_source},
            start_line_num => $start_line_num,
            n_lines        => $line_num - $start_line_num,
        );

        push @lines, $line_info;
        if ($do_pop) {
            $line_info->{inner_lines}=
                $line_info->start_line_num - $cond_line[-1]->start_line_num;
            pop @cond;
            pop @cond_line;
        }
        if ($type eq "content" and $cb) {
            $cb->($self, $lines[-1]);
        }
    }
    if (@cond_line) {
        my $msg= "Unterminated conditional block starting line "
            . $cond_line[-1]->start_line_num();
        $msg .=
            " with last conditional operation at line "
            . $last_cond->start_line_num()
            if $cond_line[-1] != $last_cond;
        confess $msg;
    }
    $self->{lines}= \@lines;
    return \@lines;
}

# returns the last lines we parsed.
sub lines { $_[0]->{lines} }

# assuming a line looks like an embed.fnc entry parse it
# and normalize it, and create an EmbedLine object from it.
sub tidy_embed_fnc_entry {
    my ($self, $line_data)= @_;
    my $line= $line_data->{line};

    return $line if $line =~ /^\s*:/;    # Don't tidy comments
    return $line unless $line_data->{type} eq "content";    # Nor #if-like
    return $line unless $line =~ /\|/;                      # Nor non-entries

    $line =~ s/\s*\\\n/ /g;    # Embedded \n to blank
    $line =~ s/\s+\z//;        # No trailing white space
    ($line)= expand($line);    # No tabs

    # Remove any assertions, and save them.  This must be done before the
    # split because the assertions can contain '|'
    $line =~ s/ \s* \b ( assert \s* \( .* ) \z //x;
    my $assertions= $1;

    # Split into fields
    my ($flags, $ret, $name, @args)= split /\s*\|\s*/, $line;

    # Sort and remove duplicate flags.  Alpha flags are sorted first
    my %flag_seen;
    $flags= join "", grep !$flag_seen{$_}++, sort {
        my $a_is_word= $a =~ /\w/;
        my $b_is_word= $b =~ /\w/;
        return $a cmp $b if $a_is_word == $b_is_word;
        return -1        if $a_is_word;
        return 1;
    } split //, $flags;

    if ($flags eq "#") {    # Could be an attempt at a conditional
        die "Not allowed to use only '#' for flags"
            . "in 'embed.fnc' at line $line_data->{start_line_num}";
    }

    if (!$flags) {
        die "Missing flags in function definition"
            . " in 'embed.fnc' at line $line_data->{start_line_num}\n"
            . "Did you a forget a line continuation on the previous line?\n";
    }

    # Normalize the return type and arguments
    for ($ret, @args) {
        s/(\w)\*/$1 */g;
        s/\*\s+(\w)/*$1/g;
        s/\*const/* const/g;
    }

    # Start the output; right justify
    my $head= sprintf "%-8s|%-7s", $flags, $ret;
    $head .= sprintf "|%*s", -(31 - length($head)), $name;

    # Start first argument on next line if $head already extends too far to
    # the right
    if (@args and length($head) > 32) {
        $head .= "\\\n";
        $head .= " " x 32;
    }

    # Add each argument on a separate line
    foreach my $ix (0 .. $#args) {
        my $arg= $args[$ix];
        $head .= "|$arg";
        $head .= "\\\n" . (" " x 32) if $ix < $#args;
    }

    my @assertions;
    if ($assertions) {

        # Put each assertion into a separate array element
        @assertions= split / \s* assert \s* \( /x, $assertions;
        shift @assertions;    # The split leaves an empty first element

        # Trim each assertion, including any trailing semicolon
        foreach my $this_assertion (@assertions) {
            $this_assertion =~ s/ ^ \s+  //x;
            $this_assertion =~ s/ \s+ \z //x;
            $this_assertion =~ s/ ; \z   //x;

            # Restore split delimitter
            $this_assertion= "assert($this_assertion";

            # Each assertion is on a separate line (for now, anyway)
            $head .= "\\\n" . (" " x 32);
            $head .= $this_assertion;
        }
    }

    $line= $head . "\n";

    # Make all lines in this entry the same length; minimum 72
    if ($line =~ /\\\n/) {
        my @lines= split /\s*\\\n/, $line;
        my $len= length($lines[0]);
        $len < length($_) and $len= length($_) for @lines;
        $len= int(($len + 7) / 8) * 8;
        $len= 72 if $len < 72;
        $line= join("\\\n",
            (map { sprintf "%*s", -$len, $_ } @lines[ 0 .. $#lines - 1 ]),
            $lines[-1]);
    }

    ($line)= unexpand($line);    # Back to using tabs

    $line_data->{embed}= EmbedLine->new(
        flags          => $flags,
        return_type    => $ret,
        name           => $name,
        args           => \@args,
        assertions     => \@assertions,
        start_line_num => $line_data->{start_line_num},
    );

    $line =~ s/\s+\z/\n/;
    $line_data->{line}= $line;
    return $line;
}

# line up the text in a multiline string by a given $fragment
# of text, inserting whitespace in front or behind the $fragment
# to get the text to line up. Returns the text. This is wrapped
# by line_up() and is used to wrap long conditions and comments
# in the generated code.
sub _line_up_frag {
    my ($self, $str, $fragment)= @_;
    die "has tabs?!" if $str =~ /\t/;
    my @lines= split /\n/, $str;
    my $changed= 1;
    while ($changed) {
        $changed= 0;
        foreach my $ix (0 .. $#lines - 1) {
            my $f_index= 0;
            my $n_index= 0;
            while (1) {
                $f_index= index($lines[$ix],       $fragment, $f_index);
                $n_index= index($lines[ $ix + 1 ], $fragment, $n_index);
                if ($f_index == -1 or $n_index == -1) {
                    last;
                }
                if ($f_index < $n_index) {
                    my $f_idx= $f_index;
                    $f_idx-- while substr($lines[$ix], $f_idx, 1) ne " ";
                    substr($lines[$ix], $f_idx, 0, " " x ($n_index - $f_index));
                    $changed++;
                    last;
                }
                elsif ($n_index < $f_index) {
                    my $n_idx= $n_index;
                    $n_idx-- while substr($lines[ $ix + 1 ], $n_idx, 1) ne " ";
                    substr($lines[ $ix + 1 ],
                        $n_idx, 0, " " x ($f_index - $n_index));
                    $changed++;
                    last;
                }
                $f_index++;
                $n_index++;
            }
        }
    }
    my $ret= join "", map { "$_\n" } @lines;
    return $ret;
}

sub _fixup_indent {
    my ($self, $line)= @_;
    my @lines= split /\n/, $line;
    if ($lines[0] =~ /^(#\s*\w+(?:\s*\/\*)?\s)(\s+)/) {
        my $first_left_len= length $1;

        while (1) {
            my $ok= 1;
            for (@lines) {
                /^.{$first_left_len} /
                    or do { $ok= 0; last; };
            }
            if ($ok) {
                s/^(.{$first_left_len}) /$1/ for @lines;
            }
            else {
                last;
            }
        }
    }

    if ($lines[0] =~ /^(#\s*\w+\s+)\(/) {
        my $len= length($1);
        for my $idx (1 .. $#lines) {
            $lines[$idx] =~ s/^([ ]{$len})(\s+)(\()/$1$3$2/;
        }
    }
    my $ret= join "", map { "$_\n" } @lines;
    return $ret;
}

# this is the workhorse for _break_line_at_op().
sub __break_line_at_op {
    my ($self, $limit, $line, $blank_prefix)= @_;
    my @lines= ("");
    while (length $line) {
        my $part;
        if ($line =~ s/^(.*?(?:\|\||&&)\s+)//) {
            $part= $1;
        }
        else {
            $part= $line;
            $line= "";
        }
        if (length($lines[-1]) + length($part) < $limit) {
            $lines[-1] .= $part;
        }
        else {
            push @lines, $blank_prefix . $part;
        }
    }
    return \@lines;
}

# Break a condition line into parts, while trying to keep the last
# token on each line being an operator like || or && or ? or : We try
# to keep each line at $limit characters, however, we also try to
# ensure that each line has the same number of operators on it such
# that across all the lines there are only two counts of operators (eg,
# we either way each line to have two operators on it, or 0, or 1 or 0,
# or 2 or 1, and so on.) If we cannot meet this requirement we reduce
# the limit by 1 and try again, until we meet the objective, or the
# limit ends up at 70 chars or less.
sub _break_line_at_op {
    my ($self, $limit, $line, $blank_prefix)= @_;
    my $lines;
    while (1) {
        $lines= $self->__break_line_at_op($limit, $line, $blank_prefix);
        my %op_counts;
        foreach my $line_idx (0 .. $#$lines) {
            my $line= $lines->[$line_idx];
            my $count= 0;
            $count++ while $line =~ /(\|\||&&|\?|:)/g;
            $op_counts{$count}++;

        }
        if ($limit <= $self->{min_break_width} || keys(%op_counts) <= 2) {
            last;
        }
        $limit--;
    }

    s/\s*\z/\n/ for @$lines;
    return join "", @$lines;
}

sub _max {    # cant use Scalar::Util so we roll our own
    my $max= shift;
    $max < $_ and $max= $_ for @_;
    return $max;
}

# take a condition, split into $type and $rest
# wrap it, and try to line up operators and defined() functions
# that it contains. This is rather horrible code, but it does a
# reasonable job applying the heuristics we need to lay our the
# conditions in a reasonable way.
sub _wrap_and_line_up_cond {
    my ($self, $type, $rest)= @_;

    my $limit= $self->{max_width};

    # extract the expression part of the line, and normalize it, we do
    # this here even though it might be duplicative as it is possible
    # that the caller code has munged the expression in some way, and we
    # might want to simplify the expression first. Eg:
    # 'defined(FOO) && (defined(BAR) && defined(BAZ))' should be turned into
    # 'defined(FOO) && defined(BAR) && defined(BAZ)' if possible.
    my $rest_head= "";
    my $rest_tail= "";
    if ($type =~ /^#\s*else\b/ && $rest =~ s!\A(if\s+)!!) {
        $rest_head= $1;
    }
    if (   $rest =~ s!$quoted_pat(*SKIP)(*F)|(\s*/\*.*?\*/)\s*\z!!
        || $rest =~ s!(\s*\*/\s*)\z!!)
    {
        $rest_tail= $1;
    }
    if ($rest ne "") {
        $rest= $self->tidy_cond($rest);
        $rest= $rest_head . $rest . $rest_tail;
    }

    my $l= length($type);
    my $line= $type;
    $line .= $rest if length($rest);
    my $blank_prefix= " " x $l;

    # at this point we have a single line with the entire expression on it
    # if it fits on one line we are done, we can return it right away.
    # Wrapping treats these fragments as layout hints. They can also be
    # part of a character constant's value.
    if (length($line) <= $limit || grep /\s|defined|\|\||&&|[?:]/,
        $rest =~ /$quoted_pat/g)
    {
        $line =~ s/\s*\z/\n/;
        return $line;
    }
    my $rest_copy= $rest;
    my @fragments;
    my $op_pat= qr/(?:\|\||&&|[?:])/;

    # does the $rest contain a parenthesized group? If it does then
    # there are a mixture of different ops being used, as if it was all
    # the same opcode there would not be a parenthesized group.
    # If it does then we handle it differently, and try to put the
    # different parts of the expression on their own line.
    if ($rest_copy =~ /$op_pat\s*\(/) {
        my @parts;
        while (length $rest_copy) {
            if ($rest_copy =~ s/^(.*?$op_pat)(\s*!?\()/$2/) {
                push @parts, $1;
            }
            else {
                #$rest_copy=~s/^\s+//;
                push @parts, $rest_copy;
                last;
            }
        }
        $parts[0]= $type . $parts[0];
        $parts[$_]= $blank_prefix . $parts[$_] for 1 .. $#parts;
        foreach my $line (@parts) {
            if (length($line) > $limit) {
                $line= $self->_break_line_at_op($limit, $line, $blank_prefix);
            }
        }
        s/\s*\z/\n/ for @parts;
        $line= join "", @parts;
        @fragments= ("defined", "||");
    }
    else {
        # the expression consists of just one opcode type, so we can use
        # simpler logic to break it apart with the objective of ensuring
        # that the lines are similarly formed with trailing operators on
        # each line but the last.
        @fragments= ("||", "defined");
        $line= $self->_break_line_at_op($limit, $type . $rest, $blank_prefix);
    }

    # try to line up the text on different lines. We stop after
    # the first $fragment that modifies the text. The order
    # of fragments we try is determined above based on the type
    # of condition this is.
    my $pre_line= $line;
    foreach my $fragment (@fragments) {
        $line= $self->_line_up_frag($line, $fragment);
        last if $line ne $pre_line;
    }

    # if we have lined up by "defined" in _line_up_frag()
    # then we may have " ||        defined(...)" type expressions
    # convert these to "        || defined(...)" as it looks better.
    $line =~ s/( )(\|\||&&|[()?:])([ ]{2,})(!?defined)/$3$2$1$4/g;
    $line =~ s/(\|\||&&|[()?:])[ ]{10,}/$1 /g;

    # add back the line continuations. this is all pretty inefficient,
    # but it works nicely.
    my @lines= split /\n/, $line;
    my $last= pop @lines;
    my $max_len= _max(map { length $_ } @lines);
    $_= sprintf "%*s \\\n", -$max_len, $_ for @lines;
    $last .= "\n";

    $line= join "", @lines, $last;

    # remove line continuations that are inside of a comment,
    # we may have a variable number of lines of the expression
    # or parts of lines of the expression in a comment, so
    # we do this last.
    $line =~ s!$quoted_pat(*SKIP)(*F)|/\*(.*?)\*/
              !"/*" . _strip_line_cont($1) . "*/"!xsge;

    return $self->_fixup_indent($line);
}

#remove line continuations from the argument.
sub _strip_line_cont {
    my ($string)= @_;
    $string =~ s/\s*\\\n/\n/g;
    return $string;
}

sub _condition_comment {
    my ($self, $frame)= @_;
    my $text= $self->tidy_cond(join " && ", map { "($_)" } @$frame);

    # A C comment ends at */ even when it appears in a quoted constant.
    # Break both delimiters to avoid nested-comment warnings as well.
    $text =~ s{(?<=/)(?=\*)|(?<=\*)(?=/)}{ }g;
    return $text;
}

# Takes an array of HeaderLines objects produced by parse_fh()
# or by group_content(), and turn it into a string.
sub lines_as_str {
    my ($self, $lines, $post_process_content)= @_;
    $lines ||= $self->{lines};
    my $ret= "";
    $post_process_content ||= $self->{post_process_content};
    my $filter= $self->{filter_content};
    my $last_line= "";

    #warn $self->dd($lines);
    foreach my $line_data (@$lines) {
        my $line= $line_data->{line};
        my $is_define= $line_data->is_define();
        if (   $line_data->{type} ne "content"
            or $line_data->{sub_type} ne "text"
            or $is_define)
        {
            my $level= $line_data->{level};
            my $ind= $self->indent_chars($level);

            if ($self->{indent_define} and $self->{hug_define} and $is_define) {
                $line =~ s/^\s*#(\s*)/$ind#/;
            }
            elsif (!$is_define or $self->{indent_define}) {
                $line =~ s/^\s*#(\s*)/#$ind/;
            }
        }
        if ($line_data->{type} eq "cond") {
            my $add_commented_expr_after= $self->{add_commented_expr_after};
            if ($line_data->{sub_type} =~ /#(?:else|endif)/) {
                my $cond_txt= $self->_condition_comment($line_data->{cond}[-1]);
                $cond_txt= "if $cond_txt" if $line_data->{sub_type} eq "#else";
                $line =~ s!\s*\z! /* $cond_txt */\n!
                    if ($line_data->{inner_lines} || 0) >=
                    $add_commented_expr_after;
            }
            elsif ($line_data->{sub_type} eq "#elif") {
                my $last_frame= $line_data->{cond}[-1];
                my $cond_txt= $self->_condition_comment(
                    [ @$last_frame[ 0 .. ($#$last_frame - 1) ] ]);
                $line =~ s!\s*\z! /* && $cond_txt */\n!
                    if ($line_data->{inner_lines} || 0) >=
                    $add_commented_expr_after;
            }
        }
        $line =~ s/\s*\z/\n/;
        if ($last_line eq "\n" and $line eq "\n") {
            next;
        }
        $last_line= $line;
        if ($line_data->{type} eq "cond") {
            $line =~ m!(^\s*#\s*\w+[ ]*)([^/].*?\s*)?(/\*.*)?\n\z!
                or die "Failed to split cond line: $line";
            my ($type, $cond, $comment)= ($1, $2, $3);
            $comment //= "";
            $cond    //= "";
            my $new_line;
            if (!length($cond) and $comment) {
                $comment =~ s!^(/\*\s+)!!
                    and $type .= $1;
            }

            $line= $self->_wrap_and_line_up_cond($type, $cond . $comment);
        }

        # Give render hooks the formatted text without replacing the input
        # that a later render will use to wrap and annotate directives.
        local $line_data->{line}= $line;
        if ($post_process_content and $line_data->{type} eq "content") {
            $post_process_content->($self, $line_data);
        }

        # A grouped line may have a different position from the source line
        # that the filter already selected.
        if (
                $filter
            and $line_data->is_content
            and ( !$line_data->{content_filter}
                || $filter != $line_data->{content_filter})
        ) {
            $filter->($self, $line_data) or next;
        }
        $ret .= $line_data->{line};
    }
    return $ret;
}

# recursively extract the && expressions from a parse tree,
# returning the result as strings.
# if $node is not a '&&' op then it returns $node as a string,
# otherwise it returns the string form of the arguments to the
# '&&' op, recursively flattening any '&&' nodes that it might
# contain.
sub _and_clauses {
    my ($self, $node)= @_;

    my @ret;
    if (@$node < 3 or $node->[0] ne "&&") {
        return $self->_pt_as_str($node);
    }
    foreach my $idx (1 .. $#$node) {
        push @ret, $self->_and_clauses($node->[$idx]);
    }
    return @ret;
}

# takes a HeaderLine "cond" AoA and flattens it into
# a single expression, and then extracts all the and clauses
# it contains. Thus [['defined(A)'],['defined(B)']] and
# [['defined(A) && defined(B)']], end up as ['defined(A)','defined(B)']
sub _flatten_cond {
    my ($self, $cond_ary)= @_;

    my $expr= join " && ", map {
        map { "($_)" }
            @$_
    } @$cond_ary;
    return [] unless $expr;

    my $clauses= $self->{_flattened_conds}{$expr} //= do {
        my $tree= $self->parse_expr($expr);
        my %seen;
        [ grep { !$seen{$_}++ } $self->_and_clauses($tree) ];
    };

    # Grouping can sort the returned clauses in place.
    return [@$clauses];
}

# Find the best path into a tree of conditions, such that
# we reuse the maximum number of existing branches. Returning
# two arrays, the first contain the parts of $cond_array that
# make up the best path, in the best path order, and a second array
# with the remaining items in the initial order they were provided.
# Thus if we have previously stored only the path "A", "B", "C"
# into the tree, and want to find the best path for
# ["E","D","C","B","A"] we should return: ["A","B","C"],["E","D"],
#
# This is used to reduce the number of conditions in the grouped content,
# and is especially helpful with dealing with DEBUGGING related
# functionality. It is coupled with careful control over the order
# that we add paths and conditions to the tree.
sub _best_path {
    my ($self, $tree_node, $cond_array, @path)= @_;
    my $best= \@path;
    my $rest= $cond_array;
    foreach my $cond (@$cond_array) {
        if ($tree_node->{$cond}) {
            my ($new_best, $new_rest)=
                $self->_best_path($tree_node->{$cond},
                [ grep $_ ne $cond, @$cond_array ],
                @path, $cond);
            if (@$new_best > @$best) {
                ($best, $rest)= ($new_best, $new_rest);
            }
        }
    }
    if (@$best == @path) {
        foreach my $cond (@$cond_array) {
            my $not_cond= $self->_negate_cond($cond);
            if ($tree_node->{$not_cond}) {
                $best= [ @path, $cond ];
                $rest= [ grep $_ ne $cond, @$cond_array ];
                last;
            }
        }
    }
    return ($best, $rest);
}

sub _guard_for_reduction {
    my ($self, $condition)= @_;

    # Keep the parsed guard independent of any particular set of assumptions.
    return $self->{_reduction_guards}{$condition} //= do {
        my $tree= $self->parse_expr($condition);
        my $macro_expr=
            $self->{has_macro_operand} ? $self->{original_expr} : undef;
        [ $tree, $macro_expr ];
    };
}

# Return a guard with known defined() tests substituted and Boolean
# constants folded. A result of 0 or 1 settles the visibility.
sub HeaderLine::reduce_conds {
    my ($self, $pattern, $values, $parser)= @_;
    return '1' unless @{ $self->{cond} };

    $parser //= HeaderParser->new();

    # Match whole defined() tests with one pattern for the reduction.
    $pattern= qr/\A(?:$pattern)\z/;
    my @clauses;
    for my $frame (@{ $self->{cond} }) {
        for my $condition (@$frame) {
            my ($tree, $macro_expr)=
                @{ $parser->_guard_for_reduction($condition) };
            if (defined $macro_expr) {

                # Normal mode assumes macro operands expand to simple
                # values, as tidy_cond() does, so the parsed tree can settle
                # the guard.
                if (!$parser->{paranoid}) {
                    my $reduced= _reduce_cond_tree($tree, $pattern, $values, 1);
                    return '0' if _is_literal($reduced, '0');
                    next       if _is_literal($reduced, '1');
                }

                # Substitute whole defined() tests while keeping the
                # original grouping and unexpanded macro tokens.
                $macro_expr =~ s{
                    $quoted_pat(*SKIP)(*F)|\bdefined\(\w+\)
                }{
                    my $term= $&;
                    $term =~ $pattern ? $values->{$1} : $term;
                }gex;
                push @clauses, $macro_expr;
                next;
            }
            my $reduced= _reduce_cond_tree($tree, $pattern, $values, 1);
            return '0' if _is_literal($reduced, '0');
            push @clauses, $reduced unless _is_literal($reduced, '1');
        }
    }

    return '1' unless @clauses;
    if (@clauses == 1) {
        return
            ref($clauses[0]) ? $parser->_pt_as_str($clauses[0]) : $clauses[0];
    }
    return join " && ",
        map { ref($_) ? $parser->_pt_as_str($_, "&&", 1) : "( $_ )" } @clauses;
}

sub _is_literal {
    my ($node, $value)= @_;
    return @$node == 1 && $node->[0] eq $value;
}

sub _reduce_cond_tree {
    my ($node, $pattern, $values, $truth_only)= @_;
    my ($op, @args)= @$node;

    if (!@args) {
        return [ $values->{$1} ]
            if $op =~ /^defined\(/
            && $op =~ $pattern;
        return $node;
    }
    if ($op eq '?') {
        my ($test, $yes, $no)= @{ $args[0] };
        my $known= _reduce_cond_tree($test, $pattern, $values, 1);
        if ($truth_only) {
            return _reduce_cond_tree($yes, $pattern, $values, 1)
                if _is_literal($known, '1');
            return _reduce_cond_tree($no, $pattern, $values, 1)
                if _is_literal($known, '0');
        }

        # A ternary can change the signedness of the selected value when an
        # enclosing operator needs its value rather than just its truth.
        return [
            $op, [
                $known,
                _reduce_cond_tree($yes, $pattern, $values, 0),
                _reduce_cond_tree($no,  $pattern, $values, 0),
            ] ];
    }

    my $logical= $logicalop{$op};
    @args=
        map { _reduce_cond_tree($_, $pattern, $values, $logical || $op eq '!') }
        @args;

    if ($op eq '!') {
        return ['1'] if _is_literal($args[0], '0');
        return ['0'] if _is_literal($args[0], '1');
    }

    if ($cmpop{$op} && !grep { @$_ != 1 || $_->[0] !~ /\A[01]\z/ } @args) {
        my ($left, $right)= map { $_->[0] } @args;

        # A false Perl comparison stringifies to an empty string.
        my @bool= (0, 1);

        return [ $bool[ $left == $right ] ] if $op eq '==';
        return [ $bool[ $left != $right ] ] if $op eq '!=';
        return [ $bool[ $left < $right ] ]  if $op eq '<';
        return [ $bool[ $left > $right ] ]  if $op eq '>';
        return [ $bool[ $left <= $right ] ] if $op eq '<=';
        return [ $bool[ $left >= $right ] ] if $op eq '>=';
    }

    if ($logical) {
        my ($decisive, $identity)= $op eq '&&' ? ('0', '1') : ('1', '0');
        return [$decisive] if grep { _is_literal($_, $decisive) } @args;

        my @remaining= grep { !_is_literal($_, $identity) } @args;
        return [$identity] unless @remaining;

        # A single operand still needs the operator's 0-or-1 conversion
        # when this result is used in arithmetic or a comparison.
        return $remaining[0] if @remaining == 1 && $truth_only;
        @args= @remaining    if @remaining > 1;
    }
    return [ $op, @args ];
}

# This builds a group content tree from a set of lines. each content line in
# the original file is added to the file based on the conditions that apply to
# the content.
#
# The tree is made up of nested HoH's with keys in the HoH being normalized
# clauses from the {cond} data in the HeaderLine objects.
#
# Care is taken to minimize the number of pathways and to reorder clauses to
# reuse existing pathways and minimize the total number of conditions in the
# file.
#
# The '' key of a hash contains an array of the lines that are part of the
# condition that lead to that key. Thus lines with no conditions are in
# @{$tree{''}}, lines with the condition "defined(A) && defined(B)" would be
# in $tree{"defined(A)"}{"defined(B)"}{""}.
#
# The result of this sub is normally passed into __recurse_group_content_tree()
# which converts it back into a set of HeaderLine objects.
#
sub _build_group_content_tree {
    my ($self, $lines)= @_;
    my %seen_normal;
    my @ordered_paths;
    foreach my $line_data (@$lines) {
        my $cond_frames= $line_data->{cond};
        my @guards= map { @$_ } @$cond_frames;
        if (grep { $self->_ordered_guard($_) } @guards) {

            # A skipped directive suppresses macro expansion. Preserve the
            # evaluation order and the directive boundaries for this path.
            push @ordered_paths, [ $line_data, @guards ];
            next;
        }
        my $cond_frame= $self->_flatten_cond($cond_frames);
        my $flat_merged= join " && ", map "($_)", @$cond_frame;
        my $normalized;
        if (@$cond_frame) {
            $normalized= $self->tidy_cond($flat_merged);
        }
        else {
            $normalized= $flat_merged;    # empty string
        }
        push @{ $seen_normal{$normalized} }, $line_data;
    }
    my @debugging;
    my @non_debugging;
    foreach my $key (keys %seen_normal) {
        if ($key =~ /DEBUGGING/) {
            push @debugging, $key;
        }
        else {
            push @non_debugging, $key;
        }
    }
    @non_debugging=
        sort { length($a) <=> length($b) || $a cmp $b } @non_debugging;
    @debugging= sort { length($b) <=> length($a) || $a cmp $b } @debugging;
    my %tree;
    foreach my $normal_expr (@non_debugging, @debugging) {
        my $all_line_data= $seen_normal{$normal_expr};

        my $cond_frame=
            (length $normal_expr)
            ? $self->_flatten_cond([ [$normal_expr] ])
            : [];
        @$cond_frame= $self->_sort_terms(@$cond_frame);
        my $node= \%tree;
        my ($best, $rest)= $self->_best_path($node, $cond_frame);
        die sprintf "Woah: %d %d %d", 0 + @$best, 0 + @$rest, 0 + @$cond_frame
            unless @$best + @$rest == @$cond_frame;

        foreach my $cond (@$best, @$rest) {
            $node= $node->{$cond} ||= {};
        }
        push @{ $node->{''} }, @$all_line_data;
    }
    for my $path (@ordered_paths) {
        my ($line_data, @guards)= @$path;
        my $node= \%tree;
        for my $guard (@guards) {
            $node= $node->{$guard} ||= {};
        }
        push @{ $node->{''} }, $line_data;
    }

    warn $self->dd(\%tree) if $self->{debug};
    $self->{tree}= \%tree;
    return \%tree;
}

sub _recurse_group_content_tree {
    my ($self, $node, @path)= @_;

    my @ret;
    local $self->{rgct_ret}= \@ret;
    local $self->{line_by_depth}= [];

    $self->__recurse_group_content_tree($node, @path);
    return \@ret;
}

# convert a tree of conditions constructed by _build_group_content_tree()
# and turn it into a set of HeaderLines that represents it. Performs the
# appropriate sets required to reconstitute an if/elif/elif/else sequence
# by calling _handle_else().
sub __recurse_group_content_tree {
    my ($self, $node, @path)= @_;
    my $depth= 0 + @path;
    my $ind= $self->indent_chars($depth);
    my $ret= $self->{rgct_ret};
    if ($node->{''}) {
        if (my $cb= $self->{post_process_grouped_content}) {
            $cb->($self, $node->{''}, \@path);
        }
        if (my $cb= $self->{post_process_content}) {
            $cb->($self, $_, \@path) for @{ $node->{''} };
        }
        push @$ret, map {
            HeaderLine->new(
                %$_,
                cond           => [@path],
                content_filter => $self->{active_content_filter},
                level          => $depth,
                start_line_num => 0 + @$ret
            )
        } @{ $node->{''} };
    }

    my %emitted;
    foreach my $key (
        map  { $_->[0] }
        sort { $a->[1] cmp $b->[1] || $a->[0] cmp $b->[0] }
        map  { [ $_, lc($_) =~ s/[^A-Za-z0-9]+//gr ] } keys %$node
    ) {
        next unless length $key;    # ignore payload
        next if $emitted{$key};
        my $expr= $key;
        my $not= $self->_negate_cond($expr);

        # Two spellings of a negated guard may both have this same
        # opposite. Pair only the spelling that negates back to this key.
        my $has_else=
               $node->{$not}
            && !$emitted{$not}
            && $self->_negate_cond($not) eq $expr;
        if ($not !~ /^!/ and $has_else) {
            next;
        }
        my $kid= $node->{$expr};
        while (!$has_else and keys(%$kid) == 1 and !$kid->{''}) {
            my ($kid_key)= keys(%$kid);
            last
                if $self->_ordered_guard($expr)
                or $self->_ordered_guard($kid_key);
            my $merged= $self->tidy_cond("($expr) && ($kid_key)");

            # A sibling already using this guard owns its own else arm.
            last if $merged ne $key && $node->{$merged};
            $expr= $merged;
            $kid= $kid->{$kid_key};
            my $new_not= $self->_negate_cond($expr);
            if ($node->{$new_not} && !$emitted{$new_not}) {
                $not= $new_not;
                $has_else= 1;
            }
        }
        my $raw= "#${ind}if $expr\n";
        my $hl= HeaderLine->new(
            type           => "cond",
            sub_type       => "#if",
            raw            => $raw,
            line           => $raw,
            level          => $depth,
            cond           => [ @path, [$expr] ],
            start_line_num => 0 + @$ret,
        );
        $self->{line_by_depth}[$depth]= 0 + @$ret;
        $emitted{$key}= 1;
        push @$ret, $hl;
        $self->__recurse_group_content_tree($kid, @path, [$expr]);
        if ($has_else) {
            $emitted{$not}= 1;
            $self->_handle_else($not, $node->{$not}, $ind, $depth, @path,
                [$not]);
        }

        # and finally the #endif

        $raw= "#${ind}endif\n";

        # we need to extract the condition information from the last line in @ret,
        # as we don't know which condition we are ending here. It could be an elsif
        # from deep in the parse tree for instance.
        # So we need to extract the last frame from the cond structure in the last
        # line-info in @ret.
        # BUT if this last line is itself an #endif, then we need to take the second
        # to last line instead, as the endif would have "popped" that frame off the
        # condition stack.
        my $last_ret= $ret->[-1];
        my $idx=
            ($last_ret->{type} eq "cond" && $last_ret->{sub_type} eq "#endif")
            ? -2
            : -1;
        my $end_line= HeaderLine->new(
            type           => "cond",
            sub_type       => "#endif",
            raw            => $raw,
            line           => $raw,
            level          => $depth,
            cond           => [ @path, $last_ret->{cond}[$idx] ],
            start_line_num => 0 + @$ret,
            inner_lines    => @$ret - $self->{line_by_depth}[$depth],
        );
        undef $self->{line_by_depth}[$depth];
        push @$ret, $end_line;
    }
    return $ret;
}

# this handles the specific case of an else clause, detecting
# when an elif can be constructed, may recursively call itself
# to deal with if/elif/elif/else chains. Calls back into
# __recurse_group_content_tree().
sub _handle_else {
    my ($self, $not, $kid, $ind, $depth, @path)= @_;

    # extract the first 3 keys - from this we can detect
    # which of the three scenarios we have to handle.
    my ($k1, $k2, $k3)=
        sort { length($a) <=> length($b) || $a cmp $b } keys %$kid;
    my $not_k1;
    if (length($k1) and defined($k2) and !defined($k3)) {

        # if we do not have a payload (length($k1)) and we have exactly
        # two keys (defined($k2) and !defined($k3)) we need to compute
        # the inverse of $k1, which we will use later.
        $not_k1= $self->_negate_cond($k1);
    }
    my $ret= $self->{rgct_ret};
    if (length($k1) and !defined($k2)) {

        # only one child, no payload -> elsif $k1
        my $sub_expr;
        do {
            $sub_expr=
                !defined($sub_expr)
                ? $k1
                : $self->tidy_cond("($sub_expr) && ($k1)");
            $kid= $kid->{$k1};
            ($k1, $k2)=
                sort { length($a) <=> length($b) || $a cmp $b } keys %$kid;
        } while length($k1)
            and !defined($k2)
            and !$self->_ordered_guard($sub_expr)
            and !$self->_ordered_guard($k1);

        my $raw= "#${ind}elif $sub_expr\n";
        $path[-1]= [ @{ $path[-1] }, $sub_expr ];
        my $hl= HeaderLine->new(
            type           => "cond",
            sub_type       => "#elif",
            raw            => $raw,
            line           => $raw,
            level          => $depth,
            cond           => [ map { [@$_] } @path ],
            start_line_num => 0 + @$ret,
            inner_lines    => @$ret - $self->{line_by_depth}[$depth],
        );
        $self->{line_by_depth}[$depth]= 0 + @$ret;
        push @$ret, $hl;
        $self->__recurse_group_content_tree($kid, @path);
    }
    elsif (defined($not_k1) and $not_k1 eq $k2) {

        # two children which are complementary, no payload -> elif $k1 else..
        my $raw= "#${ind}elif $k1\n";

        my $prior_clauses= $path[-1];
        $path[-1]= [ @$prior_clauses, $k1 ];
        my $hl= HeaderLine->new(
            type           => "cond",
            sub_type       => "#elif",
            raw            => $raw,
            line           => $raw,
            level          => $depth,
            cond           => [ map { [@$_] } @path ],
            start_line_num => 0 + @$ret,
            inner_lines    => @$ret - $self->{line_by_depth}[$depth],
        );
        $self->{line_by_depth}[$depth]= 0 + @$ret;
        push @$ret, $hl;
        $self->__recurse_group_content_tree($kid->{$k1}, @path);
        $path[-1]= [ @$prior_clauses, $k2 ];
        $self->_handle_else($k2, $kid->{$k2}, $ind, $depth, @path);
    }
    else {
        # payload, 3+ children, or 2 which are not complementary -> else
        my $raw= "#${ind}else\n";
        my $hl= HeaderLine->new(
            type           => "cond",
            sub_type       => "#else",
            raw            => $raw,
            line           => $raw,
            level          => $depth,
            cond           => [ map { [@$_] } @path ],
            start_line_num => 0 + @$ret,
            inner_lines    => @$ret - $self->{line_by_depth}[$depth],
        );
        $self->{line_by_depth}[$depth]= 0 + @$ret;
        push @$ret, $hl;
        $self->__recurse_group_content_tree($kid, @path);
    }
    return $ret;
}

sub _macro_order_matters {
    my ($self, $lines)= @_;
    my %changed;
    my @guarded;
    my $unknown_changes;

    for my $line (@$lines) {
        next unless $line->is_content;
        my $type= $line->sub_type // "";
        if ($type eq "#include" || $type eq "#pragma") {
            $unknown_changes= 1;
        }
        elsif ($type eq "#define" || $type eq "#undef") {
            if (($line->flat // "") =~
                /^#(?:define|undef)\s+([A-Za-z_]\w*)(?=\s|\(|\z)/a)
            {
                push @{ $changed{$1} }, $line;
            }
            else {
                # A universal character name can be part of a macro name.
                # Keep the write in order when we cannot identify its target.
                $unknown_changes= 1;
            }
        }
        push @guarded, $line->cond if @{ $line->cond };
    }

    # An untracked write can affect any guard.
    return scalar @guarded if $unknown_changes;
    return 0 unless %changed && @guarded;

    # Competing writes can change the final macro definition even when
    # no guard in this input reads it.
    for my $writes (values %changed) {
        next unless @$writes > 1;

        my @prior;

        for my $write (@$writes) {
            my %stable;
            $self->_record_stable_tests($_, \%changed, \%stable)
                for map { @$_ } @{ $write->cond };

            for my $pair (@prior) {
                my ($earlier, $earlier_stable)= @$pair;
                next if $earlier->flat eq $write->flat;

                # Either write's stable terms can rule out the other.
                return 1
                    if _guards_may_hold(\%stable,        $earlier)
                    && _guards_may_hold($earlier_stable, $write);
            }
            push @prior, [ $write, \%stable ];
        }
    }

    for my $frames (@guarded) {
        my %prior;
        for my $guard (map { @$_ } @$frames) {

            # A macro expansion can use names absent from the guard's text.
            my $normalized= $self->tidy_cond($guard);
            return 1 if $self->{_macro_operand_cache}{$normalized};

            for my $name ($guard =~ /\bdefined\((\w+)\)/g) {
                for my $write (@{ $changed{$name} || [] }) {
                    return 1 if _guards_may_hold(\%prior, $write);
                }
            }

            # An earlier test of an unmodified macro can establish that
            # this guard and a later write run in disjoint configurations.
            $self->_record_stable_tests($guard, \%changed, \%prior);
        }
    }
    return 0;
}

sub _record_stable_tests {
    my ($self, $guard, $changed, $stable)= @_;
    my $normalized= $self->tidy_cond($guard);
    return if $self->{_macro_operand_cache}{$normalized};

    for my $term (@{ $self->_flatten_cond([ [$normalized] ]) }) {
        if ($term =~ /\A(!?)defined\((\w+)\)\z/ && !$changed->{$2}) {
            $stable->{$2}= $1 eq "!" ? '0' : '1';
        }
    }
}

sub _guards_may_hold {
    my ($stable, $line)= @_;
    return 1 unless %$stable;

    # A condition that still has unresolved terms may be true.
    my $names= join "|", map { quotemeta($_) } sort keys %$stable;
    return $line->reduce_conds(qr/defined\(($names)\)/, $stable) ne '0';
}

sub _keep_source_order {
    my ($self, $lines, $content)= @_;
    my %selected= map { $_ => 1 } @$content;

    # A selection can omit directives that are present in the parsed source.
    # Recover those directives when the supplied lines all come from that parse.
    if ($self->{lines}) {
        my %original= map { $_ => 1 } @{ $self->{lines} };
        if (!grep { !$original{$_} } @$lines) {
            $lines= $self->{lines};
        }
    }

    confess "Macro-dependent grouping needs the original conditional directives"
        unless grep { $_->is_cond } @$lines;

    my $prune= grep { $_->is_content && !$selected{$_} } @$lines;

    # Each frame keeps the last emitted selector in active. Pending selectors
    # can be omitted if there is no more retained content in the frame.
    my (@ret, @frames);

    for my $line (@$lines) {
        if ($line->is_cond) {
            my $type= $line->sub_type;

            if (!$prune) {
                push @ret, HeaderLine->new(%$line);
            }
            elsif ($type eq '#if') {
                push @frames, { pending => [$line] };
            }
            elsif ($type eq '#endif') {
                my $frame= pop @frames;
                if (my $active= $frame->{active}) {

                    # The next selector marks the end of the last retained arm.
                    my $end= $frame->{pending}[0] || $line;

                    push @ret,
                        HeaderLine->new(
                        %$line,
                        cond        => $active->cond,
                        inner_lines => $end->line_num - $active->line_num,
                        );
                }
            }
            else {
                push @{ $frames[-1]{pending} }, $line;
            }
            next;
        }

        next unless $selected{$line};

        my $copy= HeaderLine->new(%$line);
        my @group= ($copy);
        my $path= $copy->cond;

        if (my $cb= $self->{post_process_grouped_content}) {
            $cb->($self, \@group, $path);
        }
        if (my $cb= $self->{post_process_content}) {
            $cb->($self, $_, $path) for @group;
        }
        next unless @group;

        # Keep all selectors leading to a retained arm. An earlier empty
        # arm can prevent a later guard from being evaluated at all.
        for my $frame (@frames) {
            my $pending= $frame->{pending};
            next unless @$pending;
            $frame->{active}= $pending->[-1];
            push @ret, map { HeaderLine->new(%$_) } @$pending;
            @$pending= ();
        }

        $_->{content_filter}= $self->{active_content_filter} for @group;
        push @ret, @group;
    }

    return \@ret;
}

# group the content in lines by the condition that apply to them
# returns a set of lines representing the new structure
sub group_content {
    my ($self, $lines, $filter)= @_;
    $lines  ||= $self->{lines};
    $filter ||= $self->{filter_content};
    local $self->{active_content_filter}= $filter;

    my @content=
        grep { $_->is_content && (!$filter || $filter->($self, $_)) } @$lines;

    # Keep whole directives in source order. Reopening a guard around
    # individual lines could reevaluate it after an update inside the block.
    return $self->_keep_source_order($lines, \@content)
        if $self->_macro_order_matters(\@content);

    my $tree= $self->_build_group_content_tree(\@content);
    return $self->_recurse_group_content_tree($tree);
}

#read a file by name - opens the file and passes the fh into parse_fh().
sub read_file {
    my ($self, $file_name, $callback)= @_;
    $self= $self->new() unless ref $self;
    local $self->{parse_source}= $file_name;
    open my $fh, "<", $file_name
        or confess "Failed to open '$file_name' for read: $!";
    my $lines= $self->parse_fh($fh);
    if ($callback) {
        foreach my $line (@$lines) {
            $callback->($self, $line);
        }
    }
    return $self;
}

# These are utility methods for the HeaderLine objects.
sub HeaderLine::new {
    my ($class, %self)= @_;
    return bless \%self, $class;
}
sub HeaderLine::cond        { $_[0]->{cond} }                             # AoA
sub HeaderLine::type        { $_[0]->{type} }
sub HeaderLine::type_is     { return $_[0]->type eq $_[1] ? 1 : 0 }
sub HeaderLine::sub_type    { $_[0]->{sub_type} }
sub HeaderLine::sub_type_is { return $_[0]->sub_type eq $_[1] ? 1 : 0 }
sub HeaderLine::raw         { $_[0]->{raw} }
sub HeaderLine::flat        { $_[0]->{flat} }
sub HeaderLine::line        { $_[0]->{line} }
sub HeaderLine::level       { $_[0]->{level} }
sub HeaderLine::is_content  { return $_[0]->type_is("content") }
sub HeaderLine::is_cond     { return $_[0]->type_is("cond") }
sub HeaderLine::is_define   { return $_[0]->sub_type_is("#define") }
sub HeaderLine::line_num    { $_[0]->{start_line_num} }
sub HeaderLine::inner_lines { $_[0]->{inner_lines} }
sub HeaderLine::n_lines     { $_[0]->{n_lines} }
sub HeaderLine::embed       { $_[0]->{embed} }
*HeaderLine::start_line_num= *HeaderLine::line_num;

# these are methods for EmbedLine objects
*EmbedLine::new= *HeaderLine::new;
sub EmbedLine::flags       { $_[0]->{flags} }
sub EmbedLine::return_type { $_[0]->{return_type} }
sub EmbedLine::name        { $_[0]->{name} }
sub EmbedLine::args        { $_[0]->{args} }             # array ref
sub EmbedLine::line_num    { $_[0]->{start_line_num} }

1;

__END__

=head1 NAME

HeaderParser - A minimal header file parser that can be hooked by other porting
scripts.

=head1 SYNOPSIS

    my $o= HeaderParser->new();
    my $lines= $o->parse_fh($fh);

=head1 DESCRIPTION

HeaderParser is a tool to parse C preprocessor header files. The tool
understands the syntax of preprocessor conditions, and is capable of creating
a parse tree of the expressions involved, and normalizing them as well.

C preprocessor files are a bit tricky to parse properly, especially with a
"line by line" model. There are two issues that must be dealt with:

=over 4

=item Line Continuations

Any line ending in "\\\n" (that is backslash newline) is considered to be part
of a longer string which continues on the next line. Processors should delete
the "\\\n" early on when converting to a "real" line, before doing any further
parsing.

=item Comments Acting As A Line Continuation

The rules for header files stipulates that C style comments are stripped
before processing other content, this means that comments can serve as a form
of line continuation:

    #if defined(foo) /*
    */ && defined(bar)

is the same as

    #if defined(foo) && defined(bar)

This type of comment usage is often overlooked by people writing header file
parsers for the first time.

=item Indented preprocessor directives

It is easy to forget that there may be multiple spaces between the "#"
character and the directive. It also easy to forget that there may be spaces
in I<front> of the "#" character. Both of these cases are often overlooked.

=back

The main idea of this module is to provide a single framework for correctly
parsing the content of our header files in a consistent manner. A secondary
purpose it to make various tasks we want to do easier, such as normalizing
content or preprocessor expressions, or just extracting the real "content" of
the file properly.

=head2 new

Construct a new HeaderParser. Options are as follows

=over 4

=item add_commented_expr_after

Specifies the number of lines between conditional clause lines that will trigger
a comment being generated on the close of the clause that shows what expession
that close is for.

=item max_width

Maximum number of columns expected per line.

=item min_break_width

If a conditional clause is longer than this width HeaderParser will try to
rearrange its terms so that each line is not longer than this.

=item indent_define

Should #define clauses be indented when contained in a clause expression that
is indented, default is yes: 1.

=item hug_define

Should the # hug the define or not? When not set (the default) an indented #define
looks like this:

    #if whatever
    # define X
    #endif

When set it looks like this:

    #if whatever
     #define X
    #endif

That is the # is indented, and the define comes immediately afterwards.

=item paranoid

Preserve the order of terms in each guard and retain source parentheses
around unexpanded macros. By default, the parser sorts logical chains of
bare names and chains comparing one name to integer or character literals
with the same equality operator. This assumes those macros expand to simple
values that can be evaluated in either order. Set
C<PERL_HEADER_PARSER_PARANOID=1> in the environment to enable this option
for regeneration scripts. The regenerated headers will then differ from the
checked-in files, so F<t/porting/regen.t> fails while it is set.

=back

=head2 parse_fh

This function parses a filehandle into a set of lines.  Each line is represented by a hash
based object which contains the following fields:

    bless {
        cond     => [['defined(a)'],['defined(b)']],
        type     => "content",
        sub_type => "#undef",
        raw      => $raw_content_of_line,
        line     => $normalized_content_of_line,
        level    => $level,
        source         => $filename_or_string,
        start_line_num => $line_num_for_first_line,
        n_lines        => $line_num - $line_num_for_first_line,
    }, "HeaderLine"

A "line" in this context is a logical line, and because of line continuations
and comments may contain more than one physical line, and thus more than
one newline, but will always include at least one and will always end with one
(unless there is no newline at the end of the file). Thus

    before /*
     this is a comment
    */ after \
    and continues

will be treated as a single logical line even though the content is
spread over four lines.

=over 4

=item cond

An array of arrays containing the normalized expressions of any C preprocessor
conditional blocks which include the line. Each line has its own copy of the
conditions it was operated on currently, but that may change so dont alter
this data. The inner arrays may contain more than one element. If so then the
line is part of an "#else" or "#elsif" and the clauses should be considered to
be a conjunction when considering "when is this line included", however when
considered as part of an if/elsif/else, each added clause represents the most
recent condition. In the following you can see how:

    before          /* cond => [ ]                      */
    #if A           /* cond => [ ['A'] ]                */
    do-a            /* cond => [ ['A'] ]                */
    #elif B         /* cond => [ ['!A', 'B'] ]          */
    do-b            /* cond => [ ['!A', 'B'] ]          */
    #else           /* cond => [ ['!A', '!B'] ]         */
    do-c            /* cond => [ ['!A', '!B'] ]         */
    # if D          /* cond => [ ['!A', '!B'], ['D'] ]  */
    do-d            /* cond => [ ['!A', '!B'], ['D'] ]  */
    # endif         /* cond => [ ['!A', '!B'], ['D'] ]  */
    #endif          /* cond => [ ['!A', '!B'] ]         */
    after           /* cond => [ ]                      */

So in the above we can see how the three clauses of the if produce
a single "frame" in the cond array, but that frame "grows" and changes
as additional else clauses are added. When an entirely new if block
is started (D) it gets its own block. Each endif includes the clause
it terminates.

=item type

This value indicates the type of the line. This may either 'content' or
'cond'.  The sub_type gives finer detail.

=item sub_type

This value gives more detail on the type of the line.

    Type    | Sub Type
    --------+----------
    content | text
            | #include
            | #define
            | #error
            | #pragma
            | #undef
    cond    | #if
            | #elif
            | #else
            | #endif

Note that there are no '#ifdef' or '#elifndef' or similar expressions. All
expressions of that form are normalized into the '#if defined' form to
simplify processing.

For all sub_types except C<#endif>, the C<cond> array gives the conditions
after the line is executed.

=item raw

This was the raw original text before HeaderParser performed any modifications
to it.

=item line

This is the normalized and modified text after HeaderParser or any callbacks
have processed it.

=item level

This is the "indent level" of a line and corresponds to the number of blocks
that the line is within, not including any blocks that might be created by
the line itself.

    before          /* level => 0 */
    #if A           /* level => 0 */
    do-a            /* level => 1 */
    #elif B         /* level => 0 */
    do-b            /* level => 1 */
    #else           /* level => 0 */
    do-c            /* level => 1 */
    # if D          /* level => 1 */
    do-d            /* level => 2 */
    # endif         /* level => 1 */
    #endif          /* level => 0 */
    after           /* level => 0 */

=back

C<parse_fh()> throws an exception for a malformed expression or unsupported
input. A guard containing C<__LINE__> or C<__COUNTER__> as a macro operand
raises an exception at parse time, including when the name appears in a
function-like macro's arguments. The exception names the macro and reports
the directive's starting line. C<defined(__LINE__)> and
C<defined(__COUNTER__)> are valid tests.

=head2 lines_as_str

This function will return a string representation of the lines it is provided
via an array of HeaderLine objects produced by C<parse_fh()> or
C<group_content()>. It formats a copy of each line's text so you can render
the same lines again.

=head2 group_content

This function will group the text in the file by the conditions which contain
it. This is only useful for files where the content is essentially a list and
where changing the order that lines are output in will not break the resulting
file.

Regrouping and formatting assume that a guard's value is independent of its
source line and how often the preprocessor evaluates it. A macro alias can
introduce C<__LINE__> or C<__COUNTER__> during preprocessing, after
HeaderParser has checked the guard's source tokens.

When guards can be reordered, this function groups entries that share the same
normalized conditions into nested conditional blocks. The entries in each group
keep their source order. When macro dependencies require source order, the
original directives stay in place. Earlier arms can stay even if a filter
removes their contents, because their selectors can suppress later arms.

This means a file like this:

    #if A
    A
    #elif K
    AK
    #else
    ZA
    #endif
    #if B && Q
    B
    #endif
    #if Q && B
    BC
    #endif
    #if A
    AD
    #endif
    #if !A
    ZZ
    #endif

Will end up looking roughly like this:

    #if A
    A
    AD
    #else
    ZZ
    # if K
    AK
    # else
    ZA
    # endif
    #endif
    #if B && Q
    B
    BC
    #endif

In a regrouped block, content at a given level goes before conditional clauses
at the same level.

=head2 HOOKS

There are severals hooks that are available, C<pre_process_content> and
C<post_process_content>, and C<post_process_grouped_content>. All of these
hooks  will be called with the HeaderParser object as the first argument.
The "process_content" callbacks will be called with a line hash as the second
argument, and C<post_process_grouped_content> will be called with an
array of line hashes for the content in that group, so that the array may be
modified or sorted.  Callbacks called from inside of C<group_content()>
(that is C<post_process_content> and C<post_process_grouped_content> will be
called with an additional argument containing an array specifying the actual
conditional "path" to the content  (which may differ somewhat from the data in
a lines "cond" property).

These hooks may do what they like, but generally they will modify the
"line" property of the line hash to change the final output returned
by C<lines_as_str()> or C<group_content()>.

C<filter_content> selects content lines. You can set it in the constructor
or pass a predicate as the second argument to C<group_content()>. The predicate
receives the parser and the original line before regrouping. When you filter
out macro definitions, keep any definitions needed by a retained guard.

=head2 HeaderLine::reduce_conds

Substitute known C<defined()> results and simplify the condition for an entry.
The result is C<0> or C<1> when the reduction settles the condition, or an
expression with the remaining tests. The expression represents the entry's
visibility for analysis. Use the original directives when macro expansion
depends on the preprocessor skipping a whole directive.

Pass a C<HeaderParser> object as the third argument to reuse parsed conditions
across calls. Each call uses the assumptions supplied for that reduction.

=head2 FORMATTING AND INDENTING

Header parser tries hard to produce neat and readable output with a consistent
style and form. For example:

    #if defined(FOO)
    # define HAS_FOO
    # if defined(BAR)
    #   define HAS_FOO_AND_BAR
    # else /* !defined(BAR) */
    #   define HAS_FOO_NO_BAR
    # endif /* !defined(BAR) */
    #endif /* defined(FOO) */

HeaderParser uses two space tab stops for indenting C preprocessor
directives. It puts the spaces between the "#" and the directive. The "#" is
considered "part" of the indent, even though the space comes after it. This
means the first indent level "looks" like one space, and following indents
look like 2. This should match what a sensible editor would do with two space
tab stops. The C<indent_chars()> method can be used to convert an indent level
into a string that contains the appropriate number of spaces to go in between
the "#" and the directive.

When emitting "#endif", "#elif" and "#else" directives comments will be
emitted also to show the conditions that apply. These comments may be wrapped
to cover multiple lines. Some effort is made to get these comments to line up
visually, but it uses heuristics which may not always produce the best result.

=cut
