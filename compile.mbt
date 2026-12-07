// Compiler: AST -> instruction program for the Pike VM.
//
// Instruction set:
//   IChar(c)      consume exactly codepoint c
//   IAny          consume any codepoint except '\n'
//   IClass(cs)    consume one codepoint inside class cs
//   ISplit(a, b)  try a first (higher priority), then b
//   IJmp(t)       jump to t
//   ISave(slot)   record current position into capture slot
//   IAssert(k)    zero-width assertion
//   IMatch        successful match
//
// Capture slots: group i uses slots 2i (start) and 2i+1 (end); group 0 is
// the whole match. Split/Jmp targets are patched via patch lists.

pub(all) enum Inst {
  IChar(Int)
  IAny
  IClass(ClassSet)
  ISplit(Int, Int)
  IJmp(Int)
  ISave(Int)
  IAssert(AssertKind)
  IMatch
}

pub struct Prog {
  insts : Array[Inst]
  nslots : Int
  ngroups : Int
  names : Array[(String, Int)]
}

priv struct Compiler {
  insts : Array[Inst]
}

fn Compiler::emit(self : Compiler, i : Inst) -> Int {
  self.insts.push(i)
  self.insts.length() - 1
}

fn Compiler::pc(self : Compiler) -> Int {
  self.insts.length()
}

/// Patch a dangling list. Each entry is (instruction index, selector):
/// selector 0 = ISplit first target, 1 = ISplit second target, 2 = IJmp.
fn Compiler::patch(self : Compiler, list : Array[(Int, Int)], target : Int) -> Unit {
  for p in list {
    let idx = p.0
    let sel = p.1
    match self.insts[idx] {
      ISplit(a, b) => {
        if sel == 0 {
          self.insts[idx] = ISplit(target, b)
        } else {
          self.insts[idx] = ISplit(a, target)
        }
      }
      IJmp(_) => self.insts[idx] = IJmp(target)
      _ => ()
    }
  }
}

/// Compile a node. Returns the dangling list: instruction slots that must
/// be patched to "the instruction right after this node".
///
/// Invariant: a branch/sequence part that emits no instructions of its own
/// still gets a physical exit (an explicit IJmp), so control can never
/// accidentally fall through into the code of a sibling branch.
fn Compiler::compile_node(self : Compiler, node : Ast) -> Array[(Int, Int)] {
  match node {
    EmptyNode => []
    CharNode(v) => {
      let _ = self.emit(IChar(v))
      []
    }
    AnyNode => {
      let _ = self.emit(IAny)
      []
    }
    ClassNode(cs) => {
      let _ = self.emit(IClass(cs))
      []
    }
    AssertNode(k) => {
      let _ = self.emit(IAssert(k))
      []
    }
    ConcatNode(parts) => {
      let mut d : Array[(Int, Int)] = []
      for p in parts {
        self.patch(d, self.pc())
        let d2 = self.compile_node(p)
        // unconditional: once the refs are patched to this part's entry,
        // their job is done — control falls through the part to the next one.
        // Keeping stale refs here would let the top-level patch redirect
        // them again (e.g. straight to the closing Save), breaking exits.
        d = d2
      }
      d
    }
    AltNode(branches) => {
      let d_final : Array[(Int, Int)] = []
      let n = branches.length()
      let mut prev_split = -1
      for i in 0..<n {
        // the previous split's second target starts here
        if prev_split >= 0 {
          self.patch([(prev_split, 1)], self.pc())
        }
        let s = if i < n - 1 { self.emit(ISplit(-1, -1)) } else { -1 }
        let entry = self.pc()
        if s >= 0 {
          self.patch([(s, 0)], entry)
        }
        let d = self.compile_node(branches[i])
        if d.length() == 0 {
          // branch had explicit fall-through with no exit: add one
          let j = self.emit(IJmp(-1))
          d_final.push((j, 2))
        } else {
          for x in d {
            d_final.push(x)
          }
        }
        prev_split = s
      }
      d_final
    }
    RepeatNode(inner, mn, mx, greedy) => {
      let body_sel = if greedy { 0 } else { 1 }
      let exit_sel = if greedy { 1 } else { 0 }
      // fixed copies: chain each copy's exit into the next copy
      let mut d : Array[(Int, Int)] = []
      for _k in 0..<mn {
        self.patch(d, self.pc())
        let d2 = self.compile_node(inner)
        if d2.length() > 0 {
          d = d2
        }
      }
      self.patch(d, self.pc())
      if mx == -1 {
        // unbounded loop: Split(body, exit) ... body ... Jmp(loop_head)
        let loop_head = self.pc()
        let s = self.emit(ISplit(-1, -1))
        self.patch([(s, body_sel)], self.pc())
        let d2 = self.compile_node(inner)
        if d2.length() == 0 {
          let j = self.emit(IJmp(-1))
          self.patch([(j, 2)], loop_head)
        } else {
          self.patch(d2, loop_head)
        }
        [(s, exit_sel)]
      } else {
        // bounded: (mx - mn) nested optional copies
        let d_exit : Array[(Int, Int)] = []
        for _k in 0..<(mx - mn) {
          let s = self.emit(ISplit(-1, -1))
          self.patch([(s, body_sel)], self.pc())
          d_exit.push((s, exit_sel))
          let d2 = self.compile_node(inner)
          if d2.length() == 0 {
            let j = self.emit(IJmp(-1))
            self.patch([(j, 2)], self.pc())
          } else {
            self.patch(d2, self.pc())
          }
        }
        d_exit
      }
    }
    GroupNode(idx, inner) => {
      let _ = self.emit(ISave(2 * idx))
      let d = self.compile_node(inner)
      self.patch(d, self.pc())
      let _ = self.emit(ISave(2 * idx + 1))
      []
    }
  }
}

/// Compile a ParseResult into an executable program.
pub fn compile_ast(res : ParseResult) -> Prog {
  let c : Compiler = { insts: [] }
  let _ = c.emit(ISave(0))
  let d = c.compile_node(res.ast)
  c.patch(d, c.pc())
  let _ = c.emit(ISave(1))
  let _ = c.emit(IMatch)
  { insts: c.insts, nslots: 2 * (res.ngroups + 1), ngroups: res.ngroups, names: res.names }
}
