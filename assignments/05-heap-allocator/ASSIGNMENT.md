# Assignment: Heap allocator: write your own malloc

Build a working `malloc`, `free` and `realloc` over a fixed array of bytes, with three placement strategies, a checker that finds broken metadata, and a command-line tool that replays traces and measures wasted memory. It is an individual assignment worth 100 marks.

**Difficulty:** Medium-hard. Each function is short. The hard part is that every byte must be right, because the heap keeps its own records inside the memory it hands out.

## 1. Overview

This is the classic university "malloc lab", done safely. The heap is a `Vec<u8>` of fixed size, and an "address" is an offset into it. You need no raw pointers. A bug gives you a wrong number or a failed test, not a crash somewhere else in the program.

### Learning outcomes

By the end you should be able to:

1. Lay out data in raw bytes, with headers, footers, flags and alignment.
2. Explain fragmentation, splitting and merging, and measure them.
3. Compare first fit, best fit and next fit on the same requests.
4. Use read, `mut` and `move` parameters and borrowed views on purpose, and say what each one prevents.
5. Report expected errors with `fails`, and turn low-level errors into messages for a user.
6. Test a stateful data structure with random operations against a simple model.
7. Explain what `Box` and `Vec` do underneath, and what ownership adds.

### Assumed knowledge

You can write loops, functions and structs in Blood, and you have used `Option`, `match` and `fails` at least once. Assignment 1 is enough. You know what binary and hexadecimal are. No knowledge of allocators is assumed.

### Constraints

- Use only `std` and the bundled `cli` command-line parser for the 100 core marks.
- Don’t use `std.Unsafe` or C code.
- Everything the heap knows about its blocks must be inside its byte array. `Heap` may not keep a list, map or table of blocks anywhere else, or use one that somebody else keeps. `Replay` in Part E is a user of the heap, so it may keep a map from each id to its address and requested size.
- Write the allocator logic yourself. You may use documentation, and AI tools for explanations and review. Record any AI help in your report.

## 2. Is this useful today?

**Where this is really used.** Every program that uses `malloc`, `new`, `Box` or a growing array depends on an allocator.

- Embedded systems often have no operating system to ask for memory. The FreeRTOS kernel ships [`heap_4.c`](https://github.com/FreeRTOS/FreeRTOS-Kernel/blob/main/portable/MemMang/heap_4.c), a first-fit allocator with merging over a fixed array. It is close to what you build here.
- A WebAssembly module gets one flat block of memory, and an offset is its pointer. The allocator is ordinary code compiled into the module. Emscripten lets you [choose which one](https://emscripten.org/docs/tools_reference/settings_reference.html), including a small one called `emmalloc`.
- General allocators such as [dlmalloc](https://gee.cs.oswego.edu/dl/html/malloc.html) use the header and footer idea from this assignment. The technique is called *boundary tags*.

**What fast modern allocators do instead.** They avoid searching.

- *Size classes:* round each request up to one of a few dozen sizes and keep a free list for each. [TCMalloc](https://google.github.io/tcmalloc/design.html) and [mimalloc](https://microsoft.github.io/mimalloc/) work this way.
- *Slabs:* keep a separate pool for objects of one type. [Operating system kernels](https://docs.kernel.org/core-api/memory-allocation.html) do this.
- *Arenas:* hand out memory by moving one offset forward, and free everything at once. Compilers like them, because a syntax tree dies all together. LLVM calls its version [`BumpPtrAllocator`](https://llvm.org/doxygen/classllvm_1_1BumpPtrAllocatorImpl.html), and Blood has `std.mem.Arena`.

**When you would not write one.** Almost always. The system allocator handles many threads, returns memory to the operating system, and has had decades of testing. If a profile shows that allocation is slow, first allocate less, then try an arena, then try another ready-made allocator.

**What it teaches about Blood.** A `Vec` is a pointer, a length and a capacity, and its items live on the heap. `Box.new` makes one heap allocation. On macOS and Linux, Blood’s runtime serves small requests from per-thread free lists, one for each size class, and passes large ones to the system `malloc`. The links of those lists are written inside the freed blocks, just as your records are. Read the real code when you finish:

```sh
blood show std.rt.box_free_16 std.rt.BUF_CACHE_CLASSES
```

You never call `free` in Blood, because each value has one owner and the compiler inserts the call where the owner’s life ends. That also turns a double free into a compile error:

```rust
fn finish(move b: Box<u64>) -> u64 { b.take() }

test "double free" {
    let b = Box.new(7u64)
    let first = finish(move b)
    let second = finish(move b)
    assert first == second
}
```

```text
[access] rejected use_after_move: use of moved value `b` (moved at expr 5) — `.clone()` `b` before moving it ...
```

Your heap can’t get this help. Its addresses are plain `u64` numbers, and anyone can copy a number. So your `free` has to look for double frees while the program runs, and it can’t find all of them. Real C programs have the same problem: see [CWE-415](https://cwe.mitre.org/data/definitions/415.html) (double free) and [CWE-416](https://cwe.mitre.org/data/definitions/416.html) (use after free).

## 3. Setup

Blood 0.0.21 is installed and the project exists, pinned to that version, in `heap/`. Check it from inside `heap/`:

```sh
blood check
blood test
blood run
```

Setup is complete when `blood test` passes and `blood run` prints `hello from heap`.

The package must stay named `heap`, and every file starts with `namespace heap`, because the supplied tests use that namespace.

## 4. How the heap works

### Words you need

| Word | Meaning |
| --- | --- |
| Offset | A position in the byte array, counting from 0 |
| Block | A run of bytes that is either *used* or *free*. Blocks sit side by side and fill the heap |
| Payload | The part of a block that the caller may use |
| Address | The offset where a payload starts. This is what `alloc` returns |
| Tag | An 8-byte word that holds a block’s size and whether it is used |
| Header, footer | The tag at the start of a block, and the identical tag at its end |
| Fence | A tag at each end of the heap that stops walks and merges |

### Layout

The capacity `C` is a multiple of 16. The bytes are laid out like this:

```text
offset 0        8                                      C - 8      C
       | fence  | block | block | ...          | block | fence    |
```

One block of size `S` that starts at offset `A`:

```text
offset A          A + 8                    A + S - 8      A + S
       | header   | payload, S - 16 bytes  | footer       |
```

- **Tags.** A tag is a 64-bit number stored in 8 bytes, lowest byte first (little-endian). Its value is the block size, plus 1 if the block is used. The size includes the header and the footer.
- **Sizes.** Every block size is a multiple of 16 and at least 32. So bit 0 of the size is always 0, and is free to hold the “used” flag.
- **Alignment.** Blocks start 8 bytes after a multiple of 16. So every address is a multiple of 16. Many 64-bit allocators promise the same.
- **Fences.** Both fences are the tag of a used block of size 0, so their word is 1. To its neighbours, a fence looks like a used block. That removes the special cases at both ends of the heap.

For example, a heap of 128 bytes after `alloc(20)` and `alloc(5)`:

| Offset | Word | Meaning |
| --- | --- | --- |
| 0 | 1 | Start fence |
| 8 | 49 | Header: size 48, used |
| 16 | | Payload of 32 bytes. The address is 16 |
| 48 | 49 | Footer |
| 56 | 33 | Header: size 32, used |
| 64 | | Payload of 16 bytes. The address is 64 |
| 80 | 33 | Footer |
| 88 | 32 | Header: size 32, free |
| 112 | 32 | Footer |
| 120 | 1 | End fence |

You can walk forwards by adding each block’s size to its offset. You can step backwards because the word just below a block is the footer of the block before it.

### Kinds of waste

*Internal fragmentation* is space inside used blocks that the caller didn’t ask for: tags and rounding. *External fragmentation* is free space in pieces that are too small to use.

## 5. Specification

The function names and signatures below are the contract your tests rely on, so keep them. You may add your own helpers.

These signatures compile with Blood 0.0.21.

### Project layout

| File | Holds | May use `needs` |
| --- | --- | --- |
| `block.blood` | Part A: tags and sizes | No |
| `heap.blood` | Parts B and C: the allocator | No |
| `check.blood` | Part D: the checker | No |
| `trace.blood` | Part E: parsing and replaying a trace, statistics | No |
| `main.blood` | Part F: files, printing, arguments and `main` | Yes |
| `*_tests.blood` | Tests, beside the file they cover | Only through `provide` |

### Part A: Tags and sizes

```rust
@derive(Copy, Eq, Show)
pub enum HeapError { ZeroSize, OutOfMemory, BadAddress, Freed }

@derive(Copy, Eq, Show)
pub struct Tag { pub size: u64, pub used: bool }

pub fn Tag.to_word(t: Tag) -> u64
pub fn Tag.from_word(word: u64) -> Tag
pub fn load_tag(bytes: [u8], at: u64) -> Tag
pub fn store_tag(mut bytes: [u8], at: u64, t: Tag)
pub fn block_size(request: u64) -> u64 fails { HeapError }
```

- **A1.** `Tag.to_word` returns the size, plus 1 if the block is used. The size it gets is always even.
- **A2.** `Tag.from_word` does the reverse. `used` is bit 0, and `size` is the word with only bit 0 cleared. Don’t clear any other bit: the checker needs to see them.
- **A3.** `load_tag` and `store_tag` read and write the 8 bytes from `at`, lowest byte first. `store_tag` changes no other byte.
- **A4.** `block_size` returns the size of the smallest block that can hold `request` bytes: round `request` up to a multiple of 16, then add 16. A request of 0 fails with `.ZeroSize`. A request so large that the answer doesn’t fit in a `u64` fails with `.OutOfMemory`. You may also fail with `.OutOfMemory` for any request above 16,777,216, because no heap can hold it.

### Part B: Allocate and free

```rust
@derive(Copy, Eq, Show)
pub struct BadCapacity { pub capacity: u64 }

@derive(Copy, Eq, Show)
pub enum Fit { First, Best, Next }

@derive(Copy, Eq, Show)
pub struct Block { pub at: u64, pub size: u64, pub used: bool }

pub struct Heap {
    // your own `priv` fields
}

pub fn Heap.new(capacity: u64, fit: Fit) -> Heap fails { BadCapacity }
pub fn Heap.raw(h: Heap) -> [u8]
pub fn Heap.blocks(h: Heap) -> Vec<Block>
pub fn Heap.map(h: Heap) -> str

pub fn Heap.alloc(mut h: Heap, request: u64) -> u64 fails { HeapError }
pub fn Heap.free(mut h: Heap, addr: u64) fails { HeapError }
pub fn Heap.payload(h: Heap, addr: u64) -> [u8] fails { HeapError }
pub fn Heap.payload_mut(mut h: Heap, addr: u64) -> [u8] fails { HeapError }
```

You choose the fields of `Heap`. One of them holds the bytes. Others may hold settings, such as the fit, and the next-fit cursor from Part C. None may describe individual blocks.

- **B1.** `Heap.new` makes a heap with two fences and one free block between them. Every other byte is 0. The capacity must be a multiple of 16 from 48 to 16,777,216. Anything else fails with `BadCapacity`, which carries the refused number.
- **B2.** `Heap.raw` lends the whole byte array. `Heap.blocks` lists the blocks from the lowest offset up, where `at` is the offset of the header. The fences aren’t blocks.
- **B3.** `Heap.map` draws the heap in one line without a newline. Each block is one `|`, followed by one character for every 16 bytes of its size after the first 16: `#` if it is used, `.` if it is free. A used block of 48 bytes is `|##`.
- **B4.** `Heap.alloc` chooses a free block whose size is at least `block_size(request)`. With `Fit.First`, it is the one with the lowest offset.
- **B5.** The used block goes at the *low* end of the chosen block. If 32 bytes or more are left over, they become a new free block after it. If less is left over (0 or 16 bytes), the used block keeps them.
- **B6.** `Heap.alloc` returns the address of the payload. It fails with `.ZeroSize` for a request of 0, and with `.OutOfMemory` when no free block is big enough.
- **B7.** `Heap.free` marks the block as free and merges it at once with the block before it and the block after it, if they are free. Find the block before through its footer, not by walking.
- **B8.** `Heap.payload` lends the whole payload of a used block: its size minus 16, which may be more than was requested. `Heap.payload_mut` lends it for writing. The returned slice is writable because `h` is a `mut` parameter.
- **B9.** An address is good only if it is the start of the payload of a used block. For any other number, look at the block that covers that offset. If it is a free block, header and footer included, fail with `.Freed`. In every other case fail with `.BadAddress`: inside a used block, on a fence, or outside the heap. This rule holds for every function that takes an address.
- **B10.** When any function fails, the heap is unchanged, including the cursor.

A program can write anything into a payload, even bytes that look like a tag. So you can’t trust the word below an address. Walk the blocks from the start to find out whether an address is good.

The bytes of a payload are whatever was there before. `alloc` and `free` don’t need to clear them, and no test depends on them.

### Part C: Best fit, next fit and realloc

```rust
pub fn Heap.realloc(mut h: Heap, addr: u64, request: u64) -> u64 fails { HeapError }
```

- **C1.** `Fit.Best` chooses the smallest free block that is big enough. If several have that size, it takes the one with the lowest offset.
- **C2.** `Fit.Next` remembers a *cursor*, which is the offset of a block. It starts at 8, the first block. The search looks at the blocks from the cursor to the end of the heap, then from the first block up to the cursor. It takes the first free block that is big enough.
- **C3.** After each successful `alloc`, the cursor moves to the block just after the new used block. If that is the end fence, the cursor goes back to 8.
- **C4.** Nothing else moves the cursor, with one exception. If a merge or a resize means that no block starts at the cursor any more, it moves to the start of the block that now covers that offset.
- **C5.** `Heap.realloc` checks the address first (B9), then the request (B6).
- **C6.** *Staying in place.* Let `room` be the size of the block, plus the size of the block after it if that one is free. If `block_size(request)` is at most `room`, the block stays where it is. It takes what it needs from the low end of the room, and the rule for leftovers in B5 applies to the rest. This one rule covers growing and shrinking. `realloc` returns the same address.
- **C7.** *Moving.* Otherwise, allocate a new block with the heap’s own fit, copy the whole old payload to the start of the new one, and then free the old block. The old block is still used while the new one is chosen. The new block counts as an `alloc`, so the next-fit cursor moves as C3 says. If there is no room, fail with `.OutOfMemory`.
- **C8.** The bytes that fit in both the old and the new payload keep their values.

A free block *before* the block is never used to grow in place.

### Part D: The checker

```rust
@derive(Copy, Eq, Show)
pub enum Damage { Length, Fence, Size, Footer, Unmerged }

@derive(Copy, Eq, Show)
pub struct Fault { pub at: u64, pub damage: Damage }

pub fn Heap.from_raw(move bytes: Vec<u8>, fit: Fit) -> Heap
pub fn Heap.check(h: Heap) -> Option<Fault>
```

- **D1.** `Heap.from_raw` makes a heap from existing bytes, without checking or changing them. The cursor starts at 8. If the bytes came from a sound heap, the new heap has the same blocks and payloads. With first fit or best fit, it answers every later request just as the old one would.
- **D2.** `Heap.check` returns `.None` for a sound heap. Otherwise it returns the *first* fault it meets, in this order:

| Step | Test | Fault | `at` |
| --- | --- | --- | --- |
| 1 | The length is a valid capacity (B1) | `Length` | 0 |
| 2 | The word at offset 0 is 1 | `Fence` | 0 |
| 3 | For each block, from the lowest: | | |
| 3a | The size in the header is a multiple of 16, is at least 32, and the block ends at or before the end fence | `Size` | Offset of the header |
| 3b | The footer word is equal to the header word | `Footer` | Offset of the footer |
| 3c | This block and the one before it aren’t both free | `Unmerged` | Offset of this block’s header |
| 4 | The last word of the heap is 1 | `Fence` | Offset of that word |

- **D3.** `Heap.check` never crashes and never loops for ever, whatever the bytes are.

The other functions may assume that the heap is sound. Only `Heap.check` has to cope with damage.

### Part E: Traces and statistics

A trace is a text file with one request on each line. Blocks have an *id*, because the author of a trace can’t know the addresses.

| Line | Meaning |
| --- | --- |
| `a ID SIZE` | Allocate `SIZE` bytes and call the block `ID` |
| `r ID SIZE` | Resize block `ID` to `SIZE` bytes |
| `f ID` | Free block `ID` |

```rust
@derive(Copy, Eq, Show)
pub enum Op { Alloc { id: u64, size: u64 }, Free { id: u64 }, Realloc { id: u64, size: u64 } }

@derive(Copy, Eq, Show)
pub struct Step { pub line: u64, pub op: Op }

@derive(Copy, Eq, Show)
pub enum Problem { Syntax, InUse { id: u64 }, NotLive { id: u64 }, Heap { error: HeapError } }

@derive(Copy, Eq, Show)
pub struct TraceError { pub line: u64, pub problem: Problem }

@derive(Eq, Show)
pub struct Stats {
    pub ops: u64
    pub moved: u64
    pub live: u64
    pub requested: u64
    pub used: u64
    pub free: u64
    pub free_blocks: u64
    pub largest: u64
    pub peak: u64
    pub high: u64
}

pub struct Replay {
    // your own `priv` fields
}

pub fn parse_trace(text: str) -> Vec<Step> fails { TraceError }
pub fn TraceError.message(e: TraceError) -> str

pub fn Replay.new(capacity: u64, fit: Fit) -> Replay fails { BadCapacity }
pub fn Replay.step(mut r: Replay, step: Step) -> Option<u64> fails { TraceError }
pub fn Replay.heap(r: Replay) -> view Heap
pub fn Replay.stats(r: Replay) -> Stats
pub fn Stats.report(s: Stats) -> str
```

- **E1.** `parse_trace` accepts exactly the three forms above, with lower-case letters. Fields are separated by one or more spaces or tabs, and spaces and tabs at either end of a line are ignored. A line may end with `\n` or `\r\n`. `ID` and `SIZE` are one or more decimal digits and must fit in a `u64`.
- **E2.** Blank lines are skipped, and so are lines whose first character after any spaces and tabs is `#`. Both still count, so that `line` is the real line number, starting at 1.
- **E3.** The first line that breaks E1 fails with `Problem.Syntax`. A size of 0 is not a syntax error.
- **E4.** `Replay.step` runs one step. It returns the address of the block for `Alloc` and `Realloc`, even if the block didn’t move, and `.None` for `Free`.
- **E5.** Allocating an id that is already live fails with `InUse`. Freeing or resizing an id that isn’t live fails with `NotLive`. These are checked before the heap is asked. An error from the heap is wrapped in `Problem.Heap`. An id can be used again after it has been freed.
- **E6.** A step that fails changes nothing, including the statistics.
- **E7.** `Replay.heap` lends the heap, so that a caller can look at it but not change it.

`Replay.stats` can be called at any time and returns these numbers:

| Field | Meaning |
| --- | --- |
| `ops` | Steps that succeeded |
| `moved` | `Realloc` steps that returned a different address |
| `live` | Live blocks now |
| `requested` | The sizes that the trace asked for, added up over the live blocks. After a resize, only the new size counts |
| `used` | The sizes of all used blocks, tags included |
| `free` | The sizes of all free blocks, tags included |
| `free_blocks` | How many free blocks there are |
| `largest` | The size of the largest free block, or 0 |
| `peak` | The highest value of `requested` after any step, or 0 |
| `high` | The *high water mark*: the highest offset where a used block has ended (its `at` plus its `size`) after any step, or 0 |

- **E8.** `Stats.report` prints 13 lines as in section 6, each ending with `\n`. The last three are percentages with one decimal. To get `part` out of `whole`, compute `part * 1000 / whole` in integers, which rounds down, and put a point before the last digit. If `whole` is 0, the result is `0.0%`.

| Line | `part` | `whole` |
| --- | --- | --- |
| `utilisation` | `peak` | `high` |
| `internal fragmentation` | `used - requested` | `used` |
| `external fragmentation` | `free - largest` | `free` |

### Part F: Command line

```rust
pub fn run_file(path: str, capacity: u64, fit: Fit, map: bool)
    needs { std.sys.Fs, std.sys.Stdio }
    fails { std.sys.IoError, std.Malformed, BadCapacity, TraceError }
```

| Command | Behaviour |
| --- | --- |
| `blood run -- demo.trace` | Replay the file with first fit in 4,096 bytes, then print the report |
| `blood run -- demo.trace --fit best` | Use best fit. The values are `first`, `best` and `next` |
| `blood run -- demo.trace --heap 640` | Use a heap of 640 bytes |
| `blood run -- demo.trace --map` | Also draw the heap after every step |

- **F1.** `run_file` reads and parses the whole file before it runs the first step. When all the steps succeed, it prints the report. The program then exits with status 0.
- **F2.** With the map on, each step prints one line as soon as it has run: the map, two spaces, and the step. The step is written with single spaces, and `a` and `r` are followed by `->` and the address: `a 0 24 -> 16`, `r 0 60 -> 112` or `f 0`.
- **F3.** If the trace has an error, the program stops there and prints no report. Lines that are already printed stay. The only thing on standard error is the message from section 6, and the exit status is 1.
- **F4.** If the file can’t be read, the program explains that on standard error and exits with status 1. You choose the wording.
- **F5.** A missing file name, an unknown option, a bad `--fit` or a bad `--heap` prints a helpful message on standard error and nothing on standard output, and exits with a non-zero status. You choose the wording. The `cli` package does most of this for you.

## 6. Expected outcomes

Your output should match these samples exactly. All the numbers come from a separate reference program written in Python.

### The demo trace

Save this as `demo.trace`:

```text
# two holes, two requests
a 0 100
a 1 24
a 2 40
a 3 24
f 0
f 2
a 4 40
a 5 100
r 1 60
f 3
```

`blood run -- demo.trace --heap 640 --map` uses first fit:

```text
|#######|..............................  a 0 100 -> 16
|#######|##|...........................  a 1 24 -> 144
|#######|##|###|.......................  a 2 40 -> 192
|#######|##|###|##|....................  a 3 24 -> 256
|.......|##|###|##|....................  f 0
|.......|##|...|##|....................  f 2
|###|...|##|...|##|....................  a 4 40 -> 16
|###|...|##|...|##|#######|............  a 5 100 -> 304
|###|...|####|.|##|#######|............  r 1 60 -> 144
|###|...|####|....|#######|............  f 3
operations: 10
moved: 0
live blocks: 3
requested bytes: 200
used bytes: 272
free bytes: 352
free blocks: 3
largest free: 208
peak requested: 224
high water: 424
utilisation: 52.8%
internal fragmentation: 26.4%
external fragmentation: 40.9%
```

With `--fit best`, the last four steps and the report are:

```text
|.......|##|###|##|....................  a 4 40 -> 192
|#######|##|###|##|....................  a 5 100 -> 16
|#######|..|###|##|####|...............  r 1 60 -> 304
|#######|..|###|..|####|...............  f 3
operations: 10
moved: 1
live blocks: 3
requested bytes: 200
used bytes: 272
free bytes: 352
free blocks: 3
largest free: 256
peak requested: 224
high water: 376
utilisation: 59.5%
internal fragmentation: 26.4%
external fragmentation: 27.2%
```

With `--fit next`:

```text
|.......|##|...|##|###|................  a 4 40 -> 304
|.......|##|...|##|###|#######|........  a 5 100 -> 368
|.......|####|.|##|###|#######|........  r 1 60 -> 144
|.......|####|....|###|#######|........  f 3
operations: 10
moved: 0
live blocks: 3
requested bytes: 200
used bytes: 272
free bytes: 352
free blocks: 3
largest free: 144
peak requested: 224
high water: 488
utilisation: 45.9%
internal fragmentation: 26.4%
external fragmentation: 59.0%
```

### Messages

`TraceError.message` returns these, without a newline:

| Problem | Message |
| --- | --- |
| `Syntax` | `line 3: expected "a ID SIZE", "r ID SIZE" or "f ID"` |
| `InUse` | `line 3: block 7 is already live` |
| `NotLive` | `line 3: block 7 is not live` |
| `Heap`, out of memory | `line 3: out of memory` |
| `Heap`, zero size | `line 3: a block can't have size 0` |

The other two heap errors can’t come from a correct replay. Your `match` must still name them, so choose your own wording.

### A longer run

`check_cli.sh` writes a trace of 3,000 requests and replays it in 32,768 bytes. These are some of the results:

| Fit | Moved | Free blocks | Largest free | High water | Utilisation | External fragmentation |
| --- | --- | --- | --- | --- | --- | --- |
| First | 493 | 28 | 16,976 | 16,536 | 73.2% | 23.3% |
| Best | 541 | 22 | 18,336 | 16,360 | 74.0% | 17.1% |
| Next | 309 | 37 | 5,328 | 32,728 | 37.0% | 76.0% |

## 7. Acceptance criteria

A submission is accepted for full marking when every item below passes. Tick each one only after an automated test or a manual run proves it.

### Tags and placement

- [ ] **AC1.** Tags pack, unpack, load and store as in A1 to A3. A used block of 48 bytes has the header `31 00 00 00 00 00 00 00` in hexadecimal.
- [ ] **AC2.** `block_size` gives 32, 32, 48, 128 and 1,024 for requests of 1, 16, 17, 100 and 1,000. It refuses 0 and 18,446,744,073,709,551,615 without stopping the program.
- [ ] **AC3.** A new heap of 512 bytes has the words 1, 496, 496 and 1 at offsets 0, 8, 496 and 504, and zeros everywhere else. Bad capacities are refused.
- [ ] **AC4.** In a new heap of 512 bytes, requests of 24, 100 and 40 return 16, 64 and 192, and the map is `|##|#######|###|...............`. A rest of 32 bytes is split off, and a rest of 16 bytes isn’t.
- [ ] **AC5.** A failed request changes no byte of the heap. Filling a payload to its last byte damages no neighbour.

### Freeing

- [ ] **AC6.** `free` merges correctly in all four cases: neither neighbour free, only the one before, only the one after, and both.
- [ ] **AC7.** First fit uses freed memory again, lowest offset first.
- [ ] **AC8.** Every offset in the heap that isn’t a good address fails with `.Freed` or `.BadAddress`, as B9 says, even when a payload contains bytes that look like tags.

### Checker

- [ ] **AC9.** After every one of many random requests, the heap is sound, no two live blocks overlap, every byte written to a live block is still there, and the blocks add up to the whole heap. When everything is freed, one free block remains. With first fit, a heap built with `from_raw` from a copy of the bytes answers later requests in the same way.
- [ ] **AC10.** `Heap.check` reports the right fault for each kind of damage, finds any single wrong bit in a tag, and survives 500 heaps with random damage.

### Fits and realloc

- [ ] **AC11.** Best fit chooses the right block, including ties.
- [ ] **AC12.** Next fit follows its cursor through wrapping, merging and failures.
- [ ] **AC13.** `realloc` stays in place or moves as C6 and C7 say, with all three fits.
- [ ] **AC14.** No byte is lost by `realloc`, and a failed `realloc` changes nothing.

### Traces and the program

- [ ] **AC15.** `parse_trace` accepts and refuses the right lines, with the right line numbers.
- [ ] **AC16.** `Replay.step` returns the right addresses, and each problem has its message.
- [ ] **AC17.** The statistics and the report are exact, including an empty trace and a full heap.
- [ ] **AC18.** `run_file` and the program print exactly the output in section 6.

### Quality

- [ ] **AC19.** `blood check` and `blood test` finish without errors, and `blood lint` shows no warnings about your own source files, except those named `unwired_export`. Those are expected, because only tests call some required functions, and they make lint exit with status 1 even when nothing else is wrong. Any other warning fails `check_cli.sh`. Lines marked `advice` and warnings about `*_tests.blood` files don’t count.
- [ ] **AC20.** `block.blood`, `heap.blood`, `check.blood` and `trace.blood` contain no `needs` clause, and no file uses `std.Unsafe`. A release build made with `blood build -o ./play` replays the demo trace.

### Required tests

The supplied test pack checks the acceptance criteria, but it doesn’t count towards the Tests marks. Write your own as well. Include at least one test of each kind:

1. **Example tests** for the four merge cases, the two leftover rules and each `Damage`.
2. **A property test** that makes random requests and checks facts that must always hold, such as those in AC9. Fill each payload with its own value, so that an overlap shows up.
3. **A comparison test** against a slow, simple model. The model keeps an ordinary `Vec` of blocks beside the heap, predicts the address of each request, and compares it with what your heap returns. The model is allowed a list because it is a test. Your heap isn’t.
4. **An end-to-end test** that gives `run_file` a trace and checks what it prints.

Property tests and end-to-end tests take these forms:

```rust
test "no two blocks overlap" (seed: u64) {
    let random = std.tape.fresh(seed)
    // Use random.pick(n) to get a number from 0 to n - 1.
    // Don’t take a std.Tape as a parameter instead. Blood refuses long tests that do.
}

test "a small trace" {
    provide { std.sys.MemFs, std.sys.Stdio.Capture } {
        std.sys.write_text("small.trace", "a 0 24\nf 0\n")?
        run_file("small.trace", 512, .First, true)?
        let out = std.sys.Stdio.Capture.stdout_text()?
        assert out.contains("live blocks: 0\n")
    }
}
```

The second one needs no real file: `std.sys.MemFs` keeps files in memory.

## 8. Marking scheme

The core assignment is worth 100 marks, and 50 is a pass. Extensions can add up to 10, with the total capped at 100.

| Component | Marks | Full marks | Pass level |
| --- | --- | --- | --- |
| Tags, `alloc` and `free` (Parts A and B) | 25 | AC1 to AC8 pass | `alloc` splits, and `free` merges with the block after it |
| Fits and `realloc` (Part C) | 20 | AC11 to AC14 pass | Best fit works, and `realloc` works by always moving |
| Checker (Part D) | 10 | AC9 and AC10 pass | Finds bad sizes and bad footers |
| Traces and command line (Parts E and F) | 15 | AC15 to AC18 pass and output matches section 6 | A valid trace runs and prints the report |
| Tests | 10 | All four kinds, and a deliberate bug makes one fail | Example tests for `alloc` and `free` |
| Code quality | 10 | AC19 and AC20 pass, clear names, small functions, tags read and written in one place, no needless `.clone()` | Readable, with the allocator kept apart from input and output |
| Report | 10 | Specific answers with examples from your code | Every question answered |

### Deductions

- **Doesn’t compile with the pinned version:** maximum 40 marks overall.
- **A list, map or table of blocks in `Heap`, outside the byte array:** maximum 10 of the 25 marks for Parts A and B.
- **Crashes on a bad address, a huge request or a bad trace:** 5 marks for each distinct cause, up to 15.
- **Output wording differs from section 6:** 1 mark for each message or report line, up to 5.

## 9. Milestones and submission

Work in this order and commit after each milestone. Each one leaves you with a program that runs. The checker comes before the harder parts on purpose: it will find your mistakes for you.

1. **Setup:** the project builds, tests and runs. If your work isn’t in Git yet, run `git init` before your first commit.
2. **Tags:** Part A.
3. **Allocate:** `Heap.new`, `raw`, `blocks`, `map`, first-fit `alloc`, `payload` and `payload_mut`, with the address errors of B9.
4. **Free:** `free` with merging. It uses the same address check.
5. **Check:** Part D, then the random tests.
6. **Fits:** best fit, then next fit.
7. **Realloc:** in place first, then moving.
8. **Traces:** Part E.
9. **Finish:** Part F, your own tests, lint, release build and report.

At milestones 3 to 5, declare all three values of `Fit`, but let `Best` and `Next` behave like `First`. Replace that at milestone 6. Keep the starter’s `main` until milestone 9.

### When to add each supplied test file

Copy a file from `supplied-tests/` into `heap/` only once the code it needs exists. If a test file names something that doesn’t exist yet, `blood test` fails and may run no tests at all. Give your own test files other names, such as `my_tests.blood`, because copying a supplied file replaces one with the same name. Names that start with `t_`, and the type `TLive`, are taken by the supplied tests. Later files use helpers from earlier ones, so keep the ones you have added.

| Milestone | Add | Needs |
| --- | --- | --- |
| 2 | `block_tests.blood` | Part A |
| 3 | `alloc_tests.blood` | Part B, except `free` |
| 4 | `free_tests.blood` | `free` |
| 5 | `check_tests.blood` | Part D |
| 6 | `fit_tests.blood` | `Fit.Best` and `Fit.Next` |
| 7 | `realloc_tests.blood` | `realloc` |
| 8 | `trace_tests.blood` | Part E |
| 9 | `run_tests.blood` | `run_file` |
| 9 | `check_cli.sh` | Part F. Run it with `sh check_cli.sh` |

Many supplied tests use a short script, so that a failure is easy to repeat by hand. In `"a24 a100 f0 r1:60"`, the steps are: allocate 24 bytes, allocate 100 bytes, free the first block, and resize the second to 60. The results are addresses or one of these words: `ok`, `full` (out of memory), `zero`, `bad` (bad address) and `freed`.

### What to submit

- [ ] A Git repository with your source, tests and `package.blood`
- [ ] A `README.md` that says how to build, run and test the program
- [ ] A `REPORT.md` of 600 to 900 words
- [ ] One trace of your own, with the output of all three fits

### Report questions

1. Hold the result of `payload` in a variable, call `free` on the same heap, then use the variable. What does the compiler say, and what is it protecting you from? Why can’t it protect you when you hold the address instead?
2. Give a sequence of requests with a double free that your heap accepts without an error. What damage does it do? Which ownership rule makes the same mistake impossible with a `Box`?
3. The table in section 6 shows that next fit uses far more of the heap than first fit. Explain why, using your own trace.
4. Your `free` walks the heap to check the address. What does that cost, and what would you lose without it? What do real allocators do?
5. Choose one `mut` parameter, one `move` parameter and one function that returns a view. Why does each need that access?

### Hints

- **One writer:** write the header and the footer of a block in one small function, and use it everywhere. Most broken heaps come from a missing or misplaced footer.
- **Tests that never end:** a walk that adds a size of 0 loops for ever. `blood test` stops such a test after 30 seconds and reports `timeout`, but a walk that also pushes to a list, as `Heap.blocks` does, can fill many gigabytes of memory before that. Put `assert b.size >= 32` in the loop of `Heap.blocks` from the start, so that a broken heap stops the test at once. Then look for a walk that started in the middle of a block, often from an old cursor.
- **Sums that overflow:** a damaged size can be close to the largest `u64`, and adding to it stops the program. Compare the size with the space that is left instead. Think about `block_size` in the same way.
- **Realloc:** decide `room` first. After that, growing, shrinking and staying the same are one piece of code, shared with `alloc`.
- **Bytes:** you can pass `mut h.bytes` to a parameter declared `mut bytes: [u8]`. Look at `std.bytes.load_u64_le` and `Vec.zeroed_u8` with `blood show`. The partner `store_u64_le` takes a `buf<u8>` and not a slice, so write the 8 bytes of a tag with a loop, using `>>` and `.to_u8()`.
- **Errors:** a last arm `e => ...` in `catch` gives you the error only if one error type is left. Wrap each call to the heap in its own small `try`.
- **Arguments:** you may add `cli.Value` to the `@derive` of `Fit`. The `cli` package can then read `--fit` for you and lists the allowed values in its error message. See `blood show cli.Command`.
- **Drawing:** put `let _ = dbg(h.map())` in a failing test to see the heap. Most mistakes are easy to spot.
- **Numbers:** when a literal’s type is unclear, write it out, as in `0u64`.

### Extensions (up to 10 marks)

Keep the core version working. Add each extension as a separate type or a separate branch.

| Extension | Marks |
| --- | --- |
| Segregated free lists: one list for each range of sizes, linked through the free payloads. Compare the number of blocks visited with first fit | 4 |
| A buddy allocator, or a bitmap allocator for blocks of one size, that replays the same traces | 4 |
| Remove the footer from used blocks, and keep a “previous block is used” flag in bit 1 of the header instead. Measure the change in internal fragmentation | 3 |
| An arena allocator with `alloc`, `reset` and no `free`. Show a trace where it is the right choice, and one where it isn’t | 2 |

## References

- [CS:APP labs: the original malloc lab](https://csapp.cs.cmu.edu/3e/labs.html)
- [Operating Systems: Three Easy Pieces, chapter on free-space management](https://pages.cs.wisc.edu/~remzi/OSTEP/vm-freespace.pdf)
- [Doug Lea: A Memory Allocator](https://gee.cs.oswego.edu/dl/html/malloc.html)
- [Wilson and others: Dynamic Storage Allocation, a survey](https://www.cs.hmc.edu/~oneill/gc-library/Wilson-Alloc-Survey-1995.pdf)
- [glibc wiki: Malloc Internals](https://sourceware.org/glibc/wiki/MallocInternals)
- [Allocator designs in a small operating system](https://os.phil-opp.com/allocator-designs/)
- [Blood ownership guide](https://github.com/anomalyco/blood/blob/HEAD/docs/guide/ownership.md)
- [Blood bytes guide](https://github.com/anomalyco/blood/blob/HEAD/docs/guide/bytes.md)
- [Blood effects and errors guide](https://github.com/anomalyco/blood/blob/HEAD/docs/guide/effects.md)
- [Blood testing guide](https://github.com/anomalyco/blood/blob/HEAD/docs/guide/testing.md)
- [Blood’s own allocator, `std/rt/buf.blood`](https://github.com/anomalyco/blood/blob/HEAD/std/rt/buf.blood)
