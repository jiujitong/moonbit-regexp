// Blackbox tests for jiujitong/moonbit-regexp.
//
// Expected values follow the shared PCRE/RE2 semantics: leftmost-first
// matching, greedy/lazy quantifiers, empty-match advance-by-one in global
// iteration. Property tests at the end verify internal consistency.

// ---- helpers ----

fn t_find(pattern : String, text : String) -> String raise Failure {
  match find(pattern, text) {
    Some(m) => m.text()
    None => "<none>"
  }
}

fn t_groups(pattern : String, text : String) -> Array[String] raise Failure {
  match find(pattern, text) {
    Some(m) => {
      let out : Array[String] = []
      for i in 1..=m.group_count() {
        match m.group(i) {
          Some(g) => out.push(g)
          None => out.push("<unset>")
        }
      }
      out
    }
    None => []
  }
}

fn assert_str_arr_eq(a : Array[String], b : Array[String]) -> Unit raise {
  assert_eq(a.length(), b.length())
  for i in 0..<a.length() {
    assert_eq(a[i], b[i])
  }
}

fn assert_err(pattern : String) -> Unit raise {
  match try_compile(pattern) {
    Err(_) => assert_true(true)
    Ok(_) => assert_true(false)
  }
}

// ---- literals ----

test "literal match" {
  assert_eq(t_find("abc", "xabcx"), "abc")
  assert_eq(t_find("abc", "abx"), "<none>")
  assert_eq(t_find("", "abc"), "")
  assert_true(is_match("abc", "xxabcxx"))
  assert_false(is_match("abc", "abx"))
}

test "longer literal leftmost" {
  assert_eq(t_find("bc", "abcbc"), "bc")
}

// ---- dot ----

test "dot matches any char except newline" {
  assert_eq(t_find("a.c", "xabcx"), "abc")
  assert_eq(t_find("a.c", "ac"), "<none>")
  assert_false(is_match("a.c", "a\nc"))
  assert_eq(t_find("...", "abcd"), "abc")
}

// ---- anchors ----

test "caret anchors at start" {
  assert_eq(t_find("^ab", "abab"), "ab")
  assert_true(is_match("^ab", "abab"))
  assert_false(is_match("^b", "abab"))
}

test "dollar anchors at end" {
  assert_eq(t_find("ab$", "abab"), "ab")
  assert_false(is_match("ab$", "abxa"))
  assert_true(is_match("^ab$", "ab"))
  assert_false(is_match("^ab$", "aab"))
}

test "A and z strict anchors" {
  assert_true(is_match("\\Aab", "abab"))
  assert_true(is_match("ab\\z", "abab"))
  assert_false(is_match("\\Aba", "abab"))
}

// ---- character classes ----

test "simple class" {
  assert_eq(t_find("[abc]+", "xabcy"), "abc")
  assert_eq(t_find("[abc]+", "xyz"), "<none>")
}

test "range class" {
  assert_eq(t_find("[a-z]+", "ab12cd"), "ab")
  assert_eq(t_find("[0-9]+", "ab12cd34"), "12")
  assert_eq(t_find("[a-zA-Z]+", "12abCD34"), "abCD")
}

test "negated class" {
  assert_eq(t_find("[^0-9]+", "12ab34"), "ab")
  assert_eq(t_find("[^ ]+", "ab cd"), "ab")
}

test "dash as literal in class" {
  assert_eq(t_find("[a-]+", "a-b"), "a-")
  assert_eq(t_find("[-a]+", "-a-"), "-a-")
  assert_eq(t_find("[a\\-z]+", "a-z"), "a-z")
}

test "closing bracket first is literal" {
  assert_eq(t_find("[]]", "a]b"), "]")
  assert_eq(t_find("[]]+", "a]]b"), "]]")
}

test "shorthand inside class" {
  assert_eq(t_find("[\\dabc]+", "12ab34"), "12ab34")
  assert_eq(t_find("[\\d\\s]+", "ab 12"), " 12")
}

// ---- builtin shorthands ----

test "digits" {
  assert_eq(t_find("\\d+", "ab123cd"), "123")
  assert_false(is_match("^\\d+$", "12a3"))
  assert_true(is_match("^\\d+$", "12345"))
}

test "word chars" {
  assert_eq(t_find("\\w+", "  hello_world42"), "hello_world42")
  assert_eq(t_find("\\w+", "a-b"), "a")
}

test "whitespace" {
  assert_eq(t_find("\\s+", "a \t b"), " \t ")
  assert_false(is_match("\\s", "ab"))
}

test "negated shorthands" {
  assert_eq(t_find("\\D+", "12ab34"), "ab")
  assert_eq(t_find("\\W+", "ab..cd"), "..")
}

// ---- quantifiers ----

test "star leftmost empty first" {
  assert_eq(t_find("a*", "baa"), "")
  assert_eq(t_find("a*", "aab"), "aa")
}

test "plus requires one" {
  assert_eq(t_find("a+", "baa"), "aa")
  assert_eq(t_find("a+", "bbb"), "<none>")
}

test "lazy plus" {
  assert_eq(t_find("a+?", "baa"), "a")
}

test "greedy star vs lazy" {
  assert_eq(t_find("<.*>", "<a><b>"), "<a><b>")
  assert_eq(t_find("<.*?>", "<a><b>"), "<a>")
}

test "question mark optional" {
  assert_eq(t_find("ab?c", "abc"), "abc")
  assert_eq(t_find("ab?c", "ac"), "ac")
  assert_eq(t_find("ab??c", "abc"), "abc")
}

test "exact repeat" {
  assert_eq(t_find("a{2}", "aaa"), "aa")
  assert_eq(t_find("a{3}", "aa"), "<none>")
}

test "open ended repeat" {
  assert_eq(t_find("a{2,}", "aaaa"), "aaaa")
  assert_eq(t_find("a{2,}", "a"), "<none>")
}

test "bounded repeat greedy takes max" {
  assert_eq(t_find("a{2,3}", "aaaaa"), "aaa")
  assert_eq(t_find("a{1,3}?", "aaaa"), "a")
}

test "zero repeat vanishes" {
  assert_eq(t_find("xa{0}y", "xy"), "xy")
}

test "brace not a quantifier is literal" {
  assert_eq(t_find("a{,2}", "a{,2}b"), "a{,2}")
  assert_eq(t_find("x{abc}", "ax{abc}z"), "x{abc}")
}

test "nested quantified group last iteration wins" {
  assert_str_arr_eq(t_groups("(a|b)*abb", "ababb"), ["b"])
  assert_str_arr_eq(t_groups("(\\d)(\\d)*", "123"), ["1", "3"])
}

// ---- alternation ----

test "alternation leftmost branch" {
  assert_eq(t_find("cat|dog", "cats"), "cat")
  assert_eq(t_find("dog|cat", "adog"), "dog")
}

test "leftmost-first branch priority" {
  assert_eq(t_find("a|ab", "ab"), "a")
  assert_eq(t_find("ab|a", "ab"), "ab")
  assert_eq(t_find("aa|aaa", "aaa"), "aa")
  assert_eq(t_find("aaa|aa", "aaa"), "aaa")
}

test "empty branch matches empty" {
  assert_eq(t_find("a|", "a"), "a")
  assert_eq(t_find("|a", "b"), "")
  assert_true(is_match("|a", "b"))
}

// ---- groups ----

test "capturing group" {
  assert_str_arr_eq(t_groups("(ab)+", "ababab"), ["ab"])
  assert_str_arr_eq(t_groups("((a)(b))", "ab"), ["ab", "a", "b"])
}

test "group in alternation unset when other branch wins" {
  assert_str_arr_eq(t_groups("(a)|(b)", "b"), ["<unset>", "b"])
  assert_str_arr_eq(t_groups("(a)|(b)", "a"), ["a", "<unset>"])
}

test "non capturing group" {
  assert_eq(t_find("(?:ab)+", "abab"), "abab")
  assert_eq(t_find("(?:a|b)+c", "abbc"), "abbc")
}

// ---- named groups ----

test "named group P syntax" {
  let re = compile("(?P<year>\\d{4})-(?P<month>\\d{2})")
  assert_eq(re.group_count(), 2)
  assert_eq(re.group_name(1), Some("year"))
  assert_eq(re.group_name(2), Some("month"))
  match re.find("released 2026-12-07") {
    Some(m) => {
      assert_eq(m.group_by_name("year"), Some("2026"))
      assert_eq(m.group_by_name("month"), Some("12"))
    }
    None => assert_true(false)
  }
}

test "named group angle syntax" {
  let re = compile("(?P<user>\\w+)@(?<host>\\w+)\\.com")
  match re.find("mail bob@example.com now") {
    Some(m) => {
      assert_eq(m.group_by_name("user"), Some("bob"))
      assert_eq(m.group_by_name("host"), Some("example"))
    }
    None => assert_true(false)
  }
}

// ---- word boundaries ----

test "word boundary" {
  assert_true(is_match("\\bcat\\b", "a cat sat"))
  assert_false(is_match("\\bcat\\b", "concat"))
  assert_eq(t_find("\\bcat\\b", "a cat!"), "cat")
  assert_true(is_match("\\bcat", "cat"))
  assert_false(is_match("\\bcat", "concat"))
}

test "non word boundary" {
  assert_true(is_match("\\Babc", "xabc"))
  assert_false(is_match("\\Babc", " abc"))
}

// ---- escapes ----

test "escaped metacharacters" {
  assert_eq(t_find("\\.", "a.b"), ".")
  assert_eq(t_find("a\\.b", "xa.bz"), "a.b")
  assert_false(is_match("a\\.b", "axb"))
  assert_eq(t_find("\\*", "a*b"), "*")
  assert_eq(t_find("\\$", "a$b"), "$")
}

test "escaped backslash" {
  assert_eq(t_find("\\\\", "a\\b"), "\\")
}

test "control escapes" {
  assert_eq(t_find("\\n", "a\nb"), "\n")
  assert_eq(t_find("\\t", "a\tb"), "\t")
  assert_eq(t_find("\\r", "a\rb"), "\r")
}

test "hex escapes" {
  assert_eq(t_find("\\x41", "xAy"), "A")
  assert_eq(t_find("\\x{48}\\x{49}", "xHIy"), "HI")
}

test "nul via hex escape" {
  assert_true(compile("\\x00").is_match_on([65, 0, 66]))
}

// ---- leftmost-first whole semantics ----

test "leftmost wins over earlier-start alternatives" {
  assert_eq(t_find("b|ab", "ab"), "ab")
  assert_eq(t_find("\\bb+", "aabbb"), "<none>")
  assert_eq(t_find("\\bb+", "  bbb"), "bbb")
}

// ---- compile errors ----

test "unclosed constructs error" {
  assert_err("(")
  assert_err("a)")
  assert_err("[a")
  assert_err("[^")
  assert_err("unterminated\\")
}

test "invalid quantifiers error" {
  assert_err("*a")
  assert_err("+a")
  assert_err("a**")
  assert_err("a{2,1}")
  assert_err("|*" )
}

test "invalid escapes error" {
  assert_err("\\q")
  assert_err("\\1")
  assert_err("\\x4")
  assert_err("\\x{}")
  assert_err("\\x{110000}")
}

test "invalid classes error" {
  assert_err("[z-a]")
  assert_err("[\\B]")
}

test "invalid groups error" {
  assert_err("(?<")
  assert_err("(?P<n>x)(?P<n>y)")
  assert_err("(?<=a)b")
  assert_err("(?P")
}

// ---- quote_meta ----

test "quote meta round trip" {
  let quoted = quote_meta("a.b*c")
  assert_true(is_match(quoted, "a.b*c"))
  assert_false(is_match(quoted, "axb*c"))
  assert_true(is_match(quote_meta("1+1=2"), "1+1=2"))
}

// ---- find_all ----

test "find_all non overlapping" {
  let re = compile("\\d+")
  assert_str_arr_eq(re.find_all_str("ab12cd34ef5"), ["12", "34", "5"])
  assert_str_arr_eq(compile("[a-z]+").find_all_str("ab cd"), ["ab", "cd"])
}

test "find_all empty matches advance by one" {
  assert_str_arr_eq(compile("a*").find_all_str("baa"), ["", "aa", ""])
  assert_eq(compile("").find_all_str("ab").length(), 3)
}

test "find_all spans are ordered" {
  let ms = find_all("\\d+", "1a22b333")
  assert_eq(ms.length(), 3)
  assert_eq(ms[0].start(), 0)
  assert_eq(ms[0].end(), 1)
  assert_eq(ms[1].start(), 2)
  assert_eq(ms[1].end(), 4)
  assert_eq(ms[2].start(), 5)
  assert_eq(ms[2].end(), 8)
}

// ---- replace ----

test "replace_all with group refs" {
  assert_eq(replace_all("a+b+", "xaabb", "<$0>"), "x<aabb>")
  assert_eq(replace_all("(\\w+)@(\\w+)", "a@b c@d", "$2.$1"), "b.a d.c")
}

test "replace_all with named refs" {
  assert_eq(replace_all("(?P<w>\\d+)px", "12px 34px", "${w}em"), "12em 34em")
}

test "replace_all dollar escape" {
  assert_eq(replace_all("a", "aaa", "$$"), "$$$")
}

test "replace_first" {
  let re = compile("a")
  assert_eq(re.replace_first("aaa", "X"), "Xaa")
  assert_eq(re.replace("aaa", "X"), "Xaa")
}

test "replace_all_with_fn" {
  let re = compile("\\d+")
  assert_eq(re.replace_all_with_fn("a1b22", fn(m) { "[" + m.text() + "]" }), "a[1]b[22]")
}

test "replace with no match returns input" {
  let re = compile("zzz")
  assert_eq(re.replace_all("abc", "X"), "abc")
}

// ---- split ----

test "split basic" {
  assert_str_arr_eq(split(",", "a,b,c"), ["a", "b", "c"])
  assert_str_arr_eq(split(",", "a,,c"), ["a", "", "c"])
  assert_str_arr_eq(split(":", ":a:b"), ["", "a", "b"])
}

test "split with regex" {
  assert_str_arr_eq(split("\\s+", "a  b c"), ["a", "b", "c"])
  assert_str_arr_eq(split("\\d+", "ab12cd34"), ["ab", "cd", ""])
}

test "split_n limit" {
  let re = compile(",")
  assert_str_arr_eq(re.split_n("a,b,c,d", 3), ["a", "b", "c,d"])
  assert_str_arr_eq(re.split_n("a,b,c", 10), ["a", "b", "c"])
  assert_str_arr_eq(re.split_n("abc", 2), ["abc"])
}

// ---- match_at (anchored) ----

test "anchored match_at" {
  let re = compile("ab")
  match re.match_at("xab", 1) {
    Some(m) => assert_eq(m.text(), "ab")
    None => assert_true(false)
  }
  assert_true(re.match_at("xab", 0) is None)
  match re.match_at("ab", 0) {
    Some(m) => assert_eq(m.text(), "ab")
    None => assert_true(false)
  }
}

// ---- on-array APIs ----

test "codepoint array APIs" {
  let text : Array[Int] = [65, 49, 66, 49] // A1B1
  let re = compile("\\d+")
  assert_true(re.is_match_on(text))
  match re.find_on(text) {
    Some(m) => {
      assert_eq(m.start(), 1)
      assert_eq(m.end(), 2)
    }
    None => assert_true(false)
  }
  assert_eq(re.find_all_on(text).length(), 2)
}

// ---- codepoint round trip ----

test "codepoint conversion round trip" {
  let s = "Hello, 你好!"
  assert_eq(codepoints_to_string(string_to_codepoints(s)), s)
}

// ---- property tests: internal consistency ----

test "property split then join reconstructs input" {
  let inputs = ["a,b,,c", ",start", "end,", "plain", ",", ",,"]
  for s in inputs {
    let parts = split(",", s)
    let mut joined = ""
    let mut i = 0
    for p in parts {
      if i > 0 {
        joined = joined + ","
      }
      joined = joined + p
      i = i + 1
    }
    assert_eq(joined, s)
  }
}

test "property replace_all removes all matches" {
  let re = compile("ab+")
  let out = re.replace_all("xxabyyabbbz", "Z")
  assert_eq(out, "xxZyyZz")
  assert_false(re.is_match(out))
}

test "property find_all spans strictly ordered" {
  let ms = find_all("\\d+", "1a22b333c4444")
  let mut prev_end = 0
  for m in ms {
    assert_true(m.start() >= prev_end)
    assert_true(m.end() > m.start())
    prev_end = m.end()
  }
}

test "property find equals match_at at found position" {
  let re = compile("b+")
  match re.find("aabbbc") {
    Some(m) => {
      match re.match_at("aabbbc", m.start()) {
        Some(m2) => {
          assert_eq(m2.start(), m.start())
          assert_eq(m2.end(), m.end())
        }
        None => assert_true(false)
      }
    }
    None => assert_true(false)
  }
}

test "property quoted pattern matches original literally" {
  let specials = ["a.b", "c*d", "e+f", "(g)", "[h]", "i|j", "k$l", "m^n", "o{2}"]
  for s in specials {
    assert_true(is_match(quote_meta(s), "xx" + s + "yy"))
  }
}

test "is_err helper for try_compile" {
  match try_compile("abc") {
    Ok(re) => assert_eq(re.pattern(), "abc")
    Err(_) => assert_true(false)
  }
}
