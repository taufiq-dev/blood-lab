# Assignment: Storage engine: buffer pool and on-disk B+ tree

Build a small key-value database that lives in one file. It is an individual assignment worth 100 marks. Difficulty: **Hard**.

## 1. Overview

You will write a program that stores numbered text values in a file, finds them again fast, and still has them after it is closed and reopened. It has the same three layers as a real database: a pager that moves 4 KiB pages to and from the file, a buffer pool that keeps a few pages in memory, and a B+ tree made of those pages.

You start from the hello program in `pagedb/`. No other code is given.

### Learning outcomes

By the end you should be able to:

1. Lay out data in fixed-size pages, byte by byte, and read it back without trusting it.
2. Use Blood’s linear types for things that must be given back: an open file and a pinned page.
3. Choose correctly between read, `mut` and `move` parameters, and return views into data you own.
4. Report expected errors with `fails`, and release resources on every path with `defer` and `errdefer`.
5. Implement search, insert, delete and range scan in a B+ tree that is larger than memory.
6. Test storage code with example tests, random tests against a simple model, damaged files and a simulated disk.

### Is this useful today?

Yes. Many of the most used databases still work this way.

- **Where it is used.** [SQLite](https://www.sqlite.org/fileformat2.html) stores a whole database in one file of equal pages, and its tables and indexes are B-trees. Its authors estimate that [over one trillion SQLite databases](https://www.sqlite.org/mostdeployed.html) are in use. [PostgreSQL](https://www.postgresql.org/docs/current/btree.html) uses B-tree indexes made of pages that are normally 8 kB, and its [shared buffers](https://github.com/postgres/postgres/blob/master/src/backend/storage/buffer/README) have pins and an eviction rule, like yours. MySQL’s InnoDB has [B-tree indexes](https://dev.mysql.com/doc/refman/8.4/en/innodb-physical-structure.html) and a [buffer pool](https://dev.mysql.com/doc/refman/8.4/en/innodb-buffer-pool.html) that uses a form of LRU.
- **The main alternative to the B+ tree** is the log-structured merge tree (LSM tree), used by [RocksDB](https://github.com/facebook/rocksdb/wiki/RocksDB-Overview) and [LevelDB](https://github.com/google/leveldb). It collects writes in memory, writes them out as sorted files, and merges those files later. Random writes get cheaper. Reads and scans may have to look in several files. Broadly, a B+ tree suits mixed and read-heavy work, and an LSM tree suits heavy writing.
- **The main alternative to the buffer pool** is `mmap`, where the operating system loads and evicts the pages. [LMDB](http://www.lmdb.tech/doc/) works this way and is successful. A [2022 paper](https://www.cidrdb.org/cidr2022/papers/p13-crotty.pdf) argues that most databases should not copy it: the system may write a changed page at any time, read errors arrive as signals, and eviction gets slow under load.
- **When you would not write it yourself:** nearly always. Use SQLite, or a library such as RocksDB or LMDB. They survive crashes and handle several users at once. Your program will do neither.
- **What it teaches.** In Blood: linear types, views, typed errors, and code split by the services it needs. About systems: caching, file formats, and why databases care about pages more than about bytes. A buffer pool is also the same idea as virtual memory, written by hand.

### Assumed knowledge

You know what a binary search tree is, and what bytes, hexadecimal and little-endian numbers are. You have written some Blood: structs, enums, `match`, `fails` and tests. Assignments 04 (trees) and 06 (paging) use related ideas, but you don’t need to have done them.

### Constraints

- Use only `std` for the 100 core marks.
- Don’t use `std.Unsafe`, C code or `mmap`.
- Write the pager, pool and tree yourself. You may use documentation, and AI tools for explanations and review. Record any AI help in your report.

## 2. Setup

Blood 0.0.21 is already installed, and the project already exists in `pagedb/`, pinned to 0.0.21. Run these from inside `pagedb/`:

```sh
blood check
blood test
blood run
```

Setup is complete when `blood test` passes and `blood run` prints `hello from pagedb`. The `.gitignore` file already skips `*.pdb`, so use that ending for your test databases.

| Command | Use |
| --- | --- |
| `blood test -k AC5` | Run only tests whose name contains “AC5” |
| `blood test --slowest 5` | Show where the test time goes. Tests with a saved result are left out |
| `blood build -o ./pagedb` | Build a release program |
| `blood run -- zoo.pdb scan` | Run the program with arguments |
| `blood show std.sys.Fs --sig` | List what the file service can do |
| `blood map --sig std/bytes.blood` | List the byte buffer functions |
| `blood guide bytes` | Read the reference card on bytes and slices |

## 3. Background

### Pages and the pager

A disk is slow to reach but quick once it gets going, so databases read and write whole **pages**. Here a page is 4096 bytes. Page *n* starts at byte `n * 4096` of the file. Page 0 is the **header**, which describes the file. Every other page holds one tree node. A “pointer” from one node to another is just a page number.

### The buffer pool

The pool owns a fixed number of page-sized buffers called **frames**. To use a page, you ask the pool to **fetch** it.

```text
fetch(page)
  Is the page in a frame?
    yes -> hit
    no  -> miss: find a frame, read the page into it
  Pin the page and hand it out.

find a frame
  Is a frame still empty?
    yes -> use it
    no  -> take the unpinned page that was used longest ago
             changed since it was read? -> write it to the file first
             evict it and use its frame
           every page is pinned? -> fail
```

- A **pin** says “I am using this page”. A pinned page must stay where it is. You **unpin** it when you are done.
- A page is **dirty** if it changed in memory and the file still has the old bytes.
- Evicting the page used longest ago is called **LRU**, for least recently used.

In C++, a forgotten unpin is a classic bug: the pool slowly fills up with pages nobody uses. In Blood you can make a pin a **linear** value. Then forgetting it is a compile error, even on the path where a `?` leaves early.

### The B+ tree

All entries are in the **leaves**, in key order. Each leaf also names the next leaf, so a scan can walk along the bottom. **Inner nodes** hold only keys and children, and guide the search. A node with children c0, c1, c2 has two keys k1, k2:

```text
          [ k1 , k2 ]
         /     |     \
       c0      c1     c2
  key < k1     |     k2 <= key
         k1 <= key < k2
```

A key that is equal to a separator goes to the right.

The tree grows upwards. When a leaf has too many entries, it splits in two and hands its parent a key and a new child. That can make the parent too big, so the parent splits as well. If the root splits, a new root is made above it. This is why every leaf is always at the same depth.

Here is a tree with at most 4 entries in a leaf and at most 4 children in an inner node, after inserting 1 to 13 in order, and then 14:

```text
after 13                [4 7 10]
             [1 2 3] [4 5 6] [7 8 9] [10 11 12 13]

after 14                  [10]
                 [4 7]            [13]
        [1 2 3] [4 5 6] [7 8 9]  [10 11 12] [13 14]
```

Key 14 overfills the last leaf, so it splits, and 13 goes up as a **copy**. The root then has 5 children, so it splits too, and 10 **moves** up: it is no longer in either half.

### What this design doesn’t protect

Changed pages reach the file in whatever order the pool evicts them. If the program or the machine stops in the middle of that, the file can hold a mixture of old and new pages. **A crash in the middle of a write can lose data or damage the tree.** You only promise that the file is complete after `flush` or `close` returns. Real databases fix this with a write-ahead log, which is an extension here.

There are two smaller gaps. The name of a new file is stored in its folder, and this program doesn’t sync the folder. If the whole machine crashes soon after `create`, the file itself can be missing. The program also assumes that nobody else is using the file.

### Files in Blood

File access goes through the service `std.sys.Fs`. An open file is a `std.os.Fd`, which is linear: the compiler makes you close it. `read_at` and `write_at` work at a given offset. `read_at` **appends** to a byte buffer and returns how many bytes it got, which is fewer than you asked for only at the end of the file. In tests, `std.sys.MemFs` keeps the files in memory, and `std.r#test.TempDir` gives you a real folder that is deleted afterwards. This example compiles on 0.0.21:

```rust
/// Counts visits in the first byte of a file.
fn count_visit(path: str) -> u8 needs { std.sys.Fs } fails { std.sys.IoError } {
    let fd = std.sys.Fs.open(path, .ReadWriteCreate)?
    defer std.sys.Fs.close_quiet(move fd)
    let old = std.bytes.Bytes.new()
    let got = std.sys.Fs.read_at(fd, 0, 1, mut old)?
    let visits = if got == 0 { 1 } else { old.byte(0) + 1 }
    let _ = std.sys.Fs.write_at(fd, 0, [visits])?
    visits
}

test "in memory" {
    provide { std.sys.MemFs } {
        assert count_visit("visits")? == 1
        assert count_visit("visits")? == 2
    }
}

test "on a real disk" {
    provide { std.sys.Host } {
        let dir = std.r#test.TempDir.new()?
        defer dir.close()?
        assert count_visit(dir.join("visits")?)? == 1
    }
}
```

### Linear values in Blood

This is the same idea with library books. `defer` hands the loan back on every way out of the function, including the `fail`. Note the `from s`: the returned view borrows from the shelf, not from the loan.

```rust
pub linear struct Loan { priv book: u64 }

struct Shelf { books: Vec<str>, out: u64 }

fn Shelf.lend(mut s: Shelf, book: u64) -> Loan {
    s.out += 1
    Loan { book }
}

fn Shelf.title(s: Shelf, loan: Loan) -> view str from s { s.books[loan.book] }

fn Shelf.give_back(mut s: Shelf, move loan: Loan) {
    let Loan { .. } = move loan
    s.out -= 1
}

fn first_letter(mut s: Shelf, book: u64) -> u8 fails { std.Malformed } {
    let loan = s.lend(book)
    defer s.give_back(move loan)
    let title = s.title(loan)
    if title.is_empty() { fail std.Malformed { at: 0 } }
    title.byte(0)
}
```

A struct that contains a linear value must be linear too.

## 4. Specification

The program has five parts. The names and signatures below are the contract your tests rely on, so keep them. How you store things inside `Pager`, `Pin`, `Pool` and `Db`, and how you lay out a node in its page, is up to you. You may add your own helpers.

These signatures compile with Blood 0.0.21.

### Project layout

| File | Holds | Services |
| --- | --- | --- |
| `pager.blood` | `DbError`, `Limits`, the pager and the header page | `Fs` |
| `pool.blood` | The buffer pool | `Fs` |
| `node.blood` | `Entry`, and turning a node into page bytes and back | None |
| `tree.blood` | The B+ tree | `Fs` |
| `commands.blood` | One command, from arguments to exit status | `Fs`, `Stdio` |
| `main.blood` | `main` | `Fs`, `Stdio`, `Env` |
| `*_tests.blood` | Tests | Provided in each test |

You may split these further. Only `commands.blood` and `main.blood` may mention `Stdio`. Every file starts with `namespace pagedb`.

### Part A: Pager

```rust
pub const PAGE_SIZE: u64 = 4096

@derive(Copy, Eq, Show)
pub enum DbError {
    BadLimits,
    BadMagic,
    BadVersion { found: u32 },
    BadHeader,
    Truncated,
    BadPage { page: u64 },
    PoolFull,
    ValueTooLong { len: u64 },
}

@derive(Copy, Eq, Show)
pub struct Limits { leaf_max: u64 = 63, inner_max: u64 = 252 }

// You also write: pub linear struct Pager

pub fn Pager.create(path: str, limits: Limits) -> Pager
    needs { std.sys.Fs } fails { DbError, std.sys.IoError }
pub fn Pager.open(path: str) -> Pager
    needs { std.sys.Fs } fails { DbError, std.sys.IoError }

pub fn Pager.limits(p: Pager) -> Limits
pub fn Pager.page_count(p: Pager) -> u64
pub fn Pager.root(p: Pager) -> u64
pub fn Pager.set_root(mut p: Pager, page: u64)

pub fn Pager.allocate(mut p: Pager) -> u64
    needs { std.sys.Fs } fails { std.sys.IoError }
pub fn Pager.read_page(p: Pager, page: u64, mut into: std.bytes.Bytes)
    needs { std.sys.Fs } fails { DbError, std.sys.IoError }
pub fn Pager.write_page(p: Pager, page: u64, bytes: [u8])
    needs { std.sys.Fs } fails { DbError, std.sys.IoError }

pub fn Pager.sync(p: Pager) needs { std.sys.Fs } fails { std.sys.IoError }
pub fn Pager.close(move p: Pager) needs { std.sys.Fs } fails { std.sys.IoError }
pub fn Pager.abandon(move p: Pager) needs { std.sys.Fs }
```

`Pager` needs `priv` fields of your choice. The same goes for `Pin`, `Pool` and `Db` below.

The header page is fixed byte by byte, because tests read it. Numbers are little-endian. Bytes 40 to 4095 are zero.

| Offset | Size | Field | Value in a new file |
| --- | --- | --- | --- |
| 0 | 8 | Magic number: the letters `BLOODPDB` | |
| 8 | 4 | Version of this format | 1 |
| 12 | 4 | Page size | 4096 |
| 16 | 8 | Page count, including the header page | 1 |
| 24 | 8 | Root page number, 0 for none | 0 |
| 32 | 4 | `leaf_max` | From `limits` |
| 36 | 4 | `inner_max` | From `limits` |

- **A1.** `create` makes a file that holds only the header page. `leaf_max` must be 2 to 63 and `inner_max` must be 3 to 252. Otherwise it fails with `.BadLimits` and makes no file. If the file already exists, it fails with an `IoError` of kind `Exists` and leaves the file alone.
- **A2.** `open` opens an existing file for reading and writing. A missing file is an `IoError` of kind `NotFound`, and `open` never creates one. It makes these checks in this order, and extra bytes after the last page are ignored.

| Check | Failure |
| --- | --- |
| 1. The file has fewer than 4096 bytes | `.Truncated` |
| 2. The magic number is wrong | `.BadMagic` |
| 3. The version isn’t 1 | `.BadVersion` with the version found |
| 4. The page size isn’t 4096, a limit is out of range, the page count is 0, or the root isn’t below the page count | `.BadHeader` |
| 5. The file has fewer whole pages than the page count | `.Truncated` |

- **A3.** `allocate` adds a page of 4096 zero bytes to the file straight away and returns its number. The first is 1, the next 2, and so on.
- **A4.** `read_page` **replaces** the contents of `into` with the page’s 4096 bytes. `write_page` takes exactly 4096 bytes. Any other length is a mistake in the calling code, so a `requires` clause fits. Both fail with `.BadPage` for page 0 and for any page at or above the page count.
- **A5.** `allocate` and `set_root` change the page count and root in memory only. `sync` writes the header page and asks the system to put the file on disk, with `std.sys.Fs.sync` and `.Stable`. `close` does the same and then closes the file, even if the sync fails. `abandon` closes the file without writing anything. It can’t fail, so you can use it in `defer` and `errdefer`.

### Part B: Buffer pool

```rust
@derive(Copy, Eq, Show)
pub struct PoolStats { hits: u64 = 0, misses: u64 = 0, evictions: u64 = 0, writes: u64 = 0 }

// You also write: pub linear struct Pin, pub linear struct Pool

pub fn Pin.page(pin: Pin) -> u64

pub fn Pool.new(move pager: Pager, frames: u64) -> Pool
pub fn Pool.fetch(mut p: Pool, page: u64) -> Pin
    needs { std.sys.Fs } fails { DbError, std.sys.IoError }
pub fn Pool.allocate(mut p: Pool) -> Pin
    needs { std.sys.Fs } fails { DbError, std.sys.IoError }
pub fn Pool.bytes(p: Pool, pin: Pin) -> [u8] from p
pub fn Pool.bytes_mut(mut p: Pool, pin: Pin) -> [u8] from p
pub fn Pool.unpin(mut p: Pool, move pin: Pin)
pub fn Pool.stats(p: Pool) -> PoolStats

pub fn Pool.flush(mut p: Pool) needs { std.sys.Fs } fails { DbError, std.sys.IoError }
pub fn Pool.close(move p: Pool) needs { std.sys.Fs } fails { DbError, std.sys.IoError }
pub fn Pool.abandon(move p: Pool) needs { std.sys.Fs }
```

`frames` is at least 1. As in A4, a smaller number is a mistake in the calling code. The header page never enters the pool.

- **B1.** `fetch` pins a page and returns the pin. `Pin.page` gives the page number back. If the page is in memory, that is a hit. Otherwise it is a miss, and the page is read from the file.
- **B2.** `allocate` adds a page with `Pager.allocate`, puts it in a frame and pins it. Its bytes are all zero, whatever the frame held before. It is neither a hit nor a miss, and the new page starts clean.
- **B3.** An empty frame is always used first. If there is none, the pool evicts the unpinned page whose **last use** is oldest. Each successful `fetch` or `allocate` of a page is a use. Unpinning is not. A dirty page is written to the file before its frame is reused.
- **B4.** A page may be pinned several times and needs as many unpins. A pinned page is never evicted and its bytes never move or change by themselves. If a frame is needed and every page is pinned, the call fails with `.PoolFull`.
- **B5.** `bytes` gives a view of the 4096 bytes. `bytes_mut` gives a view you can write to, and marks the page dirty. Changing a page doesn’t touch the file. Only an eviction, `flush` or `close` writes it.
- **B6.** `flush` writes every dirty page once, pinned or not. The pages are then clean and stay in memory. It ends with `Pager.sync`. `close` flushes and closes the file. `abandon` closes the file without writing.
- **B7.** `fetch` checks the page number before anything else, and fails with `.BadPage` for the same pages as `read_page`. After `.BadPage` or `.PoolFull`, the pages in memory, the pins, the counters and the page count are all as they were.
- **B8.** `evictions` counts pages thrown out to make room. `writes` counts pages that the pool wrote back. The zero page written by `Pager.allocate` and the header don’t count.

### Part C: B+ tree

```rust
pub const MAX_VALUE: u64 = 55

@derive(Eq, Show)
pub struct Entry { key: u64, value: str }

@derive(Copy, Eq, Show)
pub struct Shape { keys: u64, height: u64, pages: u64 }

// You also write: pub linear struct Db

pub fn Db.create(path: str, limits: Limits, frames: u64) -> Db
    needs { std.sys.Fs } fails { DbError, std.sys.IoError }
pub fn Db.open(path: str, frames: u64) -> Db
    needs { std.sys.Fs } fails { DbError, std.sys.IoError }

pub fn Db.put(mut db: Db, key: u64, value: str) -> bool
    needs { std.sys.Fs } fails { DbError, std.sys.IoError }
pub fn Db.get(mut db: Db, key: u64) -> Option<str>
    needs { std.sys.Fs } fails { DbError, std.sys.IoError }
pub fn Db.scan(mut db: Db, first: u64, last: u64) -> Vec<Entry>
    needs { std.sys.Fs } fails { DbError, std.sys.IoError }
pub fn Db.shape(mut db: Db) -> Shape
    needs { std.sys.Fs } fails { DbError, std.sys.IoError }
pub fn Db.pool_stats(db: Db) -> PoolStats

pub fn Db.flush(mut db: Db) needs { std.sys.Fs } fails { DbError, std.sys.IoError }
pub fn Db.close(move db: Db) needs { std.sys.Fs } fails { DbError, std.sys.IoError }
pub fn Db.abandon(move db: Db) needs { std.sys.Fs }
```

`frames` is at least 4. A smaller number is a mistake in the calling code.

- **C1.** `create` makes a new file whose tree is one empty leaf, which is also the root. When it returns, the file on disk is already a complete, empty database of two pages.
- **C2.** `open` fails the way `Pager.open` does. A file whose root is 0 has no tree, and fails with `.BadHeader`.
- **C3.** `put` adds an entry, or replaces the value if the key is there. It returns true if the key is new. A value of more than 55 **bytes** fails with `.ValueTooLong` before anything changes.
- **C4.** `get` returns the value, or `.None`.
- **C5.** `scan` returns every entry with `first <= key <= last` in ascending key order. It returns an empty list if `first > last`. The largest `u64` is a normal key.
- **C6.** Splits follow these rules, so that every correct program builds a tree of the same shape:
  - Insert first. If a leaf then has more than `leaf_max` entries, it splits.
  - With *n* entries, the old page keeps the first `(n + 1) / 2`, rounded down. A new page gets the rest.
  - The lowest key of the new leaf goes to the parent. It also stays in the leaf.
  - If an inner node then has more than `inner_max` children, it splits. With *m* children, the old page keeps the first `(m + 1) / 2`, rounded down. A new page gets the rest. The key between the two groups goes to the parent and stays in neither half.
  - When the root splits, a new page becomes the root, with the two halves as its children.
  - Replacing a value never splits anything.
- **C7.** `shape` returns the number of keys, the number of levels (1 if the root is a leaf) and the page count including the header page.
- **C8.** `flush` makes the file complete up to this moment. `close` flushes and closes. `abandon` closes without writing, as if the program had been stopped. What the file holds if you changed something after the last `flush` and then abandon it is not defined.
- **C9.** Everything works with 4 frames, however high the tree is.
- **C10.** `get` asks the pool for at most one page per level. `scan` goes down the tree once and then follows the links between leaves. It stops at the first key above `last`. None of the reading functions makes a page dirty.

The default limits come from the page size. A key, a length byte and a value of up to 55 bytes make 64 bytes, so 63 entries leave 64 bytes for your own node header. An inner node with 252 children and 251 keys needs 4024 bytes.

The smaller limits are for testing. With `Limits { leaf_max: 2, inner_max: 3 }`, a thousand keys make a tree nine or ten levels high, and you can draw a ten-key tree on paper.

### Part D: Delete, checking and damage

```rust
pub fn Db.delete(mut db: Db, key: u64) -> bool
    needs { std.sys.Fs } fails { DbError, std.sys.IoError }
pub fn Db.check(mut db: Db)
    needs { std.sys.Fs } fails { DbError, std.sys.IoError }
```

- **D1.** `delete` removes the entry from its leaf and returns true. If the key isn’t there, it returns false and makes no page dirty.
- **D2.** Nothing is merged. Separators, height and page count stay the same. A leaf may become empty. It stays in the tree, scans pass over it, and later inserts fill it again.
- **D3.** `check` reads the whole tree and fails with `.BadPage` if any of these rules is broken:
  1. Every page except the header is used in the tree exactly once.
  2. All leaves are at the same depth.
  3. Keys rise strictly inside each node.
  4. Every key lies in the range that the separators above it allow.
  5. No node is over its limit, and an inner node has at least 2 children.
  6. Each leaf names the next leaf to its right, and the last one names none.
- **D4.** Never trust a page from the file. On a damaged file, `get`, `scan`, `shape`, `put` and `delete` may give a wrong answer or fail with `.BadPage`. `check` must still notice every broken rule in D3. None of these six functions ever traps or loops for ever. `put` and `delete` may make the damage worse. A page of 4096 zeros and a page of 4096 bytes of 255 are not nodes: reading one fails with `.BadPage` and that page’s number.

For the other rules in D3, `.BadPage` may name any page that takes part in the problem. Tests don’t check which.

### Part E: Command line

```rust
pub fn run(args: Vec<str>) -> u8 needs { std.sys.Fs, std.sys.Stdio }
```

`run` takes the arguments without the program name and returns the exit status. `main` passes it `std.os.args()`.

| Command | Standard output | Status |
| --- | --- | --- |
| `FILE put KEY VALUE` | `inserted` if the key is new, else `updated` | 0 |
| `FILE get KEY` | The value | 0 |
| `FILE delete KEY` | `deleted` | 0 |
| `FILE scan` | One line `KEY VALUE` for each entry, in key order | 0 |
| `FILE scan FIRST LAST` | The same, for keys from `FIRST` to `LAST` | 0 |
| `FILE stats` | Three lines: `keys N`, `height N` and `pages N` | 0 |
| `FILE check` | `ok` | 0 |
| `FILE load` | `loaded N`, where N counts the lines it stored | 0 |

- **E1.** A key is a decimal `u64`. Whether `+5` is accepted is your choice, because `std.num.parse_u64` accepts it. Any other key, an unknown command, or the wrong number of arguments prints usage help to standard error and returns 2. The help starts with the line `usage: pagedb FILE put KEY VALUE`. No file is touched.
- **E2.** If `get` or `delete` doesn’t find the key, it prints `not found` to standard error and returns 1.
- **E3.** `load` reads standard input to the end. Each line is a key, one space and the value, which may contain spaces or be empty. A line without a space is wrong. Empty lines are skipped but counted in line numbers. The last line may lack a newline. Functions such as `std.bytes.next_line` also drop a carriage return at the end of a line, and that is fine. A line that isn’t valid UTF-8 is wrong. At the first line that is wrong in any way, including a value that is too long, it prints the error from section 5 and returns 1. The lines before it are kept.
- **E4.** `put` and `load` create the file with the default limits if it doesn’t exist. The other commands never create a file. `put` checks the length of the value first, so a value that is too long creates no file.
- **E5.** Errors go to standard error with the wording in section 5, and return 1. Nothing goes to standard output. A file that `Db.open` refuses is never changed. When a command meets a damaged page later, it stops without a flush. By then, `load` may already have written some changed pages to make room in the pool, and that is allowed.

## 5. Expected outcomes

Your output should match these samples exactly. The numbers come from separate reference models written in Python.

### A session

The number in brackets is the exit status.

```text
$ ./pagedb zoo.pdb put 7 seven
inserted
[0]
$ ./pagedb zoo.pdb put 3 three
inserted
[0]
$ ./pagedb zoo.pdb put 12 'a dozen'
inserted
[0]
$ ./pagedb zoo.pdb put 3 drei
updated
[0]
$ ./pagedb zoo.pdb scan
3 drei
7 seven
12 a dozen
[0]
$ ./pagedb zoo.pdb scan 4 12
7 seven
12 a dozen
[0]
$ ./pagedb zoo.pdb delete 7
deleted
[0]
$ ./pagedb zoo.pdb get 7
not found
[1]
$ ./pagedb zoo.pdb stats
keys 2
height 1
pages 2
[0]
```

### The header page

After that session the file has 8192 bytes. It starts like this (`od -A d -t x1 -N 48 zoo.pdb`, with the spacing tidied):

```text
0000000    42 4c 4f 4f 44 50 44 42 01 00 00 00 00 10 00 00
0000016    02 00 00 00 00 00 00 00 01 00 00 00 00 00 00 00
0000032    3f 00 00 00 fc 00 00 00 00 00 00 00 00 00 00 00
```

### Error messages

| Situation | Standard error |
| --- | --- |
| The file doesn’t exist | `error: zoo.pdb: no such file` |
| `.BadMagic` | `error: zoo.pdb: not a pagedb file` |
| `.BadVersion` | `error: zoo.pdb: unsupported version 9` |
| `.BadHeader` | `error: zoo.pdb: damaged header` |
| `.Truncated` | `error: zoo.pdb: file is too short` |
| `.BadPage` | `error: zoo.pdb: damaged page 1` |
| `.ValueTooLong` in `put` | `error: value is 60 bytes, the limit is 55` |
| A bad line in `load` | `error: line 4: expected KEY VALUE` |

The file name is printed as it was typed. Choose your own wording for the remaining errors.

### Buffer pool counters

This is the reference string used in many operating systems textbooks, with 1 added to each number because page 0 is the header. Each page is fetched and unpinned at once: `8 1 2 3 1 4 1 5 3 4 1 4 3 2 3 1 2 8 1 2`.

| Frames | Hits | Misses | Evictions |
| --- | --- | --- | --- |
| 1 | 0 | 20 | 19 |
| 2 | 3 | 17 | 15 |
| 3 | 8 | 12 | 9 |
| 4 | 12 | 8 | 4 |
| 5 | 13 | 7 | 2 |
| 6 | 14 | 6 | 0 |

### Tree shapes

Each cell is height and page count. “Up” inserts 1, 2, 3 and so on to *n*. “Down” inserts the same keys from *n* to 1. “Scattered” inserts `i * 7919 % 10007` for *i* from 1 to *n*.

| `leaf_max` | `inner_max` | Keys | Up | Down | Scattered |
| --- | --- | --- | --- | --- | --- |
| 4 | 252 | 5 | 2, 4 | 2, 4 | 2, 4 |
| 4 | 252 | 100 | 2, 35 | 2, 51 | 2, 36 |
| 63 | 252 | 5000 | 2, 158 | 2, 158 | 2, 130 |
| 2 | 3 | 1000 | 9, 995 | 10, 1991 | 9, 1111 |
| 5 | 5 | 1000 | 6, 499 | 6, 499 | 5, 364 |
| 63 | 252 | 10000 | 3, 316 | 3, 316 | 3, 258 |

## 6. Acceptance criteria

A submission is accepted for full marking when every item below passes. Tick each one only after an automated test or a manual run proves it.

### Pager

- [ ] **AC1.** The header page matches the table in Part A byte for byte, in a new file and after pages are added.
- [ ] **AC2.** Pages survive closing and reopening. A new page reads as zeros. Page 0 and pages past the end are refused.
- [ ] **AC3.** The header in the file changes only at `sync` and `close`.
- [ ] **AC4.** Each kind of damaged header gives the failure in A2, and never a trap. This includes a page count so large that multiplying it by 4096 overflows.

### Buffer pool

- [ ] **AC5.** The counters match the table in section 5.
- [ ] **AC6.** A pinned page is never evicted. When all are pinned, the pool fails with `.PoolFull` and nothing changes.
- [ ] **AC7.** Changes survive eviction, closing and reopening. Dirty pages are written once, and clean pages never.
- [ ] **AC8.** On random work, page contents and all four counters match a simple slow model after every step.

### B+ tree

- [ ] **AC9.** One leaf works: `put`, replace, `get`, `scan`, the 55-byte limit, and closing and reopening.
- [ ] **AC10.** Leaf splits give the shapes in section 5, and every key is still found.
- [ ] **AC11.** Inner splits give the shapes in section 5, with a pool of only 4 frames.
- [ ] **AC12.** Random puts, gets and scans match a sorted list, with a tiny pool and with the file closed and reopened in between.
- [ ] **AC13.** `get` and `scan` stay within the page requests that C10 allows.

### Delete, checking and damage

- [ ] **AC14.** `delete` follows D1 and D2, also in random work with reopening.
- [ ] **AC15.** `check` accepts every tree you build, and notices damaged, swapped, unused and overfull pages.
- [ ] **AC16.** A tree that was flushed and then abandoned opens again whole.
- [ ] **AC17.** Copied pages, changed bytes and random bytes never cause a trap or an endless loop, in any function that D4 names.

### Command line and quality

- [ ] **AC18.** The session in section 5 works, with every command in a new process.
- [ ] **AC19.** Errors have the right wording, stream and exit status, and a file that `Db.open` refuses is never changed.
- [ ] **AC20.** `blood check` and `blood test` finish without errors, and `blood lint` shows no warnings about your own source files, except those named `unwired_export`. Those are expected, because only tests call some required functions, and they make lint exit with status 1 even when nothing else is wrong. Any other warning fails `check_cli.sh`. Lines marked `advice` and warnings about `*_tests.blood` files don’t count.
- [ ] **AC21.** `node.blood` contains no `needs` clause, and only `commands.blood` and `main.blood` mention `Stdio`.
- [ ] **AC22.** A release build made with `blood build -o ./pagedb` loads 20,000 keys, and `check`, `stats` and `scan` agree with the input.

### Required tests

The supplied test pack checks the acceptance criteria, but it doesn’t count towards the Tests marks. Write your own as well. Include at least one test of each kind:

1. **Example tests** for the pager, the pool and a small tree that you worked out on paper.
2. **Property tests** on random input. For example, a node turned into bytes and back is unchanged, and `check` passes after every random step.
3. **A comparison** of `Db` with a simple slow model, using 4 to 8 frames and reopening the file on the way. The supplied tests already do this with a sorted `Vec`, so write another model, such as an unsorted `Vec` that you search from end to end.
4. **An end-to-end run** of `run` with files in memory and captured output.
5. **Tests of your checker.** The supplied tests don’t know your node layout, so they can’t break rules 2 and 3 of D3 on their own. You can. Build a page that breaks one rule only, and show that `check` notices.

Random tests and end-to-end runs take these forms:

```rust
test "random work matches a slow model" (seed: u64) {
    let t = std.tape.fresh(seed)
    provide { std.sys.MemFs } {
        let db = Db.create("a.pdb", Limits { leaf_max: 3, inner_max: 3 }, 4)?
        defer db.abandon()
        // Use t.pick(n) for a random number below n.
    }
}

test "put, then get" {
    provide { std.sys.MemFs, std.sys.Stdio.Capture } {
        assert run(["a.pdb", "put", "5", "five"]) == 0
        assert run(["a.pdb", "get", "5"]) == 0
        assert std.sys.Stdio.Capture.stdout_text()? == "inserted\nfive\n"
    }
}
```

## 7. Marking scheme

The core assignment is worth 100 marks, and 50 is a pass. Extensions can add up to 10, with the total capped at 100.

| Component | Marks | Full marks | Pass level |
| --- | --- | --- | --- |
| Pager (Part A) | 12 | AC1 to AC4 pass | Pages survive reopening |
| Buffer pool (Part B) | 20 | AC5 to AC8 pass | Fetch, unpin and write-back work without pins held for long |
| B+ tree (Part C) | 30 | AC9 to AC13 pass | AC9 and AC10 pass |
| Delete, checking and damage (Part D) | 10 | AC14 to AC17 pass | AC14 passes |
| Command line (Part E) | 5 | AC18, AC19 and AC22 pass | `put` and `get` work across runs |
| Tests | 10 | All five kinds, and a deliberate bug makes one fail | Example tests for pager, pool and tree |
| Code quality | 5 | AC20 and AC21 pass, clear names, small functions, no needless `.clone()` | Readable, with the parts kept apart |
| Report | 8 | Specific answers with examples from your code | Every question answered |

In Part C, the single leaf is worth 9 marks, leaf splits 9 and inner splits 12. Parts A and B plus a tree without inner splits are therefore worth 50, which is a pass.

### Deductions

- **Doesn’t compile with the pinned version:** maximum 40 marks overall.
- **Traps on a damaged file or on typed input:** 5 marks for each distinct cause, up to 15.
- **Output wording differs from Part E or section 5:** 1 mark for each message, up to 5.

## 8. Milestones and submission

Work in this order and commit after each milestone. Each one leaves you with a program that runs. Until milestone 8, that program is the hello program, and the tests show your progress.

1. **Setup:** the project builds, tests and runs. If your work isn’t in Git yet, run `git init` before your first commit.
2. **Pager:** Part A. Write `create` first and look at the file with `od`. To get a file on disk, write a short test with `provide { std.sys.Host }` that creates `look.pdb`, and run it once. Then delete the test and the file.
3. **Buffer pool:** Part B. Get hits, misses and `unpin` working, then eviction, then dirty pages.
4. **One leaf:** design your leaf layout, then write all of Part C except `pool_stats` for a tree that is a single leaf. If a leaf is full, let `put` fail with `.BadPage` for now.
5. **Leaf splits:** add inner nodes and the first new root. If an inner node is full, let `put` fail with `.BadPage` for now.
6. **Inner splits:** splits all the way up, a new root at any height, and `pool_stats`.
7. **Delete, checking and damage:** Part D. Write `check` early here, because it finds your other bugs.
8. **Finish:** Part E, your own tests, lint, release build and report. `run` replaces `greet`, so delete `greet` and its test.

### When to add each supplied test file

Copy a file from `supplied-tests/` into `pagedb/` only once the code it needs exists. If a test file names something that doesn’t exist yet, `blood test` fails and may run no tests at all. Give your own test files other names, such as `my_tests.blood`, because copying a supplied file replaces one with the same name. Names that start with `t_` are taken by the supplied tests. Keep to this order, because later files use helpers from earlier ones.

| Milestone | Add | Needs | Helpers from |
| --- | --- | --- | --- |
| 2 | `pager_tests.blood` | All of Part A | None |
| 3 | `pool_tests.blood` | All of Part B | `pager_tests` |
| 4 | `leaf_tests.blood` | Part C except `pool_stats`, with one leaf | `pager_tests` |
| 5 | `split_tests.blood` | Leaf splits | `leaf_tests` |
| 6 | `tree_tests.blood` | Inner splits and `pool_stats` | `leaf_tests`, `split_tests` |
| 7 | `delete_tests.blood` | `delete` and `check` | All the files above |
| 7 | `damage_tests.blood` | D4 | `delete_tests` and the files above |
| 8 | `cli_tests.blood` | `run` | `pager_tests` |
| 8 | `check_cli.sh` | A finished program | None |

Run the last one from inside the project folder with `sh check_cli.sh`.

### What to submit

- [ ] A Git repository with your source, tests and `package.blood`
- [ ] A `README.md` that says how to build, run and test the program
- [ ] A drawing or table of your leaf and inner node layout, with the offset and size of each field
- [ ] A `REPORT.md` of 600 to 900 words
- [ ] A pasted transcript of a session that loads at least 1,000 lines, then runs `stats`, `check` and a `scan` of ten keys

### Report questions

1. Why does `Db.get` take `mut db`, although it changes no entry? What does the compiler say if you make it a read parameter?
2. Describe one error about a linear value (`linear_not_consumed` or `use_after_move`) that you met. Which bug would the same code have had in C++ or TypeScript?
3. How many pages does your `put` keep pinned at the same time? What would happen in a tree ten levels high with 4 frames if it kept the whole path pinned?
4. Insert 10,000 scattered keys with the default limits, then `get` each key once in the same order. Give the hit rate of the gets with 4, 16, 64 and 256 frames. Explain where it jumps.
5. The program stops after the pool has written the right half of a split, but not the parent. What does the file look like when it is opened again? What would a write-ahead log have to contain to repair it?
6. A leaf split copies a key up, and an inner split moves it. What would go wrong if both copied, or if both moved?

### Hints

- **Header:** `create` and `sync` write the same page. Use one function for both.
- **Bytes:** `Bytes` has `put_u64_le`, `copy_from_str`, `resize` and `zeroed`. `std.bytes.load_u64_le` reads a number out of a slice. `std.slice.copy_bytes` copies a whole page into the view that `bytes_mut` returns.
- **Views:** you can’t assign to the result of a call. Write `let page = pool.bytes_mut(pin)`, then `page[0] = 1`.
- **Numbers from a file:** `count * 4096` can overflow, and overflow is a trap. Divide the file size instead.
- **Closing after an error:** `defer p.abandon()` at the top of `close`, then try the work that may fail.
- **One pin at a time:** the simplest tree copies a node out of its page into a struct, unpins, changes the struct, and writes it back. Start with that. A `defer` keeps the pin until its function returns, so don’t use one around a recursive call.
- **Splits:** let the recursive insert return an `Option` that holds the new key and page. Each level deals with what the level below returned.
- **Order of links:** the new leaf takes over the old leaf’s “next” link, and the old leaf points to the new one.
- **The largest key:** `last + 1` is a trap when `last` is the largest `u64`. Compare with `<=` instead.
- **Damaged files:** in a sound file, a walk along the leaves can’t visit more pages than the file has, and a walk down the tree can’t pass more than 64 levels, because every inner node has at least 2 children. Give each loop and each recursive function its limit. The page count is too large a limit for a recursive function: in a big file it runs out of stack first, and that is a trap.
- **Vec:** `insert` and `remove` can fail with `NotFound` if the index is wrong. If you know that it’s right, `xs.insert(at, x) ?? ()` says so.
- **Debugging:** use the smallest limits, insert keys one by one, and call `check` after each. The first failure tells you which split is wrong.

### Extensions (up to 10 marks)

Some extensions change the page counts or the file format that the supplied tests check. Keep those on their own branch, so that your main branch still passes.

| Extension | Marks |
| --- | --- |
| Write-ahead log: a crash at any moment loses at most the changes since the last `flush`. Test it on a simulated disk, as shown below | 5 |
| Merge or refill nodes that are less than half full after `delete`, and reuse freed pages | 4 |
| Values of any length, with slotted pages or overflow pages | 4 |
| A checksum in every page, checked on each read. Raise the format version | 2 |
| Replace LRU with a clock sweep, and compare the hit rates on three access patterns | 2 |

`std` has a disk that forgets what was not synced when it “crashes”. The seed decides which writes are lost. It also forgets new files if their folder was never synced, so sync the folder once after `create`. A crash test takes this form:

```rust
test "flushed entries survive a crash" (seed: u64) {
    provide { std.sim.SimDisk(), std.sys.SimFs } {
        let db = Db.create("a.pdb", Limits {}, 8)?
        {
            defer db.abandon()
            std.sys.Fs.sync_dir_os(std.path.OsPath.from_str("."))?
            let _ = db.put(1, "one")?
            db.flush()?
        }
        std.sim.Disk.crash(seed)
        let again = Db.open("a.pdb", 8)?
        defer again.abandon()
        assert again.get(1)? == .Some("one")
    }
}
```

## References

- [SQLite: database file format](https://www.sqlite.org/fileformat2.html)
- [SQLite: atomic commit](https://www.sqlite.org/atomiccommit.html) and [write-ahead logging](https://www.sqlite.org/wal.html)
- [PostgreSQL: B-tree indexes](https://www.postgresql.org/docs/current/btree.html)
- [PostgreSQL: database page layout](https://www.postgresql.org/docs/current/storage-page-layout.html)
- [PostgreSQL source: buffer manager README](https://github.com/postgres/postgres/blob/master/src/backend/storage/buffer/README)
- [RocksDB overview](https://github.com/facebook/rocksdb/wiki/RocksDB-Overview)
- [Crotty, Leis and Pavlo: Are You Sure You Want to Use MMAP in Your Database Management System? (2022)](https://www.cidrdb.org/cidr2022/papers/p13-crotty.pdf)
- [BusTub, a teaching database with a similar design in C++](https://github.com/cmu-db/bustub)
- [Blood language guide](https://github.com/anomalyco/blood/blob/HEAD/docs/guide/language.md)
- [Blood ownership guide](https://github.com/anomalyco/blood/blob/HEAD/docs/guide/ownership.md)
- [Blood effects and errors guide](https://github.com/anomalyco/blood/blob/HEAD/docs/guide/effects.md)
- [Blood bytes guide](https://github.com/anomalyco/blood/blob/HEAD/docs/guide/bytes.md)
- [Blood testing guide](https://github.com/anomalyco/blood/blob/HEAD/docs/guide/testing.md)
- [Common traps](https://github.com/anomalyco/blood/blob/HEAD/docs/guide/traps.md)
- [Blood 0.0.21 release notes](https://github.com/anomalyco/blood/blob/HEAD/releases/v0.0.21.md)
