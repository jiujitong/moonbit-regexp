// Additional tests: linearity evidence, corner cases, lazy variants.
// These complement regexp_test.mbt (kept in a separate file so each
// batch of work has its own commit in the public history).

fn t2_find(pattern : String, text : String) -> String raise Failure {
  match find(pattern, text) {
    Some(m) => m.text()
    None => "<none>"
  }
}

// ---- linearity: cases that explode backtracking engines ----

test "nested quantifier no catastrophic backtracking" {
  // (a+)+b against a long run of 'a' with no trailing 'b':
  // a backtracking engine needs exponential steps; the Pike VM is linear.
  let text = String::repeat("a", 60)
  assert_false(is_match("(a+)+b$", text))
  assert_false(is_match("(a*)*b", text))
  assert_false(is_match("(a|aa)+b", text))
}

test "linearity at scale: 100K a's, recursion-safe" {
  // Scaled-up variant of the case above. 100K input with a recursive
  // backtracker overflows the wasm call stack (observed with ecosystem
  // alternatives; see README comparison and the regex-bench repo).
  // The Pike VM has no recursion over input length, so it just finishes.
  let text : String = String::repeat("a", 100000)
  let re = compile("(a+)+b")
  assert_false(re.is_match(text))
  // second pattern shape over the same 100K input: inner loop with
  // alternation, again no match and again instant
  let re2 = compile("(?:aa|a)*z")
  assert_false(re2.is_match(text))
}

test "nested quantifier still matches when it should" {
  assert_eq(t2_find("(a+)+b", "xxaaabyy"), "aaab")
  assert_eq(t2_find("(a|aa)+b", "aab"), "aab")
  assert_eq(t2_find("(a*)*b", "aab"), "aab")
}

// ---- more lazy variants ----

test "lazy star stops at first" {
  assert_eq(t2_find("a*?", "aaa"), "")
  assert_eq(t2_find("<a*?>", "<aa>"), "<aa>")
  assert_eq(t2_find("<.*?>", "<ab><c>"), "<ab>")
}

test "lazy bounded repeat" {
  assert_eq(t2_find("a{1,3}?", "aaaa"), "a")
  assert_eq(t2_find("a{2,4}?", "aaaa"), "aa")
}

test "greedy backtracks through split priority" {
  assert_eq(t2_find("a{2,3}", "aa"), "aa")
  assert_eq(t2_find("a{2,3}a", "aa"), "<none>")
  assert_eq(t2_find("a{2,3}a", "aaa"), "aaa")
}

// ---- class escapes ----

test "escaped specials inside class" {
  assert_eq(t2_find("[\\]a]+", "a]b"), "a]")
  assert_eq(t2_find("[\\^ab]+", "a^b"), "a^b")
  assert_eq(t2_find("[\\-z]+", "a-z"), "-z")
}

test "negated shorthand inside class" {
  assert_eq(t2_find("[\\D]+", "12ab34"), "ab")
  assert_eq(t2_find("[\\W\\d]+", "ab..12"), "..12")
}

// ---- empty pattern corners ----

test "empty pieces everywhere" {
  assert_eq(t2_find("()", "ab"), "")
  assert_str_arr_eq2(t_groups("()", "ab"), [""])
  assert_eq(t2_find("(?:)", "ab"), "")
  assert_true(is_match("a||b", "b"))
}

fn assert_str_arr_eq2(a : Array[String], b : Array[String]) -> Unit raise {
  assert_eq(a.length(), b.length())
  for i in 0..<a.length() {
    assert_eq(a[i], b[i])
  }
}

// ---- star of empty-matching body in find_all ----

test "global iteration with empty-matching pattern" {
  // PCRE global iteration of x* on "abx": empty@0, empty@1, "x"@2, empty@3
  assert_str_arr_eq2(compile("x*").find_all_str("abx"), ["", "", "x", ""])
  // (a*)* spans must stay ordered and non-overlapping whatever the
  // exact iteration count (RE2 and PCRE differ on this corner)
  let ms = find_all("(a*)*", "aab")
  let mut prev_end = 0
  for m in ms {
    assert_true(m.start() >= prev_end)
    prev_end = m.end()
  }
  assert_true(ms.length() >= 2)
}

// ---- anchors combined ----

test "anchors inside alternation" {
  assert_eq(t2_find("^a|b$", "axb"), "a")
  assert_eq(t2_find("^b|b$", "axb"), "b")
  assert_true(is_match("\\A\\z", ""))
  assert_false(is_match("\\A\\z", "x"))
}

// ---- replace corner cases ----

test "replace_all with empty matches" {
  // PCRE: s/a*/-/g on "baa" -> "-b--" (empty at 0, "aa" at 1..3, empty at 3)
  assert_eq(replace_all("a*", "baa", "-"), "-b--")
  assert_eq(replace_all("x*", "ab", "-"), "-a-b-")
}

test "replace_first uses group refs" {
  let re = compile("(\\d+)-(\\d+)")
  assert_eq(re.replace_first("range 10-20 end", "$2..$1"), "range 20..10 end")
}

// ---- split corner cases ----

test "split with alternation pattern" {
  assert_str_arr_eq2(split("[,;]", "a,b;c"), ["a", "b", "c"])
  assert_str_arr_eq2(split("\\s*,\\s*", "a , b,c"), ["a", "b", "c"])
}

// ---- match_at with quantifiers ----

test "anchored quantifier match" {
  let re = compile("a*")
  match re.match_at("aaa", 0) {
    Some(m) => assert_eq(m.end(), 3)
    None => assert_true(false)
  }
  match re.match_at("aaa", 1) {
    Some(m) => assert_eq(m.end(), 3)
    None => assert_true(false)
  }
}

// ---- find_at scans forward ----

test "find_at starts scanning at offset" {
  let re = compile("\\d+")
  match re.find_at("ab12cd34", 4) {
    Some(m) => assert_eq(m.text(), "34")
    None => assert_true(false)
  }
  assert_true(re.find_at("ab12", 4) is None)
}

// ---- multibyte text ----

test "chinese text matching" {
  assert_eq(t2_find("\\d+年\\d+月", "发布于2026年12月"), "2026年12月")
  assert_eq(t2_find("[\\d]+", "abc123"), "123")
  assert_true(is_match("你好", "x你好y"))
  assert_eq(t2_find("好", "你好世界"), "好")
}

// ---- property: replace then re-match with fullmatch-style pattern ----

test "property replace removes structured matches" {
  let re = compile("\\w+@\\w+\\.com")
  let out = re.replace_all("a@b.com c@d.com", "[EMAIL]")
  assert_eq(out, "[EMAIL] [EMAIL]")
  assert_false(re.is_match(out))
}

test "property find_all consistent with find" {
  let re = compile("\\d+")
  let ms = re.find_all("1a22b333")
  match re.find("1a22b333") {
    Some(first) => {
      assert_eq(ms[0].start(), first.start())
      assert_eq(ms[0].end(), first.end())
    }
    None => assert_true(false)
  }
}

// ---- API surface spot checks ----

test "regex metadata accessors" {
  let re = compile("(?P<a>\\d)-(?<b>\\w)-([xyz])")
  assert_eq(re.pattern(), "(?P<a>\\d)-(?<b>\\w)-([xyz])")
  assert_eq(re.group_count(), 3)
  assert_eq(re.group_names().length(), 2)
  assert_eq(re.group_name(3), None)
}

test "match span of whole match equals group zero" {
  match find("(\\w+)!(\\w+)", "hi hey!ho bye") {
    Some(m) => {
      assert_eq(m.group_span(0), Some((m.start(), m.end())))
      assert_eq(m.text(), "hey!ho")
      assert_eq(m.group(1), Some("hey"))
      assert_eq(m.group(2), Some("ho"))
    }
    None => assert_true(false)
  }
}

// ---- String::repeat used by linearity test exists on core ----

test "string repeat sanity" {
  assert_eq(String::repeat("ab", 3), "ababab")
}
