# Changelog

All notable changes to this project are documented here.

## 0.1.0 — 2026-12-07

Initial release.

### Added

- Regex parser: RE2-style subset — char classes (ranges, negation, `\d \w \s`),
  quantifiers (greedy/lazy, `{n,m}`), groups, named groups (`(?P<n>)`, `(?<n>)`),
  alternation, anchors (`^ $ \A \z \b \B`), escapes (control, `\xHH`, `\x{...}`)
- Compiler: Thompson expansion to instruction program (IChar/IAny/IClass/
  ISplit/IJmp/ISave/IAssert/IMatch)
- Pike VM executor: linear-time, backtracking-free, leftmost-first semantics;
  per-position thread dedup terminates empty-width loops
- High-level API: compile, try_compile, is_match, find, find_at, match_at,
  find_all, find_all_str, replace, replace_first, replace_all, replace_all_with_fn,
  split, split_n, quote_meta, group accessors
- Tests: 91 passing — semantic conformance (PCRE/RE2), error paths,
  property tests (split+join reconstruction, non-overlapping spans,
  replace-removes-matches, quote_meta round trip), no catastrophic
  backtracking evidence ((a+)+b on 60 a's)
- CI: GitHub Actions running moon check + build + test on every push
- Published to mooncakes.io as jiujitong/moonbit-regexp

### Not supported (by design, compile-time errors)

- Backreferences (`\1`), lookarounds (`(?=...)`, `(?<=...)`) — cannot keep
  linear time (same trade-off as RE2)
- Multiline / case-insensitive flags, Unicode property classes — planned
