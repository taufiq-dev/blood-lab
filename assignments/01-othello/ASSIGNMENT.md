# Assignment: Terminal Othello in Blood

Dec 24, 2026

Build a complete Othello game that runs in the terminal, with a two-player mode, a computer opponent and automated tests. It is an individual assignment worth 100 marks.

## 1. Overview

You will write the game from an empty project, using only Blood and its standard library. No starter code is given beyond what `blood new` creates.

### Learning outcomes

By the end you should be able to:

1. Model a problem with Blood structs, enums, `Option` and `match`.
2. Choose correctly between read, `mut` and `move` parameters, and explain each choice.
3. Report expected errors with `fails`, and handle them with `?`, `??` and `try`/`catch`.
4. Separate pure logic from input and output using `needs`.
5. Test a program with example tests, property tests and simulated input.
6. Implement minimax search, then test that alpha-beta pruning gives the same answers.

### Assumed knowledge

You can already program in another language and understand loops, functions, recursion and arrays. No Blood experience is assumed.

### Constraints

- Use only `std` and the bundled `cli` command-line parser for the 100 core marks. The `tui` package is allowed only for extensions.
- Don’t use `std.Unsafe` or C code.
- Write the game logic yourself. You may use documentation, and AI tools for explanations and review. Record any AI help in your report.

## 2. Installation and setup

This assignment targets Blood 0.0.21. Blood is early pre-alpha, so pin that version to stop an update from breaking your work.

### Requirements

| Platform | What you need |
| --- | --- |
| macOS 15 or newer, Apple silicon | Xcode Command Line Tools |
| Linux x86-64 | glibc 2.27+, Clang 16+, Intel Haswell or AMD Zen CPU or newer |
| Linux arm64 | glibc 2.27+, Clang 16+, AWS Graviton2 or Raspberry Pi 5 CPU or newer |
| Windows 10 or 11, x86-64 | Experimental: follow the [Windows guide](https://github.com/anomalyco/blood/blob/HEAD/docs/windows-bootstrap.md) |

Intel Macs can’t run the compiler.

### Install Blood (macOS and Linux)

1. On a Mac, install the command line tools if you don’t have them:

```sh
xcode-select --install
```

2. Download the installer and read it before you run it:

```sh
curl -fsSLO https://github.com/anomalyco/blood/raw/HEAD/tools/install/install.sh
less install.sh
sh install.sh --version 0.0.21
```

3. Add Blood to your `PATH`. Put the same line in `~/.zshrc` or `~/.bashrc` to keep it:

```sh
export PATH="$HOME/.blood/bin:$PATH"
blood --version
```

### Create the project

> In `blood-lab` this step is already done: the project is in `othello/`, pinned to 0.0.21. Skip `blood new` and `git init`, and run only `blood check`, `blood test` and `blood run` from inside `othello/`.

```sh
blood new othello
cd othello
blood toolchain use 0.0.21
git init
blood check
blood test
blood run
```

Setup is complete when `blood test` passes and `blood run` prints `hello from othello`.

### Everyday commands

| Command | Use |
| --- | --- |
| `blood check` | Check types and ownership without building |
| `blood test` | Run the tests |
| `blood test -k "pass"` | Run only tests whose name contains “pass” |
| `blood run -- --ai white` | Run the game with arguments |
| `blood lint` | Find style problems |
| `blood build -o ./play` | Build a release program |
| `blood guide ownership` | Read an offline reference card |

Editor extensions for VS Code, Zed and Neovim are in the repository’s [`editors` folder](https://github.com/anomalyco/blood/tree/HEAD/editors).

## 3. Game rules

Implement these rules exactly. Black is `X`, White is `O`, and Black moves first.

1. The board is 8 × 8. Columns are `a` to `h` from left to right, and rows are `1` to `8` from top to bottom.
2. The game starts with White on d4 and e5, and Black on e4 and d5.
3. A move places one disc on an empty square. It must trap at least one straight, unbroken line of opposing discs between the new disc and another disc of the mover’s colour.
4. Lines run in all eight directions: horizontal, vertical and diagonal.
5. Every trapped line flips, not only the longest one. Flipped discs don’t trigger further flips.
6. A player with no legal move passes automatically. A player who has a legal move can’t pass.
7. The game ends when neither player can move, even if the board still has empty squares.
8. The player with more discs wins. Equal counts are a draw.

## 4. Specification

The program has four parts. The function names and signatures below are the contract your tests rely on, so keep them. You may add your own helpers.

These signatures compile with Blood 0.0.21.

### Project layout

| File | Holds | May use `Stdio` |
| --- | --- | --- |
| `board.blood` | Board, rules, parsing and drawing to a string | No |
| `ai.blood` | Scoring and search | No |
| `game.blood` | The turn loop | Yes |
| `main.blood` | Command-line arguments and `main` | Yes |
| `*_tests.blood` | Tests, beside the file they cover | Captured only |

Every file starts with `namespace othello`. Files in the same namespace can use each other’s items without imports.

### Part A: Board and rules

Squares are numbered 0 to 63, row by row: a1 is 0, h1 is 7, a2 is 8 and h8 is 63. The index is `row * 8 + column`, counting both from 0.

```rust
@derive(Copy, Eq, Show)
pub enum Disc { Black, White }

@derive(Copy, Eq, Show)
pub enum MoveError { BadSquare, Illegal }

pub struct Board { priv cells: [Option<Disc>; 64] }

pub fn Disc.other(d: Disc) -> Disc

pub fn Board.new() -> Board
pub fn Board.parse(text: str) -> Option<Board>
pub fn Board.at(b: Board, sq: u64) -> Option<Disc>
pub fn Board.count(b: Board, who: Disc) -> u64
pub fn Board.flips(b: Board, sq: u64, who: Disc) -> Vec<u64>
pub fn Board.legal_moves(b: Board, who: Disc) -> Vec<u64>
pub fn Board.play(mut b: Board, sq: u64, who: Disc) -> u64 fails { MoveError }
pub fn Board.render(b: Board, hints: Option<Disc>) -> str

pub fn parse_square(text: str) -> u64 fails { MoveError }
pub fn square_name(sq: u64) -> str
```

- **A1.** `Board.new` returns the opening position from rule 2.
- **A2.** `Board.parse` reads eight lines of eight characters: `.`, `X` or `O`. It returns `.None` for anything else. Use it to set up test positions.
- **A3.** `Board.flips` returns the squares that would flip, in any order. It returns an empty list when the move is illegal or the square is occupied.
- **A4.** `Board.legal_moves` returns legal squares in ascending order.
- **A5.** `Board.play` places the disc, flips the trapped lines and returns the number flipped. If the move is illegal, it fails with `.Illegal` and leaves the board unchanged. A square above 63 fails with `.BadSquare`.
- **A6.** `Board.render` draws the board as shown in section 5. With `hints` set, that player’s legal moves appear as `*`.
- **A7.** `parse_square` accepts `d3` and `D3`, ignores surrounding spaces, tabs and line endings, and fails with `.BadSquare` for anything else.

### Part B: Computer opponent

```rust
pub fn evaluate(b: Board, who: Disc) -> i64
pub fn minimax(b: Board, who: Disc, depth: u64) -> i64
pub fn alpha_beta(b: Board, who: Disc, depth: u64) -> i64
pub fn best_move(b: Board, who: Disc, depth: u64) -> Option<u64>
pub fn count_sequences(b: Board, who: Disc, depth: u64) -> u64
```

- **B1.** `evaluate` is `who`’s discs minus the opponent’s discs.
- **B2.** `minimax` returns the best score `who` can force, looking `depth` turns ahead. At depth 0, or when neither player can move, it returns `evaluate`.
- **B3.** A pass uses one turn of depth.
- **B4.** `alpha_beta` returns the same score as `minimax` for every position and depth.
- **B5.** `best_move` uses `alpha_beta` and needs a depth of at least 1. If several moves share the best score, it picks the lowest square number. It returns `.None` when there is no legal move.
- **B6.** `count_sequences` counts the distinct move sequences of length `depth`. A pass counts as one move, and a finished game counts as 1.

### Part C: Game loop

```rust
@derive(Copy, Eq)
pub enum Player { Human, Computer { depth: u64 } }

pub fn run_game(black: Player, white: Player)
    needs { std.sys.Stdio }
    fails { std.sys.IoError, std.Malformed, std.io.TooLong }
```

```text
Each turn:
  1. Draw the board.
  2. Can this player move?
       yes -> get a move.
                legal   -> place and flip, switch player, next turn
                illegal -> show an error, ask the same player again
       no  -> can the opponent move?
                yes -> announce the pass, switch player, next turn
                no  -> game over
```

- **C1.** Each turn shows the board with hints, the score, then the prompt.
- **C2.** Invalid and illegal input shows a message and asks the same player again. It never ends the program.
- **C3.** Passes are automatic and announced.
- **C4.** Typing `quit`, or reaching the end of input, prints `Game abandoned.` and ends normally.
- **C5.** At the end, show the final board without hints, the score and the result.

### Part D: Command line

| Command | Behaviour |
| --- | --- |
| `blood run` | Two human players |
| `blood run -- --ai white` | You play Black, computer plays White at depth 4 |
| `blood run -- --ai black --depth 2` | Computer plays Black at depth 2 |
| `blood run -- --ai both --depth 3` | Computer plays itself |

- **D1.** `--ai` accepts `none`, `black`, `white` or `both`, and defaults to `none`.
- **D2.** `--depth` accepts 1 to 8 and defaults to 4.
- **D3.** Any other value prints a helpful message to standard error and exits with a non-zero status.
- **D4.** A finished or abandoned game exits with status 0.

## 5. Expected outcomes

Your output should match these samples exactly, including the message wording. The boards and results come from a separate reference program written in Python.

### Opening turn

```text
  a b c d e f g h
1 . . . . . . . .
2 . . . . . . . .
3 . . . * . . . .
4 . . * O X . . .
5 . . . X O * . .
6 . . . . * . . .
7 . . . . . . . .
8 . . . . . . . .
Black (X): 2  White (O): 2
Black (X) to move: 
```

### After Black plays d3

```text
  a b c d e f g h
1 . . . . . . . .
2 . . . . . . . .
3 . . * X * . . .
4 . . . X X . . .
5 . . * X O . . .
6 . . . . . . . .
7 . . . . . . . .
8 . . . . . . . .
Black (X): 4  White (O): 1
White (O) to move: 
```

### Messages

| Situation | Output |
| --- | --- |
| Input isn’t a square, such as `z9` | `Enter a square such as d3, or quit.` |
| Legal square, illegal move | `a1 is not a legal move.` |
| Forced pass | `Black (X) has no legal move and passes.` |
| Computer moves | `White (O) plays c3.` |
| Win | `Game over: Black wins 13-0.` |
| Draw | `Game over: draw 32-32.` |
| Quit or end of input | `Game abandoned.` |

A win shows the winner’s score first.

### A complete short game

Entering `d3 c3 f5 f4 f3 d2 d1 e3 b3`, one move per line, wipes out White in nine moves:

```text
  a b c d e f g h
1 . . . X . . . .
2 . . . X . . . .
3 . X X X X X . .
4 . . . X X X . .
5 . . . X X X . .
6 . . . . . . . .
7 . . . . . . . .
8 . . . . . . . .
Black (X): 13  White (O): 0
Game over: Black wins 13-0.
```

## 6. Acceptance criteria

A submission is accepted for full marking when every item below passes. Tick each one only after an automated test or a manual run proves it.

### Board and rules

- [ ] **AC1.** Black’s opening moves are exactly d3, c4, f5 and e6.
- [ ] **AC2.** After d3, White’s moves are exactly c3, e3 and c5, and the score is 4–1.
- [ ] **AC3.** Playing an illegal move fails with `.Illegal` and leaves every square unchanged.
- [ ] **AC4.** Lines never wrap around the board edge. With only `X` on g3 and `O` on h3, Black has no legal move and White’s only move is f3.
- [ ] **AC5.** `count_sequences` from the opening matches the table below.

| Depth | 1 | 2 | 3 | 4 | 5 | 6 | 7 |
| --- | --- | --- | --- | --- | --- | --- | --- |
| Sequences | 4 | 12 | 56 | 244 | 1,396 | 8,200 | 55,092 |

### Passing and ending

- [ ] **AC6.** After `c4 c3 e6 b4 a4 a5 c2 a3`, Black passes automatically. White’s moves are then exactly d2 and f4.
- [ ] **AC7.** The nine-move game in section 5 ends immediately with Black winning 13–0.
- [ ] **AC8.** `quit` and end of input both stop the game cleanly with status 0.

### Input

- [ ] **AC9.** `d3`, `D3` and ` d3 ` with spaces all work.
- [ ] **AC10.** An empty line, `z9`, `a0`, `a9`, `d33`, `3d` and `é` never crash the program or lose the turn.

### Computer opponent

- [ ] **AC11.** `best_move` matches this table for White in the AC6 position, after Black has passed.

| Depth | Best move | Score for White |
| --- | --- | --- |
| 1 | f4 | 3 |
| 2 | f4 | 0 |
| 3 | f4 | 5 |
| 4 | d2 | -2 |

- [ ] **AC12.** `alpha_beta` and `minimax` agree on at least 100 positions reached by random play, at depths 1 to 4.
- [ ] **AC13.** Computer against computer finishes with these scores.

| Depth | Black | White | Winner |
| --- | --- | --- | --- |
| 1 | 19 | 45 | White |
| 2 | 4 | 60 | White |
| 3 | 46 | 18 | Black |

### Quality

- [ ] **AC14.** `blood check`, `blood test` and `blood lint` finish without errors. Lint warnings named unwired\_export are expected, because only tests call some required functions. They make lint exit with status 1 even when nothing else is wrong.
- [ ] **AC15.** `board.blood` and `ai.blood` contain no `needs` clause.
- [ ] **AC16.** A release build made with `blood build -o ./play` runs a full game.

### Required tests

The supplied test pack checks the acceptance criteria, but it doesn’t count towards the Tests marks. Write your own as well. Include at least one test of each kind:

1. **Example tests** for AC1 to AC7 and AC11.
2. **Property tests** that play random legal moves and check these facts after every move:
   - The total number of discs rises by exactly 1.
   - The mover’s count rises by the number flipped plus 1.
   - The opponent’s count falls by the number flipped.
3. **A comparison test** for AC12.
4. **A simulated game** that feeds typed moves and checks the output.

Property tests and simulated games take these forms:

```rust
test "discs rise by one each move" (seed: u64, mut random: std.Tape) {
    // Use random.pick(n) to choose one of n legal moves.
}

test "nine-move game" {
    provide { std.sys.Stdio.Capture } {
        std.sys.Stdio.Capture.feed_text("d3\nc3\nf5\nf4\nf3\nd2\nd1\ne3\nb3\n")
        run_game(.Human, .Human)?
        let out = std.sys.Stdio.Capture.stdout_text()?
        assert out.contains("Game over: Black wins 13-0.")
    }
}
```

## 7. Marking scheme

The core assignment is worth 100 marks, and 50 is a pass. Extensions can add up to 10, with the total capped at 100.

| Component | Marks | Full marks | Pass level |
| --- | --- | --- | --- |
| Board and rules (Part A) | 25 | AC1 to AC5 pass | Correct moves and flips in all eight directions |
| Game loop and command line (Parts C and D) | 20 | AC6 to AC10 pass and output matches section 5 | A full two-player game can be finished |
| Computer opponent (Part B) | 20 | AC11 to AC13 pass | Plays legal moves at depth 1 |
| Tests | 15 | All four kinds, and a deliberate bug makes one fail | Example tests for moves and flips |
| Code quality | 10 | Clear names, small functions, no needless `.clone()` | Readable, with rules kept apart from input and output |
| Report | 10 | Specific answers with examples from your code | Every question answered |

### Deductions

- **Doesn’t compile with the pinned version:** maximum 40 marks overall.
- **Crashes on typed input:** 5 marks for each distinct cause, up to 15.
- **Output wording differs from section 5:** 1 mark for each message, up to 5.

## 8. Milestones and submission

Work in this order and commit after each milestone. Each one leaves you with a program that runs.

1. **Setup:** the new project builds, tests and runs.
2. **Draw:** `Board.new` and `Board.render` print the opening board.
3. **Rules:** `flips`, `legal_moves` and `play` pass AC1 to AC4, then count\_sequences passes AC5.
4. **Two players:** a full game works, including passes and `quit`.
5. **Tests:** the property tests and simulated game pass.
6. **Computer opponent:** depth 1 first, then minimax, then alpha-beta.
7. **Finish:** arguments, lint, release build and report.

### When to add each supplied test file

Add a file only once the code it needs exists. If a test names a missing function, Blood refuses to run any tests.

| Milestone | Add | Needs |
| --- | --- | --- |
| 3 | `rules_tests.blood` | Part A, except `render`, `parse_square` and `square_name` |
| 3 | `text_tests.blood` | All of Part A |
| 3 | `count_tests.blood` | `count_sequences` |
| 4 | `game_tests.blood` | `Player` and `run_game` with two humans |
| 6 | `ai_tests.blood` | The rest of Part B |
| 6 | `computer_tests.blood` | `run_game` with computer players |
| 7 | `check_cli.sh` | Part D |

At milestone 4, define `Player.Computer` but let `run_game` simply return when it meets one. Replace that at milestone 6.

### What to submit

- [ ] A Git repository with your source, tests and `package.blood`
- [ ] A `README.md` that says how to build, run and test the game
- [ ] A `REPORT.md` of 600 to 900 words
- [ ] A recording or pasted transcript of one full game against the computer

### Report questions

1. Choose one read parameter and one `mut` parameter. Why does each need that access, and what does the compiler say if you swap them?
2. Describe one ownership error you hit. What was the compiler protecting you from?
3. How does keeping `needs` out of `board.blood` and `ai.blood` help your tests?
4. How many positions do `minimax` and `alpha_beta` visit from the opening at depths 4, 5 and 6? Explain the difference.
5. What was easier or harder than writing the same game in C++?

### Hints

- **Edges:** `u64` subtraction below zero stops the program. Walk with `i64` rows and columns, check they are from 0 to 7, then convert to an index.
- **Search:** `minimax` for one player is the negative of `minimax` for the other. This removes half the code.
- **Copying boards:** try each search move on a `.clone()` first. Optimise only after the tests pass.
- **Reading lines:** see `std.io.StdinLineReader`. Create it once, before the game loop, or buffered input may be lost.
- **Loops:** `loop` needs `continue(...)` to pass on every piece of state. Run `blood guide language` for examples.
- **Numbers:** when a literal’s type is unclear, write it out, as in `0u64`.

### Extensions (up to 10 marks)

| Extension | Marks |
| --- | --- |
| Store the board as two `u64` bitboards and measure the speed-up | 4 |
| Score positions by corners and mobility, and show that it beats the basic version | 3 |
| Add an arrow-key interface with the `tui` package | 3 |
| Add undo, or saving and loading | 2 |

## References

- [Blood repository and installation](https://github.com/anomalyco/blood#get-started)
- [Language guide](https://github.com/anomalyco/blood/blob/HEAD/docs/guide/language.md)
- [Ownership guide](https://github.com/anomalyco/blood/blob/HEAD/docs/guide/ownership.md)
- [Effects and errors guide](https://github.com/anomalyco/blood/blob/HEAD/docs/guide/effects.md)
- [Testing guide](https://github.com/anomalyco/blood/blob/HEAD/docs/guide/testing.md)
- [Common traps](https://github.com/anomalyco/blood/blob/HEAD/docs/guide/traps.md)
- [Blood 0.0.21 release notes](https://github.com/anomalyco/blood/blob/HEAD/releases/v0.0.21.md)
