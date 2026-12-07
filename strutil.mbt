// String / codepoint conversion helpers.
//
// The engine core represents text as Array[Int] of Unicode codepoints.
// These helpers convert to and from MoonBit String at the API boundary.

pub fn string_to_codepoints(s : String) -> Array[Int] {
  let a : Array[Int] = []
  for ch in s {
    a.push(ch.to_int())
  }
  a
}

/// Convert a codepoint to Char. All codepoints stored by the engine come
/// from real characters or validated escapes, so conversion cannot fail;
/// we use the unchecked conversion and the caller guarantees the range.
fn cp(c : Int) -> Char {
  c.unsafe_to_char()
}

pub fn codepoints_to_string(a : Array[Int]) -> String {
  let sb = StringBuilder()
  for c in a {
    sb.write_char(cp(c))
  }
  sb.to_string()
}

/// Slice [from, to) of a codepoint array, clamped to bounds.
pub fn codepoints_slice(a : Array[Int], from : Int, to : Int) -> Array[Int] {
  let n = a.length()
  let f = if from < 0 { 0 } else { from }
  let t = if to > n { n } else { to }
  let out : Array[Int] = []
  let mut i = f
  while i < t {
    out.push(a[i])
    i = i + 1
  }
  out
}

/// Slice [from, to) of a codepoint array as a String, clamped to bounds.
pub fn codepoints_slice_string(a : Array[Int], from : Int, to : Int) -> String {
  let n = a.length()
  let f = if from < 0 { 0 } else { from }
  let t = if to > n { n } else { to }
  let sb = StringBuilder()
  let mut i = f
  while i < t {
    sb.write_char(cp(a[i]))
    i = i + 1
  }
  sb.to_string()
}

/// Escape all regular-expression metacharacters so the result matches
/// the input literally. Equivalent of PCRE quotemeta / RE2 QuoteMeta.
pub fn quote_meta(s : String) -> String {
  let sb = StringBuilder()
  for c in s {
    let v = c.to_int()
    // . \ + * ? [ ] ( ) { } | ^ $
    if v == 46 || v == 92 || v == 43 || v == 42 || v == 63 || v == 91 || v == 93 || v == 40 || v == 41 || v == 123 || v == 125 || v == 124 || v == 94 || v == 36 {
      sb.write_char(cp(92))
    }
    sb.write_char(c)
  }
  sb.to_string()
}
