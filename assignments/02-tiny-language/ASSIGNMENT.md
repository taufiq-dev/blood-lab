# Assignment: Tiny language: lexer, parser and evaluator

Build an interpreter for a small programming language called Tiny. It reads a source file, or lines typed at a prompt, and runs them. It is an individual assignment worth 100 marks. Difficulty: **Medium**.

## 1. Overview

You will turn text into tokens, tokens into a tree, and the tree into results. These are the first stages of every compiler and interpreter, including Blood's own. You write all of it from an empty project, using only Blood and its standard library.

### Is this useful today?

Yes, but mostly not for inventing languages.

- **Where it is used.** Linters, formatters, template engines, query languages, spreadsheet formulas and game scripts all lex and parse text into a tree. Prettier parses your code and prints the tree back, which is Part B of this assignment. Many production compilers still use a parser written by hand, like yours. [Clang](https://clang.llvm.org/features.html) does, and [TypeScript](https://github.com/microsoft/TypeScript/blob/v5.9.2/src/compiler/parser.ts) reads operators with the same method you will use: look for `parseBinaryExpressionOrHigher`.
- **When you would not write it.** For configuration, use JSON or TOML. To let users write scripts, embed Lua or JavaScript. To read an existing language, use its own parser or a Tree-sitter grammar. For speed, don't walk a tree: Ruby did until version 1.9, then moved to bytecode.
- **What it teaches.** In Blood: recursive enums, exhaustive `match`, typed errors, and reading one part of your state while you change another. About compilers: why precedence is a table, where error positions come from, what a scope is, and why endless recursion crashes a program.

### Learning outcomes

By the end you should be able to:

1. Split source text into tokens that carry a line and a column.
2. Parse expressions with a precedence table, and statements with one function per grammar rule.
3. Model a syntax tree with Blood enums, and choose how nodes own each other.
4. Evaluate a tree with scopes, functions and recursion, and report every mistake in the program as a typed error.
5. Define a service of your own, so that the evaluator can print and do nothing else.
6. Check an interpreter with round trips, random programs and a second, slower evaluator.

### Assumed knowledge

You have written some Blood: structs, enums, `match`, `Vec`, `fails` and simple tests. Assignment 1 is enough. You don't need to know anything about compilers.

### Constraints

- Use only `std` and the bundled `cli` command-line parser for the 100 core marks.
- Don't use `std.Unsafe`, C code, or a parsing library.
- Write the lexer, parser and evaluator yourself. You may use documentation, and AI tools for explanations and review. Record any AI help in your report.

## 2. Setup

Blood 0.0.21 is already installed, and the project already exists in `tiny/`, pinned to that version. Check it from inside `tiny/`:

```sh
export PATH="$HOME/.blood/bin:$PATH"
blood check
blood test
blood run
```

Setup is complete when `blood test` passes and `blood run` prints `hello from tiny`.

| Command | Use |
| --- | --- |
| `blood check` | Check types and ownership without building |
| `blood test -k "AC4"` | Run only tests whose name contains "AC4" |
| `blood run -- sample.tiny` | Run your interpreter on a file |
| `blood run -- --ast sample.tiny` | Print the tree of a file |

Run `blood check` before `blood test`. When the code has a type or ownership error, `blood check` says so in a second or two. `blood test` tries every test first, and with the full test pack that can take more than a minute.

## 3. The Tiny language

This is a complete Tiny program:

```text
// The prime numbers below 20.
fn divides(d, n) { return n % d == 0; }

fn is_prime(n) {
    let d = 2;
    while d * d <= n {
        if divides(d, n) { return false; }
        d = d + 1;
    }
    return n > 1;
}

let n = 0;
while n < 20 {
    if is_prime(n) { print n; }
    n = n + 1;
}
print "done" + "!";
```

### From text to result

Each part of your program does one step. This is what happens to `print 1 + 2 * 3;`.

| Step | Result |
| --- | --- |
| Source | `print 1 + 2 * 3;` |
| Tokens (Part A) | `print`, `1`, `+`, `2`, `*`, `3`, `;`, end |
| Tree, as text (Part B) | `print (1 + (2 * 3));` |
| Output (Part C) | `7` |

A real compiler goes on from the tree. It works out which declaration each name means, checks types, lowers the tree to a simpler intermediate form, optimises that, and writes machine code. Yours stops at the tree and runs it directly. You can see Blood's stages in its refusals: a missing expression is refused by `[load]`, a wrong type by `[check]`, and a borrowing mistake by `[access]`.

### Tokens

- **Blanks** are spaces, tabs, carriage returns and new lines. They only separate tokens.
- **Comments** run from `//` to the end of the line. Inside a string, `//` is ordinary text.
- **Numbers** are one or more digits `0` to `9`. The largest is 9223372036854775807. `007` is the number 7. A minus sign is a separate token.
- **Names** start with an ASCII letter or `_`, then have any number of ASCII letters, digits and `_`.
- **Keywords** are `let if else while fn return print true false nil`. They can't be names.
- **Strings** are in double quotes, on one line. The escapes are `\n`, `\t`, `\"` and `\\`. Any other character stands for itself, including `é`.
- **Symbols** are `( ) { } , ; = + - * / % ! == != < <= > >= && ||`.

The lexer always takes the longest token it can. So `<=` is one token, `===` is `==` then `=`, and `12ab` is the number 12 then the name `ab`.

### Grammar

This is EBNF: `[ x ]` means optional, `{ x }` means any number of times, `|` separates choices, and quoted text is a token.

```text
program    = { function | statement } end ;
function   = "fn" name "(" [ name { "," name } ] ")" block ;
block      = "{" { statement } "}" ;

statement  = "let" name "=" expression ";"
           | name "=" expression ";"
           | "if" expression block [ "else" ( if-statement | block ) ]
           | "while" expression block
           | "return" [ expression ] ";"
           | "print" expression ";"
           | block
           | expression ";" ;

expression = prefix { binary-operator prefix } ;
prefix     = ( "-" | "!" ) prefix | primary ;
primary    = number | string | "true" | "false" | "nil"
           | name
           | name "(" [ expression { "," expression } ] ")"
           | "(" expression ")" ;
```

`if-statement` is the third choice of `statement`. A statement that starts with a name and then `=` is an assignment. Every other statement that starts with a name is an expression.

The grammar doesn't say how `1 + 2 * 3` groups. This table does. A higher level binds more tightly, and operators of the same level group from the left.

| Level | Operators |
| --- | --- |
| 1 | `\|\|` |
| 2 | `&&` |
| 3 | `==` `!=` |
| 4 | `<` `<=` `>` `>=` |
| 5 | `+` `-` |
| 6 | `*` `/` `%` |
| 7 | `-` `!` before a value |
| 8 | calls and brackets |

### Values and operators

There are four types: `int` (a signed 64-bit integer), `bool`, `string` and `nil`. A variable can hold any type, and can change type.

| Operators | Accept | Give |
| --- | --- | --- |
| `+` | two ints, or two strings, which are joined | the same type |
| `-` `*` `/` `%` | two ints | int |
| `<` `<=` `>` `>=` | two ints | bool |
| `==` `!=` | any two values | bool |
| `&&` `\|\|` | two bools | bool |
| `-` before a value | int | int |
| `!` before a value | bool | bool |

1. The left side is evaluated before the right side. Types are checked after both.
2. Division rounds towards zero, and `%` takes the sign of the left side. So `-7 / 2` is `-3` and `-7 % 2` is `-1`. TypeScript's `%` and C++ do the same.
3. A result that doesn't fit in 64 bits is an error, never a wrong answer. The smallest integer divided by `-1` is such a result. `%` with those two operands is the same error.
4. Values of different types are never equal: `1 == true` is `false`.
5. `&&` and `||` stop early. `false && x` is `false` and `true || x` is `true`, and `x` is never evaluated, whatever it is. The left side's type is checked before the right side runs.

### Variables and scopes

6. `let` evaluates its expression, then makes a new name in the current scope. The same name can't be made twice in one scope.
7. Every block has its own scope, which ends with the block. A `while` body gets a new scope each time round. An inner name hides an outer one with the same spelling.
8. Because the value comes first, `let x = x + 1;` in an inner block reads the outer `x`.
9. Assignment evaluates its expression, then changes the nearest name. It never makes a new one.
10. A condition must be a bool. There are no "truthy" values.

### Functions

11. Functions can only be declared at the top level, never inside a block or another function.
12. All the functions in a source are declared before its first statement runs. So a function can be called above its declaration, and two functions can call each other.
13. A function sees its parameters, its own names and the global names. It never sees the names of its caller. Global names are the ones made by `let` outside every block. The function sees them as they are when it runs, even if they were made below its declaration.
14. The parameters and the body share one scope, so `fn f(a) { let a = 1; }` is an error when it runs.
15. A call checks that the function exists, then the number of arguments, then evaluates the arguments from left to right, then checks the call limit.
16. `return` ends the function at once, even inside loops. `return;`, or reaching the end of the body, gives `nil`.
17. Functions are not values. They have names of their own, so a variable `f` and a function `f` can both exist: `f` means the variable and `f()` calls the function. So the core has no closures: rules 11 and 17 leave no way to make one. An extension adds them.

### Limits

18. **Nesting.** Each open bracket, prefix operator, call, block or `else if` that is inside another is one level. Your parser must accept 100 levels and must refuse 100,000 with `nested too deeply`. The exact limit in between is your choice, and 200 is sensible. A program with many short statements isn't deep.
19. **Calls.** Up to 200 calls can be active at once. The next one is an error.
20. **Long chains.** `1 + 1 + 1 + …` with 1,000 operators must work.

Your parser and evaluator are recursive, so these limits protect Blood's own stack. They aren't a complete guard. A program that is deep in more than one way at once can still overflow the stack. Examples are nested blocks, nested operators such as `(1 + (1 + …))`, or a long chain of operators, each inside deep recursion. Brackets alone don't do it, because the tree doesn't keep them. A chain of many thousands of operators can overflow the stack on its own. The core accepts that, and report question 3 asks about it.

## 4. Specification

The program has four parts. The function names and signatures below are the contract that your tests rely on, so keep them. Everything else is your design: the token type, the tree, the scopes and the helpers.

These signatures compile with Blood 0.0.21.

### Project layout

| File | Holds | `needs` |
| --- | --- | --- |
| `lexer.blood` | `SyntaxError`, tokens and the lexer | None |
| `parser.blood` | The tree, the parser and the printer | None |
| `output.blood` | The `Output` service and its `Stdout` layer | The layer needs `Stdio` |
| `eval.blood` | `RuntimeError`, values, scopes and `Session` | Only `Output` |
| `main.blood` | The prompt, the command line and `main` | `Stdio`, `Fs`, `Env` |
| `*_tests.blood` | Tests | Captured only |

Every file starts with `namespace tiny`. Names that start with `t_` or `T_`, and the types `TValue` and `TCase`, are taken by the supplied tests.

### Part A: Lexer

```rust
@derive(Eq, Show)
pub struct SyntaxError { pub line: u64, pub column: u64, pub message: str }

pub fn tokens_text(source: str) -> str fails { SyntaxError }
```

- **A1.** `tokens_text` lexes the whole source and returns one line per token: `LINE:COLUMN`, a space, then the token. Every line ends with a new line character.
- **A2.** A number is shown as `number 42`, a name as `name x`, a string as `string "a\n"` and the end of the source as `end`. Keywords and symbols are shown as themselves. The end is always the last token.
- **A3.** A string is shown in quotes, with the four escapes written back as escapes. Every other character is shown as it is.
- **A4.** Lines and columns count from 1. A column counts characters, not bytes, and a tab is one character. A position is where the token starts. The end is at the position just after the last character of the source.
- **A5.** The lexer reads from left to right and fails at the first thing it can't accept. So `"a\q` without a closing quote is an unknown escape, not an unterminated string. The messages are in section 5.

`tokens_text` exists so that you can test the lexer without fixing its design. Your parser should use the real tokens, not this text.

### Part B: Parser and printer

```rust
pub struct Program

pub fn parse(source: str) -> Program fails { SyntaxError }
pub fn Program.to_text(p: Program) -> str
```

`Program` needs private fields. Choose them yourself.

- **B1.** `parse` follows the grammar and the precedence table. The lexer reads the whole source first, so a bad token anywhere is reported before any parser error.
- **B2.** The parser reports the first error in reading order, at the token that doesn't fit.
- **B3.** `return` outside a function, a function inside a block, a function name used twice in one source, and a parameter name used twice in one function are also syntax errors.
- **B4.** Deep nesting is refused as rule 18 says.
- **B5.** `Program.to_text` writes the tree back as Tiny source in one fixed layout:
  - Every binary expression is written `(left op right)`, and every prefix expression `(-x)` or `(!x)`. There are no other brackets around expressions. The brackets of the source are not kept.
  - Numbers, names, `true`, `false` and `nil` are written plainly, and strings as in A3. A call is `f(a, b)`.
  - Functions and statements are written in the order in which they stand in the source, so `Program` has to remember that order.
  - Each statement is on its own line and indented by four spaces per block. A block opens with `{` at the end of a line and closes with `}` on its own line, even when it is empty.
  - The first lines are `let x = E;`, `x = E;`, `print E;`, `E;`, `if E {`, `while E {`, `{` and `fn f(a, b) {`, where `E` is an expression.
  - `else` is written `} else {`. `else if` is written in its long form: an `else` block that holds one `if`.
  - `return;` is written `return nil;`.
  - Every line ends with a new line character. An empty program is an empty string.
- **B6.** Parsing the text from `to_text` and printing it again gives the same text, as long as that text is inside your own nesting limit. The printed text can be nested more deeply than the source, because every operator adds a bracket: a chain of 1,000 operators prints as 1,000 nested brackets. Your parser may refuse such a text with `nested too deeply`.

### Part C: Evaluator

```rust
pub service Output {
    fn print_line(line: str) fails { std.sys.IoError }
}
pub layer Output.Stdout: Output needs { std.sys.Stdio }

@derive(Eq, Show)
pub struct RuntimeError { pub line: u64, pub column: u64, pub message: str }

pub struct Session

pub fn Session.new() -> Session
pub fn Session.run(mut s: Session, source: str)
    needs { Output }
    fails { SyntaxError, RuntimeError, std.sys.IoError }
```

`Session` also needs private fields of your choice.

- **C1.** `Output.Stdout` writes the line and a new line character to standard output.
- **C2.** `print` calls `Output.print_line` once with the value as text: an int in decimal, `true`, `false`, `nil`, or the characters of a string without quotes.
- **C3.** `Session.run` parses the source and then runs it by the rules in section 3. After a syntax error, nothing has run and the session is unchanged.
- **C4.** A mistake in a Tiny program is always a `RuntimeError`, and never a Blood trap. The messages are in section 5.
- **C5.** A session keeps its global variables and functions from one `run` to the next. A later source may declare a function again, and the new one replaces the old one everywhere. A global variable can't be made twice.
- **C6.** After a runtime error, the session keeps what the source had already done: its output, changes to variables, new global names and all of its functions. Names from unfinished blocks and calls are gone, and the call count is back to zero.

A service is a list of functions that somebody else provides, much like an interface that you pass in. A layer is one implementation. This example has nothing to do with Tiny:

```rust
service Greeter {
    fn greet(name: str) -> str
}

layer Greeter.Loud: Greeter {
    fn greet(name: str) -> str { "HELLO, $name!" }
}

fn welcome() -> str needs { Greeter } { Greeter.greet("Ada") }

test "loud greeting" {
    provide { Greeter.Loud } { assert welcome() == "HELLO, Ada!" }
}
```

### Part D: Prompt and command line

```rust
pub fn run_prompt()
    needs { std.sys.Stdio }
    fails { std.sys.IoError, std.Malformed, std.io.TooLong }
```

- **D1.** `run_prompt` makes one session. Then it repeats: write `tiny> ` with no new line, read a line, and run that line as a source. Positions start again at 1:1 for each line.
- **D2.** Syntax and runtime errors go to standard error, each on its own line, and the prompt goes on. If reading itself fails, because a line isn't valid UTF-8 or is longer than `StdinLineReader` allows, `run_prompt` passes the error on and the program ends with status 1. That doesn't count as a crash.
- **D3.** A line that is only `quit`, with or without blanks around it, ends the prompt. At the end of input, the prompt writes a new line character and ends.

| Command | Behaviour |
| --- | --- |
| `blood run` | The prompt |
| `blood run -- FILE` | Run the file |
| `blood run -- --ast FILE` | Print `Program.to_text`, and run nothing |
| `blood run -- --tokens FILE` | Print `tokens_text`, and run nothing |

- **D4.** Results go to standard output and errors to standard error.
- **D5.** The exit status is 0 for success and for the end of the prompt, 1 for a syntax or runtime error in a file, and 2 for wrong arguments or a file that can't be read.
- **D6.** An unknown option, two files, or `--ast` or `--tokens` without a file are wrong arguments. They print a usage message of your own wording to standard error, and nothing else. A file that is missing or isn't valid UTF-8 prints `cannot read 'FILE'`, with the path as it was given. What happens with `--ast` and `--tokens` together, with an option after the file, or with `--help` is your choice.

## 5. Expected outcomes

Your output should match these samples exactly, including the message wording. The samples come from a separate reference program written in Python.

### A small program

`tree.tiny`:

```text
let n = 3;
if n < 0 { print "neg"; } else if n == 0 { print "zero"; } else { print -n * 2 + 1; }
```

`blood run -- tree.tiny` prints `-5`. `blood run -- --ast tree.tiny` prints:

```text
let n = 3;
if (n < 0) {
    print "neg";
} else {
    if (n == 0) {
        print "zero";
    } else {
        print (((-n) * 2) + 1);
    }
}
```

`blood run -- --tokens tree.tiny` starts and ends like this:

```text
1:1 let
1:5 name n
1:7 =
1:9 number 3
1:10 ;
2:1 if
...
2:83 ;
2:85 }
3:1 end
```

The program at the start of section 3 prints 2, 3, 5, 7, 11, 13, 17 and 19, then `done!`, each on its own line.

### A session at the prompt

```text
tiny> let x = 20;
tiny> fn double(n) { return n * 2; }
tiny> print double(x) + 2;
42
tiny> print y;
runtime error at 1:7: unknown name 'y'
tiny> print 1 +;
syntax error at 1:10: expected an expression, found ';'
tiny> print x;
20
tiny> quit
```

### Error lines

The prompt and the command line write errors like this:

```text
syntax error at LINE:COLUMN: MESSAGE
runtime error at LINE:COLUMN: MESSAGE
```

### Lexer messages

| Message | Position |
| --- | --- |
| `unexpected character '@'` | The character, shown whole even if it isn't ASCII. A single `&` or `\|` is unexpected too |
| `unterminated string` | The opening quote. A string ends badly at a new line or the end of the source, also right after a `\` |
| `unknown escape '\q'` | The `\` |
| `number is too large` | The first digit |

### Parser messages

| Message | Position |
| --- | --- |
| `expected X, found Y` | The token Y |
| `functions can only be declared at the top level` | The `fn` |
| `'return' outside a function` | The `return` |
| `function 'f' is already declared` | The second name |
| `parameter 'a' is already declared` | The second name |
| `nested too deeply` | Your choice |

`X` is one of these:

- `';'`, `'='`, `'('`, `')'`, `'{'` or `'}'` where only that symbol fits. After a complete expression, only the symbol that closes the statement or bracket is named, not the operators that could also follow. After `else`, the message names only `'{'`, although `if` could follow too.
- `',' or ')'` after a parameter or an argument.
- `a name` after `let`, after `fn`, and for a parameter.
- `an expression` where a value, a prefix operator or `(` must start. This is also the message for a statement that can't start with the token, such as `else` or an extra `}`.

Where an empty list was possible, as in `fn f(1)` or `f(;`, the message still names only `a name` or `an expression`.

`Y` is `end of input`, `a string`, or the token in single quotes. A number shows its value, such as `'7'`. A block that never closes says `expected '}', found end of input`.

### Runtime messages

`T` and `U` stand for type names: `int`, `bool`, `string` or `nil`.

| Message | Position |
| --- | --- |
| `cannot apply '+' to T and U` | The operator |
| `cannot apply '-' to T` | The prefix operator |
| `left side of '&&' must be bool, not T` | The operator |
| `right side of '&&' must be bool, not T` | The operator |
| `division by zero` | The `/` or `%` |
| `integer overflow` | The operator, including a prefix `-` |
| `condition must be bool, not T` | The `if` or `while` |
| `unknown name 'x'` | The name |
| `'x' is already declared in this scope` | The name after `let` |
| `unknown function 'f'` | The name in the call |
| `wrong number of arguments for 'f': expected 2, got 3` | The name in the call |
| `too many nested calls` | The name in the call |

One surprise is correct: `print -9223372036854775808;` says `number is too large` at 1:8. The number is read before the minus sign is applied to it. The smallest integer has to be written `-9223372036854775807 - 1`. C++ has the same problem.

## 6. Acceptance criteria

A submission is accepted for full marking when every item below passes. Tick each one only after an automated test or a manual run proves it.

### Lexer

- [ ] **AC1.** Every keyword, symbol, number, name and string becomes the right token at the right position. The longest token wins.
- [ ] **AC2.** Blanks and comments disappear, and don't disturb positions. In `"héllo" x`, the name `x` is at column 9.
- [ ] **AC3.** Each of the four lexer errors has the right message and position.

### Parser and printer

- [ ] **AC4.** Every operator level groups as the table says. `a || b && c == d < e + f * g;` prints as `(a || (b && (c == (d < (e + (f * g))))));`
- [ ] **AC5.** Every statement prints in the layout of B5.
- [ ] **AC6.** Every syntax error has the right message and position.
- [ ] **AC7.** 100 nested brackets, prefix operators, blocks, calls or `else if`s work. 100,000 give `nested too deeply` and never crash. A chain of 1,000 operators parses and runs.

### Evaluator

- [ ] **AC8.** Every operator gives the right value, or the right type error.
- [ ] **AC9.** Overflow and division by zero are runtime errors for `+`, `-`, `*`, `/`, `%` and prefix `-`.
- [ ] **AC10.** `&&` and `||` skip their right side when the left side decides.
- [ ] **AC11.** Variables, scopes, `if` and `while` follow rules 6 to 10.
- [ ] **AC12.** Functions follow rules 11 to 17.
- [ ] **AC13.** With `fn down(n) { if n == 0 { return 0; } return 1 + down(n - 1); }`, `print down(199);` prints 199 and `print down(200);` fails with `too many nested calls`.
- [ ] **AC14.** A session remembers variables and functions, and is ready to use after an error.
- [ ] **AC15.** Random programs survive a round trip, and random expressions give the values that the test generator worked out.

### Prompt and command line

- [ ] **AC16.** The session in section 5 works as shown.
- [ ] **AC17.** Files, `--ast`, `--tokens` and the exit statuses follow Part D.

### Quality

- [ ] **AC18.** `blood check` and `blood test` finish without errors, and `blood lint` shows no warnings about your own source files. There is one exception: warnings named `unwired_export` are normal while only tests call a function, which is common before milestone 8. Any other warning fails `check_cli.sh`. Lines marked `advice` and warnings about `*_tests.blood` files don't count.
- [ ] **AC19.** `lexer.blood` and `parser.blood` contain no `needs` clause, and `eval.blood` needs only `Output`.
- [ ] **AC20.** A release build made with `blood build -o ./tiny` runs a file.

### Required tests

The supplied test pack checks the acceptance criteria, but it doesn't count towards the Tests marks. Write your own as well. Include at least one test of each kind:

1. **Example tests** for AC1 to AC14, at least one for each.
2. **A round-trip property test.** Generate random source, and check that `to_text` of the parsed text gives the same text again.
3. **A comparison with a slow model.** Write a second evaluator that never builds a tree. It works on the text from `to_text` for expressions with `+`, `-` and `*`: find a pair of brackets with no brackets inside, replace it with its value, and repeat until only a number is left. Check that both evaluators agree on random expressions.
4. **A simulated session** that feeds typed lines to `run_prompt` and checks the output.

Property tests and simulated sessions take these forms:

```rust
test "printing a tree and parsing it again changes nothing" (seed: u64) {
    let random = std.tape.fresh(seed)
    // Use random.pick(n) to choose a number below n.
}

test "a short session" {
    provide { std.sys.Stdio.Capture } {
        std.sys.Stdio.Capture.feed_text("let x = 2;\nprint x * 21;\nquit\n")
        run_prompt()?
        assert std.sys.Stdio.Capture.stdout_text()? == "tiny> tiny> 42\ntiny> "
    }
}
```

A test that takes `(seed: u64)` runs once for each of eight seeds. Don't take a `std.Tape` as a parameter here. Those tests run in Blood's slower virtual machine, which can't capture output and runs out of memory on long random tests.

## 7. Marking scheme

The core assignment is worth 100 marks, and 50 is a pass. Extensions can add up to 10, with the total capped at 100.

| Component | Marks | Full marks | Pass level |
| --- | --- | --- | --- |
| Lexer (Part A) | 10 | AC1 to AC3 pass | Correct tokens for the sample program |
| Parser and printer (Part B) | 20 | AC4 to AC7 pass | Expressions print with correct brackets |
| Evaluator (Part C) | 25 | AC8 to AC15 pass | Variables, `if` and `while` work |
| Prompt and command line (Part D) | 10 | AC16, AC17 and AC20 pass | A file runs |
| Tests | 15 | All four kinds, and a deliberate bug makes one fail | Example tests for precedence and scopes |
| Code quality | 10 | AC18 and AC19 pass, clear names, small functions, no needless `.clone()` | Readable, with parsing kept apart from running |
| Report | 10 | Specific answers with examples from your code | Every question answered |

### Deductions

- **Doesn't compile with the pinned version:** maximum 40 marks overall.
- **A Tiny program or typed line crashes the interpreter:** 5 marks for each distinct cause, up to 15. The stack overflows that section 3 accepts don't count.
- **Output wording differs from section 5:** 1 mark for each message, up to 5.

## 8. Milestones and submission

Work in this order and commit after each milestone. Each one leaves you with a program that runs.

1. **Setup:** the project checks, tests and runs. If your work isn't in Git yet, run `git init` before your first commit.
2. **Tokens:** `tokens_text` passes AC1 to AC3. Let `main` print the tokens of a fixed line.
3. **Expressions:** `parse` and `to_text` work for `print` and expression statements, with the nesting limit of rule 18. Without the limit, the AC7 tests end in a stack overflow. Names parse, but calls can wait. Let `main` print the tree of a fixed line.
4. **Calculator:** `Session.run` evaluates those same statements. Every name is an unknown name for now. Let `main` run a fixed line.
5. **Variables and control flow:** add `let`, assignment, blocks, `if` and `while` to the parser, the printer and the evaluator. Blocks and `else if` count as nesting.
6. **Functions:** add `fn`, `return`, calls and the call limit. Nested calls count as nesting too. The random tests now run too.
7. **Prompt:** `run_prompt` works, and `main` starts it.
8. **Finish:** files, options, your own tests, lint, release build and report.

### When to add each supplied test file

Copy each file from `supplied-tests/` into `tiny/` only once the code it needs exists. If a test file names something that doesn't exist yet, `blood test` fails and may run no tests at all. Give your own test files other names, such as `my_tests.blood`, because copying a supplied file replaces one with the same name.

| Milestone | Add | Needs |
| --- | --- | --- |
| 2 | `lexer_tests.blood` | Part A |
| 3 | `expression_tests.blood` | `parse` and `to_text` for expressions |
| 4 | `calculator_tests.blood` | `Output`, `RuntimeError` and `Session` for expressions |
| 5 | `control_tests.blood` | Variables, blocks, `if` and `while` in Parts B and C |
| 6 | `function_tests.blood` | All of Parts A, B and C |
| 6 | `property_tests.blood` | All of Parts A, B and C |
| 7 | `prompt_tests.blood` | `run_prompt` |
| 8 | `check_cli.sh` | Part D |

Keep this order. The later files use helpers from `expression_tests.blood` and `calculator_tests.blood`. Run the script from inside `tiny/` with `sh check_cli.sh`.

### What to submit

- [ ] A Git repository with your source, tests and `package.blood`
- [ ] A `README.md` that says how to build, run and test the interpreter, with a short tour of the language
- [ ] A `REPORT.md` of 600 to 900 words
- [ ] Two Tiny programs of your own, of at least 15 lines each, with their output

### Report questions

1. How do the nodes of your tree own each other? What else did you consider, and what would it change about dropping, copying and passing nodes?
2. While a function runs, your evaluator reads that function's body and changes variables. How do your parameters say so? Now add a line that declares a new function from inside the code that runs statements. What does the compiler say, and what is it protecting you from?
3. Write a Tiny program that stays inside both limits of section 3 but still needs a very deep stack. What happens, and why can neither limit see it? How would a bytecode machine avoid the problem?
4. Which runtime errors in section 5 could a checker find before the program runs? Which could it never find in every case, and why?
5. Follow `print 1 + 2 * 3;` through your program, with the function that handles each step. Then list the steps that Blood still has to do after its own tree to produce machine code.

### Hints

- **Positions:** advance through the source in one small function that updates the offset, the line and the column together. In UTF-8, the second and later bytes of a character all have the form `10xxxxxx`.
- **Slices:** `source[a..b]` is a view. If the compiler says `view_escapes` or `cannot move out of read parameter`, you are keeping something you only borrowed. `.clone()` the part you keep.
- **Precedence:** one function with a "minimum level" parameter handles all six binary levels. Work out `10 - 4 - 3` on paper first. The level that you pass for the right side decides which way it groups.
- **Trees:** a Blood enum can contain itself, with no `Box`. A `Vec` of nodes with index links also works.
- **Error messages:** write one function that describes a token and one that builds "expected X, found Y". Every parser error then takes one line.
- **Reading and changing:** while you hold a view of a function's body, nothing you call may change the table of functions. Blood follows this through calls and refuses with `live_view`. Rule 12 helps you: declare every function first, and the table never changes while the source runs.
- **Return:** `return` isn't an error, so don't use `fails` for it. Let the function that runs a statement say how it ended.
- **After an error:** `?` leaves your function at once, so code that closes a scope after it doesn't run. Decide where a session cleans up.
- **Overflow:** plain `+` on `i64` stops the whole program when it overflows. See `blood map --sig std.i64.checked_add` and its neighbours.
- **Input:** see `std.io.StdinLineReader`, and create it once, before the prompt's loop. `std.sys.Fs.read_text` reads a file and `std.os.args()` gives the arguments. `main` may return a `u8`, which becomes the exit status. If you want help with the options, read `blood show cli.Command`.
- **Providing a layer:** a test and `main` can provide any layer. Any other function can use `provide { Output.Stdout }` only if its own `needs` names `std.sys.Stdio`, as `run_prompt` does. To capture the output of a session in a test helper, use two functions. `t_session` and `t_step` in `calculator_tests.blood` show how.
- **Test names:** a test with a one-word name clashes with a function of that name. Use several words.

### Extensions (up to 10 marks)

| Extension | Marks |
| --- | --- |
| Compile the tree to bytecode for a stack machine, with Tiny calls that don't use Blood's stack. Pass the same tests, show that a limit of 100,000 calls would be safe, and time `fib(25)` both ways | 6 |
| Closures: allow functions inside blocks and as values. A closure must see later changes to the variables it captured. Say who owns a captured variable after its block ends | 5 |
| A `--check` option that reports unknown functions, wrong argument counts and certain type errors before running, each with a position | 3 |
| Constant folding with a `--fold` option. `1 / 0` must still fail only when it runs. Show with random programs that the output never changes | 2 |
| A friendlier prompt: show the value of a lone expression, and read more lines while a `{` or `(` is open | 2 |

If an extension changes a rule that the supplied tests check, turn it on with an option or keep it on its own branch.

## References

- [Crafting Interpreters](https://craftinginterpreters.com/contents.html), a free book. Part II builds a tree-walking interpreter in Java, and Part III a bytecode one in C.
- [A map of the territory](https://craftinginterpreters.com/a-map-of-the-territory.html), its chapter on the stages of a compiler
- [Parsing expressions by precedence climbing](https://eli.thegreenplace.net/2012/08/02/parsing-expressions-by-precedence-climbing)
- [Simple but powerful Pratt parsing](https://matklad.github.io/2020/04/13/simple-but-powerful-pratt-parsing.html)
- [Language guide](https://github.com/anomalyco/blood/blob/HEAD/docs/guide/language.md)
- [Ownership guide](https://github.com/anomalyco/blood/blob/HEAD/docs/guide/ownership.md)
- [Effects and errors guide](https://github.com/anomalyco/blood/blob/HEAD/docs/guide/effects.md)
- [Testing guide](https://github.com/anomalyco/blood/blob/HEAD/docs/guide/testing.md)
- [Common traps](https://github.com/anomalyco/blood/blob/HEAD/docs/guide/traps.md)
