// AST and character-class definitions for the regexp engine.
//
// The engine works on Unicode codepoints stored as Int values.
// Character classes are stored as sorted, merged, positive ranges:
// negation is resolved at construction time so the VM only ever
// tests "is c inside one of these ranges".

/// Highest codepoint the engine considers (BMP + astral planes).
pub const REGEX_CODEPOINT_MAX : Int = 0x10FFFF

pub(all) enum AssertKind {
  BeginText     // ^ or \A
  EndText       // $ or \z
  WordBoundary  // \b
  NonWordBoundary // \B
}

/// A resolved character class: sorted, non-overlapping positive ranges.
pub(all) struct ClassSet {
  ranges : Array[(Int, Int)]
}

pub(all) enum Ast {
  EmptyNode
  CharNode(Int)
  AnyNode        // . (matches anything except newline)
  ClassNode(ClassSet)
  ConcatNode(Array[Ast])
  AltNode(Array[Ast])
  RepeatNode(Ast, Int, Int, Bool) // node, min, max (-1 = unbounded), greedy
  GroupNode(Int, Ast)             // capturing group, index >= 1
  AssertNode(AssertKind)
}

/// Sort ranges by start, keeping insertion order stable enough for merging.
fn normalize_sort(ranges : Array[(Int, Int)]) -> Array[(Int, Int)] {
  let out : Array[(Int, Int)] = []
  for r in ranges {
    let mut idx = out.length()
    while idx > 0 && out[idx - 1].0 > r.0 {
      idx = idx - 1
    }
    out.insert(idx, r)
  }
  out
}

/// Merge overlapping or adjacent ranges in a sorted list.
fn normalize_merge(sorted : Array[(Int, Int)]) -> Array[(Int, Int)] {
  let out : Array[(Int, Int)] = []
  for r in sorted {
    if out.length() == 0 {
      out.push(r)
      continue
    }
    let last = out[out.length() - 1]
    if r.0 <= last.1 + 1 {
      let hi = if r.1 > last.1 { r.1 } else { last.1 }
      out[out.length() - 1] = (last.0, hi)
    } else {
      out.push(r)
    }
  }
  out
}

/// Complement of sorted merged ranges within [0, REGEX_CODEPOINT_MAX].
fn complement_ranges(sorted : Array[(Int, Int)]) -> Array[(Int, Int)] {
  let out : Array[(Int, Int)] = []
  let mut next = 0
  for r in sorted {
    if r.0 > next {
      out.push((next, r.0 - 1))
    }
    if r.1 + 1 > next {
      next = r.1 + 1
    }
  }
  if next <= REGEX_CODEPOINT_MAX {
    out.push((next, REGEX_CODEPOINT_MAX))
  }
  out
}

/// Build a class from raw (possibly unsorted, possibly negated) ranges.
pub fn make_class(ranges : Array[(Int, Int)], negated : Bool) -> ClassSet {
  let merged = normalize_merge(normalize_sort(ranges))
  if negated {
    { ranges: complement_ranges(merged) }
  } else {
    { ranges: merged }
  }
}

/// Is codepoint c inside the class?
pub fn class_contains(cs : ClassSet, c : Int) -> Bool {
  for r in cs.ranges {
    if c >= r.0 && c <= r.1 {
      return true
    }
  }
  false
}

/// ASCII builtin classes: d/D, w/W, s/S given as the escape designator.
/// Negated variants return the complement ranges directly.
pub fn builtin_class(designator : Int) -> Array[(Int, Int)] {
  let pos : Array[(Int, Int)] = match designator {
    100 | 68 => [(48, 57)]                                // d D  digits
    119 | 87 => [(48, 57), (65, 90), (95, 95), (97, 122)] // w W  word chars
    115 | 83 => [(9, 13), (32, 32)]                       // s S  whitespace
    _ => []
  }
  if designator == 68 || designator == 87 || designator == 83 {
    complement_ranges(normalize_merge(pos))
  } else {
    pos
  }
}

/// ASCII word char test used by \b / \B.
pub fn is_word_char(c : Int) -> Bool {
  (c >= 48 && c <= 57) || (c >= 65 && c <= 90) || (c == 95) || (c >= 97 && c <= 122)
}
