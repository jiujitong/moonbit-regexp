// Public API: Regex and Match.
//
// Typical usage:
//   let re = compile("(?P<year>\\d{4})-(?P<month>\\d{2})")
//   match re.find("released 2026-12-07") {
//     Some(m) => println(m.group_by_name("year")) // "2026"
//     None => ()
//   }
//
// All match/search functions return leftmost-first matches with capture
// spans; `group(0)` is the whole match. Functions ending in `_on` operate
// directly on codepoint arrays, the rest accept String.

pub(all) struct Regex {
  prog : Prog
  src_pattern : String
  ngroups : Int
  names : Array[(String, Int)]
}

pub(all) struct Match {
  regex : Regex
  src : Array[Int]
  caps : Array[Int]
}

/// Compile a pattern; raises Failure with a position-annotated message.
pub fn compile(pattern : String) -> Regex raise Failure {
  let res = parse(pattern)
  let prog = compile_ast(res)
  { prog: prog, src_pattern: pattern, ngroups: res.ngroups, names: res.names }
}

/// Compile without raising; returns Err(message) on a bad pattern.
pub fn try_compile(pattern : String) -> Result[Regex, String] {
  try {
    Ok(compile(pattern))
  } catch {
    Failure::Failure(msg) => Err(msg)
  }
}

// ---- Regex metadata ----

/// The source pattern this regex was compiled from.
pub fn Regex::pattern(self : Regex) -> String {
  self.src_pattern
}

/// Number of capturing groups (excluding the whole match).
pub fn Regex::group_count(self : Regex) -> Int {
  self.ngroups
}

/// Name of capturing group `idx`, if it has one.
pub fn Regex::group_name(self : Regex, idx : Int) -> Option[String] {
  for pair in self.names {
    if pair.1 == idx {
      return Some(pair.0)
    }
  }
  None
}

/// All named groups in declaration order.
pub fn Regex::group_names(self : Regex) -> Array[String] {
  let out : Array[String] = []
  for pair in self.names {
    out.push(pair.0)
  }
  out
}

// ---- search ----

/// Does the text contain a match anywhere?
pub fn Regex::is_match_on(self : Regex, text : Array[Int]) -> Bool {
  !(prog_run(self.prog, text, 0, false) is None)
}

/// Does the string contain a match anywhere?
pub fn Regex::is_match(self : Regex, s : String) -> Bool {
  self.is_match_on(string_to_codepoints(s))
}

/// Leftmost-first match in `text` starting the scan at `start`.
pub fn Regex::find_on_at(self : Regex, text : Array[Int], start : Int) -> Option[Match] {
  match prog_run(self.prog, text, start, false) {
    Some(caps) => Some({ regex: self, src: text, caps: caps })
    None => None
  }
}

pub fn Regex::find_on(self : Regex, text : Array[Int]) -> Option[Match] {
  self.find_on_at(text, 0)
}

pub fn Regex::find_at(self : Regex, s : String, start : Int) -> Option[Match] {
  self.find_on_at(string_to_codepoints(s), start)
}

pub fn Regex::find(self : Regex, s : String) -> Option[Match] {
  self.find_on_at(string_to_codepoints(s), 0)
}

/// Anchored match: the match must start exactly at `start`.
pub fn Regex::match_at_on(self : Regex, text : Array[Int], start : Int) -> Option[Match] {
  match prog_run(self.prog, text, start, true) {
    Some(caps) => Some({ regex: self, src: text, caps: caps })
    None => None
  }
}

pub fn Regex::match_at(self : Regex, s : String, start : Int) -> Option[Match] {
  self.match_at_on(string_to_codepoints(s), start)
}

/// All non-overlapping matches, left to right. After an empty match the
/// scan advances by one codepoint (PCRE behaviour).
pub fn Regex::find_all_on(self : Regex, text : Array[Int]) -> Array[Match] {
  let out : Array[Match] = []
  let mut at = 0
  let n = text.length()
  while at <= n {
    match prog_run(self.prog, text, at, false) {
      Some(caps) => {
        out.push({ regex: self, src: text, caps: caps })
        let s = caps[0]
        let e = caps[1]
        if e > s {
          at = e
        } else {
          at = s + 1
        }
      }
      None => break
    }
  }
  out
}

pub fn Regex::find_all(self : Regex, s : String) -> Array[Match] {
  self.find_all_on(string_to_codepoints(s))
}

/// The matched text of all non-overlapping matches.
pub fn Regex::find_all_str(self : Regex, s : String) -> Array[String] {
  let ms = self.find_all_on(string_to_codepoints(s))
  let out : Array[String] = []
  for m in ms {
    out.push(m.text())
  }
  out
}

// ---- Match accessors ----

/// Start offset of the whole match.
pub fn Match::start(self : Match) -> Int {
  self.caps[0]
}

/// End offset of the whole match.
pub fn Match::end(self : Match) -> Int {
  self.caps[1]
}

/// Matched text of the whole match.
pub fn Match::text(self : Match) -> String {
  codepoints_slice_string(self.src, self.caps[0], self.caps[1])
}

/// Number of capturing groups in the regex.
pub fn Match::group_count(self : Match) -> Int {
  self.regex.ngroups
}

/// (start, end) offsets of group `idx`, None if it did not participate.
pub fn Match::group_span(self : Match, idx : Int) -> Option[(Int, Int)] {
  if idx < 0 || 2 * idx + 1 >= self.caps.length() {
    return None
  }
  let s = self.caps[2 * idx]
  let e = self.caps[2 * idx + 1]
  if s < 0 || e < 0 {
    None
  } else {
    Some((s, e))
  }
}

/// Matched text of group `idx`; unset groups yield None.
pub fn Match::group(self : Match, idx : Int) -> Option[String] {
  match self.group_span(idx) {
    Some(span) => Some(codepoints_slice_string(self.src, span.0, span.1))
    None => None
  }
}

/// Matched text of a named group.
pub fn Match::group_by_name(self : Match, name : String) -> Option[String] {
  for pair in self.regex.names {
    if pair.0 == name {
      return self.group(pair.1)
    }
  }
  None
}

// ---- replacement ----

/// Expand a replacement template: $0-$9 group refs, ${name}, $$ literal $.
fn expand_replacement(repl : Array[Int], m : Match) -> String {
  let sb = StringBuilder()
  let mut i = 0
  let n = repl.length()
  while i < n {
    let c = repl[i]
    if c == 36 {
      // '$'
      if i + 1 < n {
        let d = repl[i + 1]
        if d == 36 {
          // '$$' -> literal '$'
          sb.write_char(cp(36))
          i = i + 2
          continue
        }
        if d >= 48 && d <= 57 {
          match m.group(d - 48) {
            Some(txt) => sb.write_string(txt)
            None => ()
          }
          i = i + 2
          continue
        }
        if d == 123 {
          // '${name}'
          let mut j = i + 2
          let name_sb = StringBuilder()
          while j < n && repl[j] != 125 {
            name_sb.write_char(cp(repl[j]))
            j = j + 1
          }
          if j < n {
            match m.group_by_name(name_sb.to_string()) {
              Some(txt) => sb.write_string(txt)
              None => ()
            }
            i = j + 1
            continue
          }
        }
      }
      sb.write_char(cp(36))
      i = i + 1
    } else {
      sb.write_char(cp(c))
      i = i + 1
    }
  }
  sb.to_string()
}

/// Replace the first match using template `repl`.
pub fn Regex::replace_first(self : Regex, s : String, repl : String) -> String {
  match self.find(s) {
    Some(m) => {
      let text = string_to_codepoints(s)
      let sb = StringBuilder()
      let mut i = 0
      while i < m.start() {
        sb.write_char(cp(text[i]))
        i = i + 1
      }
      sb.write_string(expand_replacement(string_to_codepoints(repl), m))
      i = m.end()
      while i < text.length() {
        sb.write_char(cp(text[i]))
        i = i + 1
      }
      sb.to_string()
    }
    None => s
  }
}

/// Alias of replace_first.
pub fn Regex::replace(self : Regex, s : String, repl : String) -> String {
  self.replace_first(s, repl)
}

/// Replace every match, computing the replacement text from the Match.
pub fn Regex::replace_all_with_fn(self : Regex, s : String, f : (Match) -> String) -> String {
  let text = string_to_codepoints(s)
  let ms = self.find_all_on(text)
  let sb = StringBuilder()
  let mut at = 0
  for m in ms {
    let mut i = at
    while i < m.start() {
      sb.write_char(cp(text[i]))
      i = i + 1
    }
    sb.write_string(f(m))
    at = m.end()
  }
  let mut i = at
  while i < text.length() {
    sb.write_char(cp(text[i]))
    i = i + 1
  }
  sb.to_string()
}

/// Replace every match using template `repl` ($0-$9, ${name}, $$).
pub fn Regex::replace_all(self : Regex, s : String, repl : String) -> String {
  self.replace_all_with_fn(s, fn(m) { expand_replacement(string_to_codepoints(repl), m) })
}

// ---- splitting ----

/// Split the text around every match.
pub fn Regex::split_on(self : Regex, text : Array[Int]) -> Array[String] {
  let out : Array[String] = []
  let n = text.length()
  let mut at = 0
  while at <= n {
    match prog_run(self.prog, text, at, false) {
      Some(caps) => {
        let s = caps[0]
        let e = caps[1]
        out.push(codepoints_slice_string(text, at, s))
        if e > s {
          at = e
        } else {
          at = s + 1
        }
      }
      None => break
    }
  }
  out.push(codepoints_slice_string(text, at, n))
  out
}

pub fn Regex::split(self : Regex, s : String) -> Array[String] {
  self.split_on(string_to_codepoints(s))
}

/// Split into at most `limit` pieces; the last piece holds the remainder.
/// limit <= 0 yields the whole string as a single piece.
pub fn Regex::split_n(self : Regex, s : String, limit : Int) -> Array[String] {
  let text = string_to_codepoints(s)
  let n = text.length()
  if limit <= 0 {
    return [codepoints_slice_string(text, 0, n)]
  }
  let out : Array[String] = []
  let mut at = 0
  while at <= n && out.length() < limit - 1 {
    match prog_run(self.prog, text, at, false) {
      Some(caps) => {
        out.push(codepoints_slice_string(text, at, caps[0]))
        if caps[1] > caps[0] {
          at = caps[1]
        } else {
          at = caps[0] + 1
        }
      }
      None => break
    }
  }
  out.push(codepoints_slice_string(text, at, n))
  out
}

// ---- convenience free functions (compile on each call) ----

pub fn is_match(pattern : String, text : String) -> Bool raise Failure {
  compile(pattern).is_match(text)
}

pub fn find(pattern : String, text : String) -> Option[Match] raise Failure {
  compile(pattern).find(text)
}

pub fn find_all(pattern : String, text : String) -> Array[Match] raise Failure {
  compile(pattern).find_all(text)
}

pub fn replace_all(pattern : String, text : String, repl : String) -> String raise Failure {
  compile(pattern).replace_all(text, repl)
}

pub fn split(pattern : String, text : String) -> Array[String] raise Failure {
  compile(pattern).split(text)
}
