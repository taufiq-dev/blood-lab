# Assignment: Virtual Memory Simulator in Blood

Build a simulator for the part of a computer that gives each program its own memory: page tables, a TLB, page faults and page replacement. It runs memory traces from the command line and compares four replacement policies. It is an individual assignment worth 100 marks.

**Difficulty:** Medium-hard. No single part is long, but the parts must agree with each other exactly.

## 1. Overview

You will write the simulator from an empty project, using only Blood and its standard library. No starter code is given beyond what `blood new` creates.

### Is this useful today?

**You will not write page tables in a normal Blood program.** The operating system builds them and the processor reads them. Your program sees plain addresses. People who do write this code work on kernels, hypervisors, emulators and some device drivers.

It is still worth building once, because paging explains things you meet in ordinary work:

- **Large arrays.** Walking an array in the wrong order can be many times slower. You will see why in AC15.
- **Memory figures.** A process can reserve far more memory than it uses, because a page costs almost nothing until it is touched.
- **`mmap`.** Mapping a file lets page faults do the reading.
- **Stack overflow.** The crash is often a fault on a guard page: a page left unmapped on purpose.

The replacement policies are used far beyond the kernel, and you may well write one of those. PostgreSQL’s buffer pool uses a clock sweep. Redis can evict keys by approximate LRU. Linux finds old pages by scanning accessed bits. Assignment 07, the storage engine, needs the same ideas.

For Blood, this is good practice in packing bits, borrowing two parts of one struct, handling one error while passing on another, and hiding a data structure behind functions. For systems in general, it teaches the main danger of every cache: the copy that is out of date.

### Learning outcomes

By the end you should be able to:

1. Split addresses and pack flags with shifts and masks.
2. Build a tree inside a flat block of bytes, as an operating system does.
3. Use two error types so that a caller can handle one and pass on the other.
4. Implement FIFO, LRU, Clock and OPT, and explain when each does badly.
5. Add a cache to a working program, then prove that it changes nothing but the speed.
6. Test a program against published results, a simple slow model and random input.

### Assumed knowledge

You know the basics of Blood: structs, enums, `match`, `Option`, `fails`, and read, `mut` and `move` parameters. Assignment 1 covers these. You know binary and hexadecimal. No operating systems course is assumed: section 3 explains what you need.

### Constraints

- Use only `std` and the bundled `cli` command-line parser for the 100 core marks.
- Don’t use `std.Unsafe` or C code.
- Write the simulator yourself. You may use documentation, and AI tools for explanations and review. Record any AI help in your report.

## 2. Setup

This assignment targets Blood 0.0.21. The project already exists in `vmem/`, pinned to that version. From inside `vmem/`, run:

```sh
blood check
blood test
blood run
```

Setup is complete when `blood test` passes and `blood run` prints `hello from vmem`. The package and its namespace must stay named `vmem`, because the supplied tests use that name.

| Command | Use |
| --- | --- |
| `blood check` | Check types and ownership without building |
| `blood test -k "AC4"` | Run only tests whose name contains “AC4” |
| `blood run -- copy.trace --frames 3` | Run the program with arguments |
| `blood lint` | Find style problems |
| `blood build -o ./vmem` | Build a release program |
| `blood guide bytes` | Read an offline reference card |

## 3. How paging works

### Pages and frames

A program uses **virtual** addresses. Memory chips use **physical** addresses. Both are divided into blocks of 4,096 bytes. A block of virtual addresses is a **page**. A block of physical memory is a **frame**. The page table says which frame holds each page.

The size differs between systems. `getconf PAGESIZE` prints yours: it is 16,384 on a Mac with Apple silicon.

A 32-bit virtual address has three parts:

```text
 31          22 21          12 11           0
+--------------+--------------+--------------+
|  directory   |    table     |    offset    |
|   10 bits    |   10 bits    |   12 bits    |
+--------------+--------------+--------------+
```

The top 20 bits together are the **page number**. The offset stays the same in the physical address.

### Two levels

One flat table for 2^20 pages would take 4 MiB for every program. A two-level table is smaller, because it leaves out the parts that nobody uses:

```text
directory frame          table frame            data frame
+-----------+            +-----------+          +-----------+
| entry 0   |            | entry 0   |          |           |
| ...       |            | ...       |          |           |
| entry dir |----------->| entry tab |--------->| byte off  |
| ...       |            | ...       |          |           |
+-----------+            +-----------+          +-----------+
```

Each table has 1,024 entries of 4 bytes, so it fills exactly one frame. Following the arrows is called a **walk**.

### Entries

An entry is one `u32`. This is the layout that 32-bit x86 processors use:

| Bits | Name | Meaning when set |
| --- | --- | --- |
| 0 | present | The entry points to a frame |
| 1 | writable | Writes are allowed |
| 5 | accessed | The page was read or written since it was loaded |
| 6 | dirty | The page was written since it was loaded |
| 12 to 31 | frame | The frame number |

The other bits are 0 in this assignment.

### Faults, replacement and swap

When a page isn’t present, the walk stops with a **page fault**. The operating system loads the page into a frame, and the access continues. If every frame is full, it must first replace a page. The contents of a dirty page are saved to **swap** on disk before the frame is used again. A clean page needs no saving.

A **protection fault** is different. The page is there, but the program isn’t allowed to write to it.

### Choosing a page to replace

| Policy | Replaces |
| --- | --- |
| FIFO | The page that was loaded first |
| LRU | The page that was used longest ago |
| Clock | The first page the hand finds that wasn’t used recently |
| OPT | The page that will be needed furthest in the future |

OPT needs to know the future, so no real system can use it. It shows the best possible result.

Clock is a cheap way to come close to LRU. This is Clock with 3 frames and the pages `1 2 3 4 2 5 2 6`. Each cell shows the page and its reference bit after the access. The hand is the frame it points to after the access.

| Access | Result | Frame 0 | Frame 1 | Frame 2 | Hand |
| --- | --- | --- | --- | --- | --- |
| 1 | fault | 1, set | empty | empty | 0 |
| 2 | fault | 1, set | 2, set | empty | 0 |
| 3 | fault | 1, set | 2, set | 3, set | 0 |
| 4 | fault, replaces 1 | 4, set | 2, clear | 3, clear | 1 |
| 2 | hit | 4, set | 2, set | 3, clear | 1 |
| 5 | fault, replaces 3 | 4, set | 2, clear | 5, set | 0 |
| 2 | hit | 4, set | 2, set | 5, set | 0 |
| 6 | fault, replaces 4 | 6, set | 2, clear | 5, clear | 1 |

### The TLB

A walk reads memory twice before the real read. To avoid that, the processor keeps a few recent entries in a small cache, the **translation lookaside buffer** (TLB). It is a copy of the page table, and nothing updates it automatically. Whoever changes the page table must also fix the TLB.

### What the simulator leaves out

- There is one program, and swap never runs out.
- Page tables live after the data frames, are never replaced, and don’t count towards the number of data frames.
- Real x86 processors also set the accessed bit in directory entries. Here directory entries never change once they are made.
- A real kernel checks its own records before it loads a page, so it would refuse a forbidden write without loading anything. The simulator loads the page first, because that keeps one order of steps for every access.

## 4. Specification

The program has six parts. The function names and signatures below are the contract your tests rely on, so keep them. You may add your own helpers. Where a struct says “your private fields”, the design is yours.

These signatures compile with Blood 0.0.21.

### Project layout

| File | Holds |
| --- | --- |
| `addr.blood` | Part A: addresses and entries |
| `memory.blood` | Part B: physical memory |
| `table.blood` | Part B: the page table and translation |
| `policy.blood` | Part C: replacement policies |
| `machine.blood` | Part D: the whole machine |
| `tlb.blood` | Part E: the TLB |
| `trace.blood` | Part F: trace files and the comparison table |
| `main.blood` | Part F: `run_file`, command-line arguments and `main` |
| `*_tests.blood` | Tests |

Apart from test files, only `main.blood` may contain a `needs` clause. Every file starts with `namespace vmem`. Files in the same namespace can use each other’s items without imports.

Addresses, page numbers and frame numbers are `u32`. Counts are `u64`.

### Part A: Addresses and entries

```rust
pub const PAGE_SIZE: u32 = 4096

@derive(Copy, Eq, Show)
pub struct VirtParts { pub dir: u32, pub table: u32, pub offset: u32 }

pub fn split(va: u32) -> VirtParts
pub fn join(parts: VirtParts) -> u32
pub fn page_of(va: u32) -> u32

@derive(Copy, Eq, Show)
pub struct Pte { priv bits: u32 }

pub fn Pte.empty() -> Pte
pub fn Pte.new(frame: u32, writable: bool) -> Pte
pub fn Pte.from_bits(bits: u32) -> Pte
pub fn Pte.bits(e: Pte) -> u32
pub fn Pte.frame(e: Pte) -> u32
pub fn Pte.is_present(e: Pte) -> bool
pub fn Pte.is_writable(e: Pte) -> bool
pub fn Pte.is_accessed(e: Pte) -> bool
pub fn Pte.is_dirty(e: Pte) -> bool
pub fn Pte.with_accessed(e: Pte) -> Pte
pub fn Pte.with_dirty(e: Pte) -> Pte
pub fn Pte.with_writable(e: Pte, writable: bool) -> Pte
```

`va` means virtual address, and `Pte` means page-table entry.

- **A1.** `split` returns the directory index, the table index and the offset, as drawn in section 3.
- **A2.** `join` undoes `split`. Callers only pass parts that are in range.
- **A3.** `page_of` returns the 20-bit page number.
- **A4.** `Pte` uses the layout in section 3. `Pte.empty` is all zeros. `Pte.new` is present, with the accessed and dirty bits clear. `from_bits` and `bits` keep all 32 bits unchanged.
- **A5.** `with_accessed` and `with_dirty` return a copy with that bit set. `with_writable` returns a copy with the writable bit set or cleared. Nothing else changes.

### Part B: Physical memory and page tables

```rust
pub struct PhysMem {
    // your private fields
}

pub fn PhysMem.new(frames: u32) -> PhysMem
pub fn PhysMem.frames(m: PhysMem) -> u32
pub fn PhysMem.add_frame(mut m: PhysMem) -> u32
pub fn PhysMem.read_u8(m: PhysMem, pa: u32) -> u8
pub fn PhysMem.write_u8(mut m: PhysMem, pa: u32, value: u8)
pub fn PhysMem.read_u32(m: PhysMem, pa: u32) -> u32
pub fn PhysMem.write_u32(mut m: PhysMem, pa: u32, value: u32)
pub fn PhysMem.frame(m: PhysMem, frame: u32) -> [u8]
pub fn PhysMem.fill_frame(mut m: PhysMem, frame: u32, from: [u8])

@derive(Copy, Eq, Show)
pub enum Access { Read, Write }

@derive(Copy, Eq, Show)
pub struct NotPresent { pub page: u32 }

@derive(Copy, Eq, Show)
pub struct ReadOnly { pub page: u32 }

@derive(Copy, Eq, Show)
pub struct PageTable { priv root: u32 }

pub fn PageTable.new(mut m: PhysMem) -> PageTable
pub fn PageTable.root(t: PageTable) -> u32
pub fn PageTable.entry(t: PageTable, m: PhysMem, page: u32) -> Pte
pub fn PageTable.set(t: PageTable, mut m: PhysMem, page: u32, entry: Pte)
pub fn PageTable.translate(t: PageTable, mut m: PhysMem, va: u32, access: Access) -> u32
    fails { NotPresent, ReadOnly }
```

`pa` means physical address. The physical address of a byte is `frame * 4096 + offset`.

- **B1.** `PhysMem.new` makes `frames` frames, all zeros. `frames` returns how many there are now. Callers only use addresses and frames that exist.
- **B2.** `read_u32` and `write_u32` store the lowest byte first. The address is always a multiple of 4.
- **B3.** `add_frame` adds one frame of zeros at the end and returns its number.
- **B4.** `frame` lends out the 4,096 bytes of one frame, without copying them. `fill_frame` replaces all the bytes of one frame. `from` always has 4,096 bytes.
- **B5.** The table is stored in physical memory, exactly as section 3 describes it. `PageTable.new` adds one frame for the directory, and `root` returns its number. `set` adds a frame for a second-level table the first time a page needs it. Its directory entry is `Pte.new(frame, true)` and never changes after that.
- **B6.** `entry` returns the entry for a page, or `Pte.empty()` when there is no second-level table for it. `entry` and `translate` never add frames.
- **B7.** `translate` returns the physical address. A read sets the accessed bit in the page’s entry. A write sets the accessed and dirty bits.
- **B8.** `translate` fails with `NotPresent` if the page isn’t present. Otherwise, it fails with `ReadOnly` for a write to a page that isn’t writable. A failed call changes nothing.

### Part C: Replacement policies

```rust
@derive(Copy, Eq, Show)
pub enum Policy { Fifo, Lru, Clock, Opt }

pub struct Replay { pub faults: u64, pub evicted: Vec<u32> }

pub fn replay(policy: Policy, frames: u32, pages: Vec<u32>) -> Replay
```

`replay` runs a list of page numbers through a policy, with no page table and no data. `frames` is at least 1. All frames start empty.

- **C1.** Each number in `pages` is one use of that page. If the page isn’t in a frame, that is a fault, and the page is loaded. Empty frames are filled first, from frame 0 upwards. When none is empty, the policy picks a page to replace, and the new page takes over its frame. `evicted` lists the replaced pages in order.
- **C2.** `Fifo` replaces the page that was loaded earliest. Using a page doesn’t change its place.
- **C3.** `Lru` replaces the page whose last use is furthest in the past.
- **C4.** `Clock` keeps a reference bit for every frame. The bit is set when a page is loaded and each time the page is used. The hand starts at frame 0 and moves only while a page is being replaced:
  1. If the bit under the hand is set, clear it, move the hand to the next frame and repeat.
  2. If it is clear, replace this page, then move the hand to the next frame.

  Frame 0 comes after the last frame.
- **C5.** `Opt` replaces the page whose next use is furthest in the future. A page that is never used again counts as further than any page that is. If several pages are never used again, it replaces the one in the lowest-numbered frame.
- **C6.** `replay` and `Machine` make the same decisions, so write the policy code once and use it in both. It should know about frames and page numbers, but not about page tables, the TLB or data.

### Part D: The machine

```rust
@derive(Copy, Show)
pub struct Config { pub frames: u32, pub tlb_slots: u64, pub policy: Policy }

@derive(Copy, Eq, Show)
pub struct Counts {
    pub accesses: u64
    pub tlb_hits: u64
    pub faults: u64
    pub evictions: u64
    pub write_backs: u64
}

pub struct Machine {
    // your private fields
}

pub fn Machine.new(config: Config, move future: Vec<u32>) -> Machine
pub fn Machine.read(mut m: Machine, va: u32) -> u8
pub fn Machine.write(mut m: Machine, va: u32, value: u8) fails { ReadOnly }
pub fn Machine.protect(mut m: Machine, page: u32)
pub fn Machine.entry(m: Machine, page: u32) -> Pte
pub fn Machine.counts(m: Machine) -> Counts
```

- **D1.** `Machine.new` makes a machine with `config.frames` empty data frames, numbered from 0, and nothing loaded. `config.frames` is at least 1. `future` lists the page of every access that will follow, in order, including writes that will be refused. Only `Opt` uses it. For the other policies, callers may pass an empty list.
- **D2.** Every read and write follows these steps in this order. Leave out the steps marked **TLB** until Part E.
  1. Count one access.
  2. **TLB:** look up the page. If it is there, count a TLB hit and go to step 4.
  3. Look in the page table. If the page isn’t present, that is a page fault: count it and load the page (D4).
  4. Tell the replacement policy that the page was used.
  5. If this is a write and the page is read-only, fail with `ReadOnly` and stop.
  6. Set the accessed bit in the page table. For a write, set the dirty bit too.
  7. **TLB:** after a miss, insert the page’s entry. After a hit that changed the dirty bit, replace the cached entry with the new one.
  8. Read or write the byte.
- **D3.** `entry` returns the page’s entry from the page table, or `Pte.empty()` if the page isn’t loaded. It counts nothing and changes nothing.
- **D4.** To load a page, take the lowest-numbered empty frame. If there is none, let the policy choose a page and evict it (D5), then use its frame. Fill the frame with the contents that were last written back for this page, or with zeros if there are none. The new entry has the accessed and dirty bits clear. It is writable unless the page is protected.
- **D5.** To evict a page, count an eviction. If its dirty bit is set, save the frame’s contents to swap and count a write-back. Then set its page-table entry to `Pte.empty()`. **TLB:** also remove the page from the TLB. Loading a page doesn’t remove its copy from swap.
- **D6.** `protect` makes a page read-only from now on, whether or not it is loaded, and also after it is evicted and loaded again. If the page is loaded, it clears the writable bit in its entry and leaves the other bits alone. **TLB:** it also removes the page from the TLB. It counts nothing.
- **D7.** Dirty pages that are still loaded at the end are not written back or counted.

A refused write therefore still counts as an access, can load the page, and counts as a use for the policy. It never sets a bit in the entry, and it never puts anything in the TLB.

### Part E: The TLB

```rust
pub struct Tlb {
    // your private fields
}

pub fn Tlb.new(slots: u64) -> Tlb
pub fn Tlb.lookup(mut t: Tlb, page: u32) -> Option<Pte>
pub fn Tlb.insert(mut t: Tlb, page: u32, entry: Pte)
pub fn Tlb.invalidate(mut t: Tlb, page: u32)
```

- **E1.** The TLB holds at most `slots` entries, and any page can use any slot. If the page is already there, `insert` replaces its entry. Otherwise, when the TLB is full, `insert` first drops the entry that was used longest ago.
- **E2.** An entry is used when it is inserted and when a lookup finds it. A lookup that finds nothing changes nothing.
- **E3.** `invalidate` removes a page’s entry and frees its slot. It does nothing if the page isn’t there.
- **E4.** With 0 slots, the TLB is off: `insert` does nothing and every lookup misses.
- **E5.** The machine uses the TLB as D2, D5 and D6 say. Every access that isn’t a TLB hit is a miss.
- **E6.** A TLB hit doesn’t read the page table, except when a write must set the dirty bit. The accessed bit needs no work on a hit, because step 6 set it before the entry was cached.
- **E7.** For the same accesses, every result except `tlb_hits` is the same for every number of slots. That includes the bytes read, the other counts and the page-table entries.

### Part F: The trace runner

```rust
@derive(Copy, Eq, Show)
pub struct Step { pub access: Access, pub va: u32 }

@derive(Copy, Eq, Show)
pub struct BadTrace { pub line: u64 }

pub fn parse_trace(text: str) -> Vec<Step> fails { BadTrace }
pub fn run_trace(steps: Vec<Step>, config: Config) -> Counts
pub fn compare(steps: Vec<Step>, frames: u32, tlb_slots: u64) -> str

pub fn run_file(path: str, frames: u32, tlb_slots: u64)
    needs { std.sys.Fs, std.sys.Stdio }
    fails { std.sys.IoError, std.Malformed, BadTrace }
```

- **F1.** A trace has one access per line: `r` or `w`, then one or more spaces or tabs, then an address. The address is an optional `0x`, always with a small `x`, followed by 1 to 8 hexadecimal digits. The digits may be capitals or small letters. Spaces, tabs and a carriage return around a line are ignored. So are blank lines, and lines whose first other character is `#`. Anything else fails with `BadTrace`. Its `line` is the number of the first bad line, counting every line from 1.
- **F2.** `run_trace` runs the steps on a new machine and returns its counts. It gives the machine the list of pages that `Opt` needs. The values it writes don’t matter.
- **F3.** `compare` runs all four policies and returns the text shown in section 5: a line about the accesses, a line about the setup, an empty line, the column names, and one line for each policy in the order FIFO, LRU, Clock, OPT. `pages` is the number of different pages in the trace. The policy names are left-aligned in 6 characters. The numbers are right-aligned in columns of 8, 11, 13, 10 and 12 characters, and the percent sign is part of the last one. Every line, including the last, ends with a newline and has no spaces at its end. The words don’t change for 1, as in `1 reads`.
- **F4.** The fault rate is faults divided by accesses, as a percentage with one decimal. Halves round up, so 6.25% prints as `6.3%`. With no accesses it is `0.0%`.
- **F5.** `run_file` reads the file and prints the result of `compare`. If the trace is bad, it prints nothing.
- **F6.** The program takes these arguments. Options may come before or after the file.

| Argument | Meaning | Allowed | Default |
| --- | --- | --- | --- |
| `FILE` | The trace file | Exactly one | None: it is required |
| `--frames N` | Data frames | 1 to 1024 | 8 |
| `--tlb N` | TLB slots | 0 to 64 | 4 |

- **F7.** On any error, the program prints a helpful message to standard error, prints nothing to standard output and exits with a non-zero status. For a bad trace line, the message contains `FILE:LINE:`, such as `copy.trace:3:`. For a missing file, it contains the file name. The rest of the wording is yours.
- **F8.** After printing the table, it exits with status 0.

## 5. Expected outcomes

Your output should match these samples exactly. The numbers in this section and the next come from a separate reference program written in Python.

### A copy loop

Save this as `copy.trace`. Page `0x400` holds the code, `0x10000` and `0x10001` hold the source, `0x20000` and `0x20001` hold the destination, and `0x7ffff` is the stack.

```text
# copy a[] to b[], one half page per turn
r 0x00400000
r 0x10000000
r 0x00400004
w 0x20000000
w 0x7ffffff0

r 0x00400010
r 0x10000800
w 0x20000800

r 0x00400020
r 0x10001000
r 0x00400024
w 0x20001000
r 0x7ffffff0

r 0x00400030
r 0x10001800
w 0x20001800
```

`blood run -- copy.trace --frames 3 --tlb 2` prints:

```text
accesses: 16 (11 reads, 5 writes)
pages: 6  frames: 3  TLB slots: 2

policy  faults  evictions  write-backs  TLB hits  fault rate
FIFO        12          9            3         1       75.0%
LRU         11          8            4         2       68.8%
Clock       13         10            4         2       81.3%
OPT          8          5            2         4       50.0%
```

LRU has fewer faults than FIFO here, but more write-backs. Fewer faults don’t always mean less work for the disk.

### Belady’s anomaly

More memory should mean fewer faults. In 1969, Belady, Nelson and Shedler published a short list of pages for which that is false: `1 2 3 4 1 2 5 1 2 3 4 5`. As a trace, it is 12 reads: `r 0x1000`, `r 0x2000` and so on.

With `--frames 3 --tlb 2`:

```text
accesses: 12 (12 reads, 0 writes)
pages: 5  frames: 3  TLB slots: 2

policy  faults  evictions  write-backs  TLB hits  fault rate
FIFO         9          6            0         0       75.0%
LRU         10          7            0         0       83.3%
Clock        9          6            0         0       75.0%
OPT          7          4            0         0       58.3%
```

With `--frames 4 --tlb 2`:

```text
accesses: 12 (12 reads, 0 writes)
pages: 5  frames: 4  TLB slots: 2

policy  faults  evictions  write-backs  TLB hits  fault rate
FIFO        10          6            0         0       83.3%
LRU          8          4            0         0       66.7%
Clock       10          6            0         0       83.3%
OPT          6          2            0         0       50.0%
```

FIFO goes from 9 faults to 10 when it gets a fourth frame.

## 6. Acceptance criteria

A submission is accepted for full marking when every item below passes. Tick each one only after an automated test or a manual run proves it.

### Addresses and page tables

- [ ] **AC1.** `split` gives the values below, and `join` undoes `split` for random addresses.

| Address | Directory | Table | Offset | Page number |
| --- | --- | --- | --- | --- |
| `0x00403004` | 1 | 3 | 4 | 1027 |
| `0xDEADBEEF` | 890 | 731 | 3823 | 912091 |
| `0xFFFFFFFF` | 1023 | 1023 | 4095 | 1048575 |

- [ ] **AC2.** `Pte.new(5, true)` has the bits `0x5003`. Setting its accessed bit gives `0x5023`. Setting its dirty bit as well gives `0x5063`.
- [ ] **AC3.** A test that reads physical memory by hand, starting at `root`, finds every entry where section 3 says it is. Second-level tables appear only when a page needs one.
- [ ] **AC4.** `translate` returns the right address, sets the right bits, and changes nothing when it fails.
- [ ] **AC5.** A table filled with random pages agrees with a plain `Map` from page to frame.

### Replacement policies

- [ ] **AC6.** Belady’s list gives these faults.

| Frames | 1 | 2 | 3 | 4 | 5 |
| --- | --- | --- | --- | --- | --- |
| FIFO | 12 | 12 | 9 | 10 | 5 |
| LRU | 12 | 12 | 10 | 8 | 5 |
| Clock | 12 | 12 | 9 | 10 | 5 |
| OPT | 12 | 9 | 7 | 6 | 5 |

- [ ] **AC7.** The list `7 0 1 2 0 3 0 4 2 3 0 3 2 1 2 0 1 7 0 1` gives these faults. The FIFO, LRU and OPT values for 3 frames are well-known textbook results.

| Frames | 1 | 2 | 3 | 4 | 5 | 6 |
| --- | --- | --- | --- | --- | --- | --- |
| FIFO | 20 | 15 | 15 | 10 | 9 | 6 |
| LRU | 20 | 17 | 12 | 8 | 7 | 6 |
| Clock | 20 | 15 | 14 | 9 | 9 | 6 |
| OPT | 20 | 13 | 9 | 8 | 7 | 6 |

- [ ] **AC8.** On random lists, OPT never has more faults than another policy. LRU and OPT never have more faults when they get more frames.

### The machine

- [ ] **AC9.** Every read returns the last value written to that address, or 0 if there is none. This holds for every policy and any number of frames, including 1.
- [ ] **AC10.** Only dirty pages are written back. A page that comes back from swap is clean, and it keeps its contents however often it is replaced.
- [ ] **AC11.** For the same accesses, the machine and `replay` count the same faults and evictions.
- [ ] **AC12.** A write to a protected page fails with `ReadOnly` and never changes memory, also after the page was replaced and loaded again.

### The TLB

- [ ] **AC13.** The TLB alone follows E1 to E4.
- [ ] **AC14.** Turning the TLB on, with any number of slots, changes nothing except `tlb_hits`.
- [ ] **AC15.** An array has 64 rows, each exactly one page long. Reading one byte in every 64 takes 4,096 reads. With 8 frames and 4 TLB slots, the order of the loops decides everything:

| Order | Policy | Faults | TLB hits |
| --- | --- | --- | --- |
| Row by row | All four | 64 | 4,032 |
| Column by column | FIFO, LRU and Clock | 4,096 | 0 |
| Column by column | OPT | 3,648 | 0 |

### The trace runner

- [ ] **AC16.** `parse_trace` accepts what F1 allows, refuses everything else, and names the right line.
- [ ] **AC17.** The three samples in section 5 match exactly.
- [ ] **AC18.** A bad line, a missing file, a file that isn’t text, a missing or extra argument and a value out of range all behave as F7 says. None of them crashes the program.

### Quality

- [ ] **AC19.** `blood check` and `blood test` finish without errors, and `blood lint` shows no warnings about your own source files, except those named `unwired_export`. Those are expected, because only tests call some required functions, and they make lint exit with status 1 even when nothing else is wrong. Any other warning fails `check_cli.sh`. Lines marked `advice` and warnings about `*_tests.blood` files don’t count.
- [ ] **AC20.** Apart from test files, only `main.blood` contains a `needs` clause.
- [ ] **AC21.** A release build made with `blood build -o ./vmem` runs a trace of 20,000 accesses. `check_cli.sh` makes one.

### Required tests

The supplied test pack checks the acceptance criteria, but it doesn’t count towards the Tests marks. Write your own as well. Include at least one test of each kind:

1. **Example tests** for AC1, AC2, AC4, AC6 and AC10, with values you worked out by hand.
2. **Property tests** on random accesses that check these facts:
   - Faults equal evictions plus the number of frames in use at the end.
   - Write-backs are never more than evictions.
   - OPT never has more faults than the other policies.
3. **Comparisons with a slow model.** Check the machine’s reads against a plain `Map<u32, u8>`. Check at least LRU against a version that is written in a different way, such as one that searches the whole history each time.
4. **An end-to-end run** that writes a trace to an in-memory file, calls `run_file` and checks the printed table.

Property tests and end-to-end runs take these forms:

```rust
test "reads return the last write" (seed: u64) {
    let random = std.tape.fresh(seed)
    let page = random.pick(9)
    // Use random.pick(n) to choose a page, an offset, a value and whether to write.
    assert page < 9
}

test "a trace file prints the table" {
    provide { std.sys.MemFs, std.sys.Stdio.Capture } {
        std.sys.write_text("small.trace", "r 0x1000\nw 0x1004\n")?
        run_file("small.trace", 3, 2)?
        let out = std.sys.Stdio.Capture.stdout_text()?
        assert out.contains("accesses: 2 (1 reads, 1 writes)")
    }
}
```

## 7. Marking scheme

The core assignment is worth 100 marks, and 50 is a pass. Extensions can add up to 10, with the total capped at 100.

| Component | Marks | Full marks | Pass level |
| --- | --- | --- | --- |
| Addresses and page tables (Parts A and B) | 20 | AC1 to AC5 pass | `split`, `Pte` and `translate` work for pages in one second-level table |
| Replacement policies (Part C) | 15 | AC6 to AC8 pass | FIFO and LRU are correct |
| The machine (Part D) | 15 | AC9 to AC12 pass | Reads return the last write with one policy |
| The TLB (Part E) | 10 | AC13 to AC15 pass | The TLB works on its own |
| The trace runner (Part F) | 5 | AC16 to AC18 and AC21 pass | The first sample in section 5 prints |
| Tests | 15 | All four kinds, and a deliberate bug makes one fail | Example tests for Parts A to C |
| Code quality | 10 | AC19 and AC20 pass, one copy of the policy code, private fields, small functions, no needless `.clone()` | Readable, with input and output only in `main.blood` |
| Report | 10 | Specific answers with examples from your code | Every question answered |

### Deductions

- **Doesn’t compile with the pinned version:** maximum 40 marks overall.
- **Crashes on a bad trace or bad arguments:** 5 marks for each distinct cause, up to 15.
- **Output differs from section 5:** 1 mark for each difference in wording or layout, up to 5.

## 8. Milestones and submission

Work in this order and commit after each milestone. Each one leaves you with a program that runs. Until milestone 7, let `main` print something small that shows your progress, such as the parts of one address or the faults for Belady’s list.

1. **Setup:** the new project builds, tests and runs. If your work isn’t in Git yet, run `git init` before your first commit.
2. **Addresses:** Part A passes AC1 and AC2.
3. **Page tables:** physical memory first, then `set` and `entry`, then `translate`. AC3 to AC5 pass.
4. **Policies:** FIFO first, then LRU, Clock and OPT. AC6 to AC8 pass.
5. **The machine, without a TLB:** start with more frames than pages, then add eviction and swap, then `protect`. AC9 to AC12 pass. Ignore `config.tlb_slots`, and let `tlb_hits` stay 0.
6. **The TLB:** write `Tlb` on its own for AC13. Then add the steps marked **TLB** to the machine for AC14 and AC15.
7. **The trace runner:** parsing, the table, then the arguments. AC16 to AC18 pass.
8. **Finish:** your own tests, lint, release build and report.

### When to add each supplied test file

Copy a file from `supplied-tests/` into `vmem/` only once the code it needs exists. If a test file names something that doesn’t exist yet, `blood test` fails and may run no tests at all. Give your own test files other names, such as `my_tests.blood`, because copying a supplied file replaces one with the same name. Names that start with `t_`, and the types `TOp` and `TRng`, are taken by the supplied tests. Later files use helpers from earlier ones, so add them in this order and keep them all.

| Milestone | Add | Needs |
| --- | --- | --- |
| 2 | `addr_tests.blood` | Part A |
| 3 | `table_tests.blood` | Part B |
| 4 | `policy_tests.blood` | Part C |
| 5 | `machine_tests.blood` | Part D, without the TLB steps |
| 6 | `tlb_tests.blood` | `Tlb` on its own |
| 6 | `cached_tests.blood` | The TLB steps in the machine |
| 7 | `trace_tests.blood` | Part F, including `run_file` |
| 7 | `check_cli.sh` | The whole program. Run it with `sh check_cli.sh` |

### What to submit

- [ ] A Git repository with your source, tests and `package.blood`
- [ ] A `README.md` that says how to build, run and test the simulator
- [ ] A `REPORT.md` of 600 to 900 words
- [ ] Two traces of your own, with the table each one prints and one sentence on what it shows

### Report questions

1. Choose one read parameter, one `mut` parameter and one `move` parameter. Why does each need that access? What does the compiler say if you change it?
2. The TLB is a copy of the page table. List every place in your code that has to update or remove a TLB entry. For each one, what would a program see if you forgot it?
3. Repeat the column-by-column run from AC15 with LRU and 63 frames, then with 64. Explain the difference. How would you change a real program that behaves like this?
4. LRU has to hear about every access. Why can’t a real operating system do that? What does Clock use instead?
5. Your Clock keeps its own reference bits. Suppose it used the accessed bits in the page table instead. What would it have to do to the TLB each time it cleared one, and why?

### Hints

- **Number types:** a `Vec` index is a `u64`, but addresses are `u32`. Convert in one or two small helpers, not everywhere.
- **Masks:** in Blood, `bits & 1 != 0` means `(bits & 1) != 0`. In C and TypeScript it doesn’t.
- **Two fields at once:** Blood tracks each field of a struct separately. A method on one field can take another field as a `mut` argument.
- **Two errors:** a `catch` can handle one error type and end with `_ => ?` to pass on the rest.
- **Arguments:** the `cli` package can read them for you. Run `blood show cli.Command` to see how. Put `@derive(cli.Command)` on a struct with one field for each argument, and call `cli.parse<YourStruct>(std.os.args())`. A field is a required `--name VALUE` option unless you write `@cli.Command(positional: true)` above it, as `FILE` needs, or give it a default in quotes, such as `@cli.Command(default: "8")`. If the call fails, give the error to `cli.report`, which prints it and returns the exit status. The package doesn’t know the limits in F6, so check those yourself. `cli.refuse("...")` makes an error with your own message.
- **One walk is enough:** `translate` already does the look-up in step 3 of D2, and steps 5 and 6. The machine should call it, not repeat it. When it fails with `NotPresent`, count the fault, load the page and call it again. Do step 4 once for each access, and only when the page is in a frame. For a page that is already loaded, nobody can see whether step 4 happens just before or just after `translate`, but it must happen for a refused write too. So tell the policy before you pass `ReadOnly` on.
- **Reads can’t be refused:** `Machine.read` has no `fails`, but it will probably share code with `Machine.write`, which has. Decide where that difference is handled.
- **LRU:** a counter that goes up by one for every access is enough. You don’t need a linked list.
- **OPT:** searching forward through the list for each page is fast enough for every supplied test.
- **Swap:** `Map.get_view` gives you a view of a `Vec<u8>`. Where a `[u8]` is wanted, add `.view_of()`.
- **When AC14 fails:** find the first access where the runs with and without the TLB differ. The bug is usually in an earlier step that changed the page table and not the TLB.

### Extensions (up to 10 marks)

| Extension | Marks |
| --- | --- |
| Copy-on-write fork: two machines share frames until one of them writes | 4 |
| Several processes with their own page tables, and address-space identifiers so that a switch doesn’t empty the TLB | 4 |
| Make Clock use the accessed bits in the page table, and write a test that fails if you forget the TLB | 3 |
| Large pages: a directory entry that maps 4 MiB directly, with the TLB hits before and after | 3 |
| A working-set or page-fault-frequency policy that changes the number of frames while it runs | 3 |
| `--sweep N`: print the faults of every policy for 1 to N frames | 2 |
| Read traces made by Valgrind’s Lackey tool | 2 |

## References

- [Operating Systems: Three Easy Pieces](https://pages.cs.wisc.edu/~remzi/OSTEP/), a free textbook. The chapters on [paging](https://pages.cs.wisc.edu/~remzi/OSTEP/vm-paging.pdf), [TLBs](https://pages.cs.wisc.edu/~remzi/OSTEP/vm-tlbs.pdf), [smaller tables](https://pages.cs.wisc.edu/~remzi/OSTEP/vm-smalltables.pdf), [swapping](https://pages.cs.wisc.edu/~remzi/OSTEP/vm-beyondphys.pdf) and [replacement policies](https://pages.cs.wisc.edu/~remzi/OSTEP/vm-beyondphys-policy.pdf) match this assignment
- [Lecture notes on virtual memory](https://www.cs.uic.edu/~jbell/CourseNotes/OperatingSystems/9_VirtualMemory.html), University of Illinois Chicago, with the textbook list from AC7 worked out
- L. A. Belady, R. A. Nelson and G. S. Shedler, “An anomaly in space-time characteristics of certain programs running in a paging machine”, *Communications of the ACM* 12(6), 1969
- [Intel Software Developer’s Manual](https://www.intel.com/content/www/us/en/developer/articles/technical/intel-sdm.html), volume 3, for the real entry layout
- [Multi-Gen LRU](https://docs.kernel.org/admin-guide/mm/multigen_lru.html), how Linux chooses pages today
- [PostgreSQL’s notes on buffer replacement](https://github.com/postgres/postgres/blob/master/src/backend/storage/buffer/README), a clock sweep in a database
- [Redis key eviction](https://redis.io/docs/latest/develop/reference/eviction/), approximate LRU in a cache
- [Valgrind’s Lackey tool](https://valgrind.org/docs/manual/lk-manual.html), for the extension
- [Blood language guide](https://github.com/anomalyco/blood/blob/HEAD/docs/guide/language.md)
- [Blood ownership guide](https://github.com/anomalyco/blood/blob/HEAD/docs/guide/ownership.md)
- [Blood effects and errors guide](https://github.com/anomalyco/blood/blob/HEAD/docs/guide/effects.md)
- [Blood bytes and slices guide](https://github.com/anomalyco/blood/blob/HEAD/docs/guide/bytes.md)
- [Blood testing guide](https://github.com/anomalyco/blood/blob/HEAD/docs/guide/testing.md)
- [Common traps](https://github.com/anomalyco/blood/blob/HEAD/docs/guide/traps.md)
- [Blood 0.0.21 release notes](https://github.com/anomalyco/blood/blob/HEAD/releases/v0.0.21.md)
