// Pattern parser: pattern string -> AST.
//
// Grammar (PCRE/RE2 style subset):
//   alt     := concat ('|' concat)*
//   concat  := piece*
//   piece   := atom quantifier?
//   quant   := '*' | '+' | '?' | '{n}' | '{n,}' | '{n,m}'  (optional trailing '?' = lazy)
//   atom    := char | '.' | '^' | '$' | '\' escape | '[' class ']' | '(' group ')'
//
// Not supported (by design, keeps the engine linear-time):
//   backreferences (\1), lookarounds, possessive quantifiers, \Q..\E,
//   octal escapes beyond \0, multiline / case-insensitive flags.

pub(all) struct ParseResult {
  ast : Ast
  ngroups : Int                  // number of capturing groups (1-based)
  names : Array[(String, Int)]   // (name, group index)
}

priv struct Parser {
  src : Array[Int]
  mut pos : Int
  mut ngroups : Int
  names : Array[(String, Int)]
}

// Control characters (ASCII codepoints).
const P_ALT : Int = 124        // |
const P_LPAREN : Int = 40      // (
const P_RPAREN : Int = 41      // )
const P_LBRACKET : Int = 91    // [
const P_RBRACKET : Int = 93    // ]
const P_LBRACE : Int = 123     // {
const P_RBRACE : Int = 125     // }
const P_STAR : Int = 42        // *
const P_PLUS : Int = 43        // +
const P_QMARK : Int = 63       // ?
const P_DOT : Int = 46         // .
const P_CARET : Int = 94       // ^
const P_DOLLAR : Int = 36      // $
const P_BACKSLASH : Int = 92   // \
const P_DASH : Int = 45        // -
const P_COMMA : Int = 44       // ,
const P_LT : Int = 60          // <
const P_GT : Int = 62          // >
const P_COLON : Int = 58       // :
const P_UNDERSCORE : Int = 95  // _

pub fn parse(pattern : String) -> ParseResult raise Failure {
  let p : Parser = { src: string_to_codepoints(pattern), pos: 0, ngroups: 0, names: [] }
  let ast = p.parse_alt()
  if p.pos < p.src.length() {
    // only legal leftover at top level would be a stray ')'
    p.err("unexpected ')'")
  }
  { ast: ast, ngroups: p.ngroups, names: p.names }
}

fn Parser::err(self : Parser, msg : String) -> Unit raise Failure {
  raise Failure::Failure(msg + " at pattern position " + self.pos.to_string())
}

fn Parser::peek(self : Parser) -> Int {
  if self.pos < self.src.length() {
    self.src[self.pos]
  } else {
    -1
  }
}

/// Look ahead `off` codepoints from the current position (-1 past the end).
fn Parser::peek_at(self : Parser, off : Int) -> Int {
  let i = self.pos + off
  if i < self.src.length() {
    self.src[i]
  } else {
    -1
  }
}

fn Parser::advance(self : Parser) -> Unit {
  if self.pos < self.src.length() {
    self.pos = self.pos + 1
  }
}

fn is_pattern_digit(c : Int) -> Bool {
  c >= 48 && c <= 57
}

/// Parse a run of digits into an Int; -1 if there are no digits at the cursor.
fn Parser::parse_int(self : Parser) -> Int {
  let mut v = 0
  let mut any = false
  while self.pos < self.src.length() && is_pattern_digit(self.src[self.pos]) {
    v = v * 10 + (self.src[self.pos] - 48)
    self.pos = self.pos + 1
    any = true
  }
  if any {
    v
  } else {
    -1
  }
}

// ---- alternation ----

fn Parser::parse_alt(self : Parser) -> Ast raise Failure {
  let branches : Array[Ast] = []
  branches.push(self.parse_concat())
  while self.peek() == P_ALT {
    self.advance()
    branches.push(self.parse_concat())
  }
  if branches.length() == 1 {
    branches[0]
  } else {
    AltNode(branches)
  }
}

// ---- concatenation ----

fn Parser::parse_concat(self : Parser) -> Ast raise Failure {
  let parts : Array[Ast] = []
  while true {
    let c = self.peek()
    if c < 0 || c == P_ALT || c == P_RPAREN {
      break
    }
    if c == P_STAR || c == P_PLUS || c == P_QMARK {
      self.err("nothing to repeat")
    }
    parts.push(self.parse_piece())
  }
  if parts.length() == 0 {
    EmptyNode
  } else if parts.length() == 1 {
    parts[0]
  } else {
    ConcatNode(parts)
  }
}

// ---- atom + optional quantifier ----

fn Parser::parse_piece(self : Parser) -> Ast raise Failure {
  let atom = self.parse_atom()
  self.parse_quantifier(atom)
}

/// Apply at most one quantifier to `atom`, then handle the lazy marker.
/// A second quantifier directly after is a parse error ("multiple repeat").
fn Parser::parse_quantifier(self : Parser, atom : Ast) -> Ast raise Failure {
  let mut node = atom
  let mut quantified = false
  let c = self.peek()
  if c == P_STAR {
    self.advance()
    node = RepeatNode(node, 0, -1, true)
    quantified = true
  } else if c == P_PLUS {
    self.advance()
    node = RepeatNode(node, 1, -1, true)
    quantified = true
  } else if c == P_QMARK {
    self.advance()
    node = RepeatNode(node, 0, 1, true)
    quantified = true
  } else if c == P_LBRACE {
    match self.try_parse_brace() {
      Some(bound) => {
        node = RepeatNode(node, bound.0, bound.1, true)
        quantified = true
      }
      None => ()
    }
  }
  if quantified {
    if self.peek() == P_QMARK {
      self.advance()
      match node {
        RepeatNode(inner, mn, mx, _) => node = RepeatNode(inner, mn, mx, false)
        _ => ()
      }
    }
    let d = self.peek()
    if d == P_STAR || d == P_PLUS || d == P_QMARK {
      self.err("multiple repeat")
    }
    if d == P_LBRACE {
      let r = self.try_parse_brace()
      match r {
        Some(_) => self.err("multiple repeat")
        None => ()
      }
    }
  }
  node
}

/// Try to parse {n}, {n,} or {n,m} at the cursor. If the brace does not form
/// a valid quantifier, the cursor is restored and None is returned, so the
/// '{' can be treated as a literal character.
fn Parser::try_parse_brace(self : Parser) -> Option[(Int, Int)] raise Failure {
  let save = self.pos
  self.advance() // consume '{'
  let n = self.parse_int()
  if n < 0 {
    self.pos = save
    return None
  }
  let mn = n
  let mut mx = n
  if self.peek() == P_COMMA {
    self.advance()
    let m = self.parse_int()
    if m < 0 {
      if self.peek() == P_RBRACE {
        mx = -1 // {n,} = unbounded
      } else {
        self.pos = save
        return None
      }
    } else {
      mx = m
    }
  }
  if self.peek() != P_RBRACE {
    self.pos = save
    return None
  }
  self.advance() // consume '}'
  if mx != -1 && mx < mn {
    self.err("min repeat greater than max repeat")
  }
  Some((mn, mx))
}

// ---- atoms ----

fn Parser::parse_atom(self : Parser) -> Ast raise Failure {
  let c = self.peek()
  if c < 0 {
    return EmptyNode
  }
  if c == P_CARET {
    self.advance()
    return AssertNode(BeginText)
  }
  if c == P_DOLLAR {
    self.advance()
    return AssertNode(EndText)
  }
  if c == P_DOT {
    self.advance()
    return AnyNode
  }
  if c == P_LPAREN {
    return self.parse_group()
  }
  if c == P_LBRACKET {
    self.advance()
    return ClassNode(self.parse_class())
  }
  if c == P_BACKSLASH {
    self.advance()
    return self.parse_escape_atom()
  }
  self.advance()
  CharNode(c)
}

// ---- groups ----

fn Parser::parse_group(self : Parser) -> Ast raise Failure {
  self.advance() // consume '('
  if self.peek() == P_QMARK {
    self.advance() // consume '?'
    let c = self.peek()
    if c == P_COLON {
      // (?:...) non-capturing group
      self.advance()
      let inner = self.parse_alt()
      self.expect_rparen()
      return inner
    }
    if c == P_LT {
      self.advance()
      if self.peek() == 61 || self.peek() == 33 {
        // (?<= and (?<!
        self.err("lookbehind assertions are not supported")
      }
      let name = self.parse_group_name()
      self.expect_gt()
      return self.finish_group(Some(name))
    }
    if c == 80 {
      // (?P<name>...)
      self.advance()
      if self.peek() != P_LT {
        self.err("invalid group syntax after (?P")
      }
      self.advance()
      let name = self.parse_group_name()
      self.expect_gt()
      return self.finish_group(Some(name))
    }
    self.err("unsupported group flags after '(?'")
  }
  self.finish_group(None)
}

fn Parser::finish_group(self : Parser, name : Option[String]) -> Ast raise Failure {
  self.ngroups = self.ngroups + 1
  let idx = self.ngroups
  match name {
    Some(nm) => {
      for pair in self.names {
        if pair.0 == nm {
          self.err("duplicate group name")
        }
      }
      self.names.push((nm, idx))
    }
    None => ()
  }
  let inner = self.parse_alt()
  self.expect_rparen()
  GroupNode(idx, inner)
}

fn Parser::parse_group_name(self : Parser) -> String raise Failure {
  let sb = StringBuilder()
  while true {
    let c = self.peek()
    if (c >= 97 && c <= 122) || (c >= 65 && c <= 90) || is_pattern_digit(c) || c == P_UNDERSCORE {
      sb.write_char(cp(c))
      self.advance()
    } else {
      break
    }
  }
  let s = sb.to_string()
  if s.length() == 0 {
    self.err("empty group name")
  }
  s
}

fn Parser::expect_rparen(self : Parser) -> Unit raise Failure {
  if self.peek() != P_RPAREN {
    self.err("missing closing parenthesis")
  }
  self.advance()
}

fn Parser::expect_gt(self : Parser) -> Unit raise Failure {
  if self.peek() != P_GT {
    self.err("missing '>' in group name")
  }
  self.advance()
}

// ---- escapes (outside classes) ----

fn Parser::parse_escape_atom(self : Parser) -> Ast raise Failure {
  let c = self.peek()
  if c < 0 {
    self.err("trailing backslash")
  }
  // class shorthands
  if c == 100 || c == 68 || c == 119 || c == 87 || c == 115 || c == 83 {
    self.advance()
    return ClassNode(make_class(builtin_class(c), false))
  }
  if c == 98 {
    // \b word boundary
    self.advance()
    return AssertNode(WordBoundary)
  }
  if c == 66 {
    // \B non-word boundary
    self.advance()
    return AssertNode(NonWordBoundary)
  }
  if c == 65 {
    // \A start of text
    self.advance()
    return AssertNode(BeginText)
  }
  if c == 122 {
    // \z end of text
    self.advance()
    return AssertNode(EndText)
  }
  let cp = self.parse_escape_char(false)
  CharNode(cp)
}

/// Parse the character after a backslash into a single codepoint.
/// Shorthands mapping to ranges (\d \w \s ...) and assertions are
/// handled by the callers; this covers printable and control escapes.
fn Parser::parse_escape_char(self : Parser, in_class : Bool) -> Int raise Failure {
  let c = self.peek()
  if c < 0 {
    self.err("trailing backslash")
  }
  if c == 110 {
    self.advance()
    return 10 // \n
  }
  if c == 116 {
    self.advance()
    return 9 // \t
  }
  if c == 114 {
    self.advance()
    return 13 // \r
  }
  if c == 102 {
    self.advance()
    return 12 // \f
  }
  if c == 118 {
    self.advance()
    return 11 // \v
  }
  if c == 97 {
    self.advance()
    return 7 // \a
  }
  if c == 101 {
    self.advance()
    return 27 // \e
  }
  if c == 48 {
    self.advance()
    return 0 // \0
  }
  if c == 120 {
    self.advance()
    return self.parse_hex_escape()
  }
  if c == 99 {
    self.err("\\c control escapes are not supported")
  }
  if is_pattern_digit(c) {
    self.err("backreferences are not supported")
  }
  if in_class && c == 98 {
    self.advance()
    return 8 // \b inside a class = backspace
  }
  if in_class && (c == 66 || c == 65 || c == 122) {
    self.err("assertion escape not allowed in class")
  }
  if (c >= 97 && c <= 122) || (c >= 65 && c <= 90) {
    self.err("invalid escape sequence")
  }
  self.advance()
  c
}

fn hex_value(c : Int) -> Int {
  if c >= 48 && c <= 57 {
    c - 48
  } else if c >= 97 && c <= 102 {
    c - 87
  } else if c >= 65 && c <= 70 {
    c - 55
  } else {
    -1
  }
}

/// Parse \xHH (exactly two hex digits) or \x{H...} (1-6 hex digits).
fn Parser::parse_hex_escape(self : Parser) -> Int raise Failure {
  if self.peek() == P_LBRACE {
    self.advance()
    let mut v = 0
    let mut any = false
    while true {
      let d = hex_value(self.peek())
      if d < 0 {
        break
      }
      v = v * 16 + d
      any = true
      self.advance()
    }
    if !any {
      self.err("empty hex escape")
    }
    if self.peek() != P_RBRACE {
      self.err("unterminated hex escape")
    }
    self.advance()
    if v > REGEX_CODEPOINT_MAX {
      self.err("hex escape out of range")
    }
    v
  } else {
    let d1 = hex_value(self.peek())
    let d2 = hex_value(self.peek_at(1))
    if d1 < 0 || d2 < 0 {
      self.err("invalid hex escape")
    }
    self.pos = self.pos + 2
    d1 * 16 + d2
  }
}

// ---- character classes ----

fn is_class_shorthand(c : Int) -> Bool {
  c == 100 || c == 68 || c == 119 || c == 87 || c == 115 || c == 83
}

/// Parse the body of a [...] class; the leading '[' is already consumed.
/// The first ']' in a class is a literal (PCRE rule), so []] is "class of ]".
/// Shorthand escapes (\d \w \s and negated forms) contribute ranges and
/// cannot serve as range endpoints.
fn Parser::parse_class(self : Parser) -> ClassSet raise Failure {
  let mut negated = false
  if self.peek() == P_CARET {
    negated = true
    self.advance()
  }
  let items : Array[(Int, Int)] = []
  let mut first = true
  let mut closed = false
  while self.pos < self.src.length() {
    let c = self.peek()
    if c == P_RBRACKET && !first {
      self.advance()
      closed = true
      break
    }
    first = false
    if c == P_BACKSLASH {
      self.advance()
      let e = self.peek()
      if e < 0 {
        self.err("trailing backslash")
      }
      if is_class_shorthand(e) {
        self.advance()
        for r in builtin_class(e) {
          items.push(r)
        }
        continue
      }
      let lo = self.parse_escape_char(true)
      self.parse_class_range(lo, items)
    } else {
      self.advance()
      self.parse_class_range(c, items)
    }
  }
  if !closed {
    self.err("unterminated character class")
  }
  make_class(items, negated)
}

/// After reading a single codepoint `lo`, check for a range 'a-z'.
/// A '-' right before ']' or end of pattern is a literal dash, handled
/// naturally by the next loop iteration.
fn Parser::parse_class_range(self : Parser, lo : Int, items : Array[(Int, Int)]) -> Unit raise Failure {
  if self.peek() == P_DASH && self.peek_at(1) >= 0 && self.peek_at(1) != P_RBRACKET {
    self.advance() // consume '-'
    let c2 = self.peek()
    let hi : Int = if c2 == P_BACKSLASH {
      self.advance()
      let e2 = self.peek()
      if e2 < 0 {
        self.err("trailing backslash")
      }
      if is_class_shorthand(e2) {
        self.err("invalid character class range endpoint")
      }
      self.parse_escape_char(true)
    } else {
      self.advance()
      c2
    }
    if lo > hi {
      self.err("invalid character class range")
    }
    items.push((lo, hi))
  } else {
    items.push((lo, lo))
  }
}
