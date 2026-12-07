// Pike VM: backtracking-free, linear-time execution.
//
// Threads carry their own capture-slot snapshots. All epsilon transitions
// (Jmp / Split / Save / Assert) are resolved inside add_thread, which visits
// each pc at most once per input position (the `seen` marks) — this both
// keeps the priority order intact and terminates empty-width loops such
// as (a*)* without special-casing.
//
// Match semantics: leftmost-first (Perl style). When a thread reaches
// IMatch, every lower-priority thread is dropped; higher-priority threads
// keep running and may replace the recorded match with a better one.

pub(all) struct Thread {
  pc : Int
  caps : Array[Int]
}

fn clear_seen(seen : Array[Bool]) -> Unit {
  for i in 0..<seen.length() {
    seen[i] = false
  }
}

fn assert_holds(kind : AssertKind, text : Array[Int], sp : Int) -> Bool {
  let n = text.length()
  let before : Int = if sp > 0 { text[sp - 1] } else { -1 }
  let after : Int = if sp < n { text[sp] } else { -1 }
  match kind {
    BeginText => sp == 0
    EndText => sp == n
    WordBoundary => is_word_char(before) != is_word_char(after)
    NonWordBoundary => is_word_char(before) == is_word_char(after)
  }
}

/// Depth-first epsilon closure in priority order; surviving instruction
/// threads (Char / Any / Class / Match) are appended to `tlist`.
fn add_thread(
  insts : Array[Inst],
  seen : Array[Bool],
  tlist : Array[Thread],
  pc : Int,
  caps : Array[Int],
  sp : Int,
  text : Array[Int]
) -> Unit {
  if seen[pc] {
    return
  }
  seen[pc] = true
  match insts[pc] {
    IJmp(t) => add_thread(insts, seen, tlist, t, caps, sp, text)
    ISplit(a, b) => {
      add_thread(insts, seen, tlist, a, caps, sp, text)
      add_thread(insts, seen, tlist, b, caps, sp, text)
    }
    ISave(slot) => {
      let nc = Array::make(caps.length(), -1)
      for i in 0..<caps.length() {
        nc[i] = caps[i]
      }
      nc[slot] = sp
      add_thread(insts, seen, tlist, pc + 1, nc, sp, text)
    }
    IAssert(k) => {
      if assert_holds(k, text, sp) {
        add_thread(insts, seen, tlist, pc + 1, caps, sp, text)
      }
    }
    _ => tlist.push({ pc: pc, caps: caps })
  }
}

/// Run the program against `text` starting at `start`.
/// anchored = true requires the match to start exactly at `start`;
/// otherwise the engine tries every start position left to right.
/// Returns the capture-slot array of the winning match, or None.
pub fn prog_run(
  prog : Prog,
  text : Array[Int],
  start : Int,
  anchored : Bool
) -> Option[Array[Int]] {
  let n = text.length()
  let insts = prog.insts
  let ninst = insts.length()
  let seen : Array[Bool] = Array::make(ninst, false)
  let mut result : Option[Array[Int]] = None
  let mut sp = start
  let mut clist : Array[Thread] = []
  while true {
    // A fresh start thread joins at the current position (lowest priority).
    // Anchored mode adds it only at `start`; unanchored mode adds it at
    // every position until a match is recorded. The `seen` marks belong to
    // the current position, so this closure shares them correctly.
    if (!anchored && result is None) || sp == start {
      add_thread(insts, seen, clist, 0, Array::make(prog.nslots, -1), sp, text)
    }
    // scan for the highest-priority match at the current position
    let mut match_idx = -1
    let mut k = 0
    while k < clist.length() && match_idx < 0 {
      let is_m = match insts[clist[k].pc] {
        IMatch => true
        _ => false
      }
      if is_m {
        match_idx = k
      }
      k = k + 1
    }
    if match_idx >= 0 {
      result = Some(clist[match_idx].caps)
      // drop this thread and all lower-priority ones; higher-priority
      // threads continue and may produce a better match later
      let kept : Array[Thread] = []
      for i2 in 0..<match_idx {
        kept.push(clist[i2])
      }
      clist = kept
    }
    if sp >= n || (clist.length() == 0 && anchored) {
      break
    }
    // step all surviving threads over text[sp]; with no threads we just
    // advance the position so the unanchored search can try again
    clear_seen(seen)
    let nlist : Array[Thread] = []
    let ch = text[sp]
    for t in clist {
      match insts[t.pc] {
        IChar(v) => {
          if ch == v {
            add_thread(insts, seen, nlist, t.pc + 1, t.caps, sp + 1, text)
          }
        }
        IAny => {
          if ch != 10 {
            add_thread(insts, seen, nlist, t.pc + 1, t.caps, sp + 1, text)
          }
        }
        IClass(cs) => {
          if class_contains(cs, ch) {
            add_thread(insts, seen, nlist, t.pc + 1, t.caps, sp + 1, text)
          }
        }
        _ => ()
      }
    }
    clist = nlist
    sp = sp + 1
  }
  result
}
