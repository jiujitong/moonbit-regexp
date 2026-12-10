# moonbit-regexp

MoonBit 的线性时间正则表达式引擎。RE2 风格子集：无回溯、无反向引用，任意输入下的匹配时间与文本长度成正比。

[English](#english) | 特性 | [快速开始](#快速开始) | [API](#api-概览) | [语义边界](#语义边界) | [测试](#测试与验证) | [技术路线](#技术路线)

## 这是什么

一个用 MoonBit 从零实现的正则引擎，提供：

- **编译期检查**：`compile("...")` 对坏模式报带位置的错误信息
- **线性时间匹配**：Pike VM，最坏情况 O(文本长度 × 模式长度)，没有指数爆炸
- **左优先语义**：与 PCRE/RE2 相同的 leftmost-first 匹配结果
- **捕获组**：编号组、命名组、组跨度（span）
- **完整工具链**：find / find_all / replace / split / quote_meta

## 快速开始

```bash
moon add jiujitong/moonbit-regexp
```

```moonbit
// 例 1：提取日志中的时间戳（输入 → 用法 → 输出）
let re = compile("(?P<year>\\d{4})-(?P<month>\\d{2})-(?P<day>\\d{2})")
match re.find("deployed at 2026-12-07 09:00") {
  Some(m) => {
    // m.text()            => "2026-12-07"
    // m.group_by_name("year")  => Some("2026")
    // m.group_by_name("month") => Some("12")
    println(m.text())
  }
  None => println("no date found")
}
```

```moonbit
// 例 2：模板变量替换
let out = replace_all("(?P<name>\\w+)", "hello ${X} and ${Y}", "<$0>")
// out == "hello <X> and <Y>"

// 例 3：按正则切分
let parts = split("\\s+", "a  b   c")
// parts == ["a", "b", "c"]
```

```moonbit
// 例 4：校验 + 提取（错误模式在编译期报错）
match try_compile("([a-z)+") {
  Err(msg) => println(msg)  // "missing closing parenthesis at pattern position 7"
  Ok(re) => println(re.is_match("ok"))
}
```

## 支持的语法（每一条都有测试覆盖）

| 语法 | 含义 | 示例 | 结果 | 测试 |
|---|---|---|---|---|
| `abc` | 字面量 | `find("abc","xabcx")` | `"abc"` | `literal match` |
| `.` | 任意字符（换行除外） | `find("a.c","xabcx")` | `"abc"` | `dot matches...` |
| `[abc]` `[a-z]` `[^0-9]` | 字符类/范围/取反 | `find("[a-z]+","ab12cd")` | `"ab"` | `range class` |
| `\d \w \s \D \W \S` | ASCII 简写类 | `find("\\d+","ab123cd")` | `"123"` | `digits` |
| `*` `+` `?` | 量词（贪婪） | `find("a+","baa")` | `"aa"` | `plus requires one` |
| `*?` `+?` `??` | 懒惰量词 | `find("<.*?>","<a><b>")` | `"<a>"` | `greedy star vs lazy` |
| `{n}` `{n,}` `{n,m}` | 精确/开区间/闭区间 | `find("a{2,3}","aaaaa")` | `"aaa"` | `bounded repeat...` |
| `x{,2}` | 非量词花括号→字面量 | `find("a{,2}","a{,2}b")` | `"a{,2}"` | `brace not a quantifier...` |
| `x?` | 可选 | `find("ab?c","ac")` | `"ac"` | `question mark optional` |
| `a\|b` | 分支（左优先） | `find("a\|ab","ab")` | `"a"` | `leftmost-first branch priority` |
| `(re)` | 捕获组 | `groups("(ab)+","abab")` | `["ab"]` | `capturing group` |
| `(?:re)` | 非捕获组 | `find("(?:ab)+","abab")` | `"abab"` | `non capturing group` |
| `(?P<n>re)` `(?<n>re)` | 命名组 | `group_by_name("year")` | `Some("2026")` | `named group P syntax` |
| `^` `$` `\A` `\z` | 文本首尾锚 | `find("^ab","abab")` | `"ab"` | `caret anchors at start` |
| `\b` `\B` | 词边界/非词边界 | `is_match("\\bcat\\b","a cat sat")` | `true` | `word boundary` |
| `\n \t \r \f \v \a \e \0` | 控制字符转义 | `find("\\t","a\tb")` | `"\t"` | `control escapes` |
| `\xHH` `\x{H...}` | 十六进制转义 | `find("\\x41","xAy")` | `"A"` | `hex escapes` |
| `\\` `\.` `\*` … | 标点转义 | `find("a\\.b","xa.bz")` | `"a.b"` | `escaped metacharacters` |
| `[]]` `[-a]` `[a-]` | PCRE 边界规则 | `find("[]]","a]b")` | `"]"` | `closing bracket first is literal` |

## 语义边界（明确不支持）

| 不支持 | 原因 |
|---|---|
| 反向引用 `\1` | 会破坏线性时间保证（RE2 同样不支持） |
| 环视 `(?=...)` `(?<=...)` | 同上；编译期直接报错，不会静默错配 |
| 多行模式 `(?m)`、忽略大小写 `(?i)` | 计划中的后续工作，当前明确报错 |
| `\Q...\E`、八进制转义 | 降低解析歧义，保持核心精简 |
| Unicode 属性类 `\p{...}` | 当前支持 ASCII 类 + 任意码点字面量 |

所有不支持的结构在**编译期**报带位置的错误，不会静默改变语义。

## API 概览

```moonbit
// 编译
compile(pattern : String) -> Regex raise Failure
try_compile(pattern : String) -> Result[Regex, String]

// Regex 方法
re.pattern() -> String                    // 原始模式串
re.group_count() -> Int                   // 捕获组数量
re.group_name(idx) / group_names()        // 组名
re.is_match(s) / is_match_on(cps)         // 是否有匹配
re.find(s) / find_on(cps)                 // 第一个匹配
re.find_at(s, start)                      // 从指定位置搜索
re.match_at(s, start)                     // 锚定匹配（必须从 start 开始）
re.find_all(s) / find_all_str(s)          // 全部不重叠匹配
re.replace(s, repl) / replace_first(...)  // 替换（$0-$9, ${name}, $$）
re.replace_all(s, repl)
re.replace_all_with_fn(s, f : (Match) -> String)
re.split(s) / split_n(s, limit)           // 切分

// Match 方法
m.text() -> String                        // 整体匹配文本
m.start() / m.end() -> Int                // 整体匹配跨度
m.group(idx) -> Option[String]            // 组文本（未参与 → None）
m.group_span(idx) -> Option[(Int, Int)]   // 组跨度
m.group_by_name(name) -> Option[String]

// 便捷函数（每次调用重新编译）
is_match(pattern, text) / find(...) / find_all(...) / replace_all(...) / split(...)

// 工具
quote_meta(s : String) -> String          // 转义全部元字符
string_to_codepoints(s) / codepoints_to_string(cps)
```

## 测试与验证

```
$ moon test
Total tests: 70, passed: 70, failed: 0.
$ moon check
# 0 errors, 0 warnings
```

测试分三层：

1. **语义对照测试**——期望值全部来自 PCRE/RE2 的公认语义（如左优先分支、空匹配步进、贪婪/懒惰），不是自己发明的结果
2. **错误路径测试**——12 种坏模式（未闭合、坏区间、反向引用、环视等）逐一断言编译失败
3. **性质测试**——引擎内部一致性：
   - split 后按分隔符重组，还原原串
   - `replace_all` 删除全部匹配后，原模式不再匹配
   - `find_all` 的跨度严格递增且不重叠
   - `find` 的位置用 `match_at` 锚定复验，结果一致
   - `quote_meta(s)` 编译后必须字面匹配 `s` 本身

## 与生态现有方案的对比

mooncakes 上已有正则相关包（申报前核对结果，2026-12-10）：

| 包 | 定位 | 执行模型 |
|---|---|---|
| [moonbitstack/moonregex](https://mooncakes.io/docs/moonbitstack/moonregex/moonregex) | Python `re` / mrab-regex 全功能移植：多方言（Python/ECMA-262）、Unicode 属性、模糊匹配、POSIX 标志 | 递归回溯（`exec.Matcher::run`） |
| moonrockz/regex | 带 deterministic work limits 的运行时正则 | 受限执行 |
| hackwaly/regex | 最小实现，11 个月未更新 | 未知 |
| **jiujitong/moonbit-regexp** | **线性时间安全内核：Pike VM，无回溯无递归** | Thompson NFA 模拟 |

**为什么"已有 moonregex"还要做这个**：两者不是竞争关系，是互补定位。moonregex 追求功能全面（兼容 Python re 生态，方便从 Python 迁移代码）；本项目追求**执行安全上界**——用栈深度与输入长度无关的模拟器，把"恶意/意外输入拖垮宿主"这类问题从根上排除。

独立验证数据（复现步骤见 [regex-bench](https://github.com/jiujitong/regex-bench)）：模式 `(a+)+b` 对 `a` 重复串：

| 引擎 | 3K 输入 | 100K 输入 |
|---|---|---|
| moonbit-regexp | ✅ 瞬间完成 | ✅ 瞬间完成（测试 `linearity at scale`） |
| moonregex 0.2.2 | ❌ **wasm 栈溢出崩溃**（递归回溯爆栈） | — |

栈溢出不是"慢"，是崩溃——在 wasm/嵌入式宿主里等价于服务不可用。这正是线性引擎存在的理由：**文本处理的上界必须由输入长度决定，而不是由模式形态决定**。仓库测试 `linearity at scale: 100K a's` 是本数据的可复现版本。

## 技术路线

```
模式串 → 解析器 (递归下降, AST) → 编译器 (Thompson 展开, 指令程序) → Pike VM (并行线程, 无回溯)
```

- **指令集**：`IChar / IAny / IClass / ISplit / IJmp / ISave / IAssert / IMatch`
- **执行模型**：每一步所有活跃线程同步推进；epsilon 闭包按优先序展开，同一位置同一 pc 只保留一个线程（去重同时终结了 `(a*)*` 类空循环）
- **匹配语义**：线程列表天然带优先序——高优先线程命中即截断低优先线程，得到与回溯引擎相同的 leftmost-first 结果
- **复杂度**：最坏 O(n × m)；PCRE 类回溯引擎最坏 O(2^n)（如 `(a+)+b` 对 "aaaaaaaaaaaaaaaaaaaaa"）

## 原创声明与参考来源

本项目为**原创实现**（MoonBit 从零编写），算法思想参考公开文献与实现：

- Pike/Pike VM 执行模型：Russ Cox 系列，《Regular Expression Matching: the Virtual Machine Approach》(https://swtch.com/~rsc/regexp/)
- RE2 的线性时间设计取舍：https://github.com/google/re2 (BSD 许可)
- PCRE 语法行为参考：https://www.pcre.org/

语义对齐上述公开标准，未复制任何源代码。许可证：MIT（见 [LICENSE](LICENSE)）。

## English

A linear-time regular expression engine for MoonBit. RE2-style subset: no backtracking, no backreferences — matching time grows linearly with the input. Provides compile-time pattern validation with positioned error messages, leftmost-first (Perl-like) semantics, numbered and named capture groups, and the standard toolchain (find / find_all / replace / split / quote_meta). 70/70 tests passing; expectations follow shared PCRE/RE2 semantics; property tests verify internal consistency. Original implementation, MIT licensed; algorithmic ideas credit Russ Cox's VM approach and RE2's design.

## 运行

```bash
git clone https://github.com/jiujitong/moonbit-regexp
cd moonbit-regexp
moon check && moon test
```

无第三方依赖，纯 MoonBit 实现。
