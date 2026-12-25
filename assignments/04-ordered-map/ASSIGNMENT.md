# Assignment: Ordered map on a red-black tree

Build a generic ordered map that stays fast whatever order its keys arrive in, a checker that proves it obeys its rules, a small command shell around it, and a benchmark against a simpler rival. It is an individual assignment worth 100 marks.

**Difficulty:** Medium-hard. Part F, deletion, is the hard part. You can skip it and still pass.

## 1. Overview

You will write the map from an empty project, using only Blood and its standard library. No starter code is given beyond what `blood new` creates.

An ordered map stores entries, each with a key and a value, and can answer questions about order. A hash map can tell you the value for key 25. An ordered map can also tell you the largest key that is not above 25, or list every entry from 10 up to 30.

### Is this useful today?

The structure is used every day. Writing your own is rare.

**Where red-black trees are used now.** `std::map` in the two main open C++ libraries is a red-black tree: see the comments in [GCC’s libstdc++](https://github.com/gcc-mirror/gcc/blob/master/libstdc%2B%2B-v3/include/bits/stl_tree.h) and [LLVM’s libc++](https://github.com/llvm/llvm-project/blob/main/libcxx/include/__tree). So is [Java’s `TreeMap`](https://docs.oracle.com/en/java/javase/21/docs/api/java.base/java/util/TreeMap.html). The Linux kernel has [its own version](https://docs.kernel.org/core-api/rbtree.html), used by the [fair scheduler](https://github.com/torvalds/linux/blob/master/kernel/sched/fair.c) to choose the next task and by [epoll](https://github.com/torvalds/linux/blob/master/fs/eventpoll.c) to find watched files.

**Where they have lost.** In memory, B-trees usually win. A binary tree puts one key in each node, so each comparison may fetch a new piece of memory. A B-tree puts many keys side by side in one node, which suits the processor’s cache. The [Rust `BTreeMap` documentation](https://doc.rust-lang.org/std/collections/struct.BTreeMap.html) explains this choice well. Linux used to track each process’s memory areas with red-black trees, and now uses the [maple tree](https://docs.kernel.org/core-api/maple_tree.html), which is a B-tree. Databases such as [SQLite](https://www.sqlite.org/fileformat2.html#b_tree_pages) and [PostgreSQL](https://www.postgresql.org/docs/current/btree.html) keep their indexes in B-trees, because one node fills one disk page. Blood’s own `std.BTreeMap` is a B-tree too.

**When you would not write this.** Almost always. Use `std.BTreeMap` when you need order and `Map` when you don’t. If you fill a collection once and then only read it, a sorted `Vec` is hard to beat. Your own benchmark will test that claim.

**What it teaches.** The lasting value is in the method: state the rules a structure must obey, repair them after every change, and test the checker before you trust it. It also teaches Blood’s ownership rules on a structure that points at itself. Compilers meet the same problem in syntax trees, and often solve it as you will, by keeping nodes in one list and linking them by number. The traversals carry over directly. Post-order is how a compiler evaluates an expression tree, because operands come before the operator. Level order is breadth-first search.

### Learning outcomes

By the end you should be able to:

1. Store a linked structure in Blood without fighting the ownership rules, and explain the design.
2. Write generic functions with the bounds they need, such as `K: Ord`.
3. Choose between returning a view, a clone and a moved value.
4. State the rules of a data structure as code, and prove that the checker itself works.
5. Implement rotations and rebalancing from a written description.
6. Test against a simple slow model with random input.
7. Measure two designs fairly and explain the result.

### Assumed knowledge

You know loops, recursion, big-O notation and what a binary search tree is. You have written some Blood: structs, enums, `match`, `Vec`, `Option`, and `mut` parameters. You don’t need to have seen a red-black tree before. Section 3 explains everything you need.

### Constraints

- Use only `std` for the 100 core marks. No extra packages.
- Don’t use `std.Unsafe` or C code.
- Don’t let `std` do the work. `tree.blood`, `rules.blood` and `sorted_vec.blood` may not use `std.BTreeMap`, `std.OrderedMap`, `std.SecureMap`, `Map`, `Set`, `std.BinaryHeap`, or any sorting or binary search function. Test files may use them, and `bench.blood` may use `std.BTreeMap` as an extra rival.
- Write the tree yourself. You may use documentation, and AI tools for explanations and review. Record any AI help in your report.

`std.OrderedMap` is not what its name suggests: it remembers the order you inserted entries, not the order of the keys.

## 2. Setup

Blood is already installed, and the project already exists in `ordmap/`, pinned to 0.0.21. Work from inside that folder.

```sh
cd ordmap
blood check
blood test
blood run
```

Setup is complete when `blood test` passes and `blood run` prints `hello from ordmap`.

### Useful commands

| Command | Use |
| --- | --- |
| `blood check` | Check types and ownership without building |
| `blood test -k "AC9"` | Run only tests whose name contains “AC9” |
| `blood test --slowest 5` | Show the slowest of the tests that ran this time. Tests with a saved result are left out |
| `blood build -o ./ordmap` | Build a release program, for example to run `./ordmap < session.txt` |
| `blood bench` | Run the benchmarks |
| `blood show std.Vec.swap_remove` | Read one standard function |
| `blood map --sig 'std.Vec.*'` | List every `Vec` function with its signature |
| `blood guide ownership` | Read an offline reference card |

## 3. Background

### Search trees

A binary search tree keeps smaller keys on the left of each node and larger keys on the right. To insert, walk down from the root and hang the new key in the first empty place you reach. Inserting `50 30 40 70 20 60 35 80 65 45` in that order gives this tree:

```text
             50
         /        \
       30          70
      /  \        /  \
    20    40    60    80
         /  \     \
       35    45    65
```

A traversal visits every node once. The four orders differ in when a node is visited compared with its children.

| Order | Visits | Result for this tree |
| --- | --- | --- |
| Pre-order | Node, left side, right side | 50 30 20 40 35 45 70 60 65 80 |
| In-order | Left side, node, right side | 20 30 35 40 45 50 60 65 70 80 |
| Post-order | Left side, right side, node | 20 35 45 40 30 65 60 80 70 50 |
| Level order | Top to bottom, left to right in each level | 50 30 70 20 40 60 80 35 45 65 |

The weakness is the shape. Insert 1,000 keys that are already sorted and every node hangs to the right of the last. The tree is then a linked list of height 1,000.

### The red-black rules

A red-black tree is a search tree whose nodes each have a colour. Four rules keep it from getting too tall:

1. Keys are in search-tree order, and no key appears twice.
2. The root is black.
3. A red node has no red child.
4. From the root, every path down to an empty place passes the same number of black nodes.

That number is the **black height**. Count the root, and don’t count the empty place. An empty tree has black height 0. An empty place counts as black when a rule or a case below asks for its colour.

The rules limit the height. By rule 4 the shortest path is at least as long as the black height. By rule 3 the longest path is at most twice as long. It follows that a legal tree of n nodes has a height of at most 2 × log2(n + 1). In whole numbers, that is 2^height ≤ (n + 1)². For 1,000 keys the limit is 19.

### Rotations

A rotation changes the shape without changing the order of the keys. In both pictures below, the order from left to right is A c B p C.

```text
        p                              c
       / \       rotate p right       / \
      c   C     ---------------->    A   p
     / \                                / \
    A   B       <----------------      B   C
                 rotate c left
```

Rotating a node to the right moves it down to the right, and its left child takes its place. Three links change:

- The link from above, which pointed at `p`, now points at `c`. If `p` was the root, `c` is the new root.
- `B`, the subtree in the middle, changes parent. It may be empty.
- `p` becomes a child of `c`.

If your nodes store their parent, each of these three links has a partner that must change too.

### Insertion

In the diagrams, `b` is black, `r` is red, `x` is the node in question, `p` is its parent, `g` is its grandparent and `u` is its uncle, the other child of `g`.

First insert the key as in a plain tree, and colour the new node red. That can’t break rule 4. It can break rule 2 or rule 3. Call the new node `x` and repeat this while its parent is red. The parent can’t then be the root, so there is a black grandparent.

**Case 1: the uncle is red.** It doesn’t matter which side `x` is on. Colour the parent and the uncle black and the grandparent red. The grandparent may now have a red parent, so carry on with `x` as the grandparent.

```text
        gb                gr   <- the new x
       /  \              /  \
     pr    ur    -->   pb    ub
     /                 /
   xr                xr
```

**Case 2: the uncle is black or empty, and `x` is on the inside.** Here `x` and `p` are children on different sides. Rotate `p` so that `x` moves up. The two red nodes are now in a straight line, which is case 3 with `x` and `p` in swapped roles.

```text
     gb                gb
    /  \              /  \
  pr    ub   -->    xr    ub
    \               /
     xr           pr
```

**Case 3: the uncle is black or empty, and `x` is on the outside.** Colour the parent black and the grandparent red, then rotate the grandparent towards the uncle. The work is finished.

```text
        gb                pb
       /  \              /  \
     pr    ub    -->   xr    gr
     /                         \
   xr                           ub
```

At the end, colour the root black. Every case has a mirror image, with left and right exchanged.

**A worked example.** Insert 10, 20, 30, 40, 35 into an empty tree:

```text
10, 20, 30             40                    35
case 3                 case 1, then          case 2, then case 3
                       the root goes black

    20b                    20b                   20b
   /   \                  /   \                 /   \
 10r   30r              10b   30b             10b   35b
                                \                  /   \
                                40r              30r   40r
```

### Deletion

You need this section only for Part F.

**Step 1: make the node easy to remove.** If the node has two children, exchange its entry with the next one in key order, which is the smallest key in its right side. Entries move, but colours stay with the places. The key to delete is now in a place with at most one child.

**Step 2: remove the node** and put its child, which may be empty, in its place. Then look at colours:

- The removed node was red. Nothing is broken, and you are finished.
- The removed node was black and its child is red. Colour the child black, and you are finished.
- The removed node was black and had no child. Every path through that place now passes one black node too few. Call the place `x` and say that it is **short**. If it is the root, the tree is empty and you are finished. Otherwise go to step 3.

**Step 3: repair the short place.** Remember which side of its parent `p` the short place is on, because `x` may be empty and an empty place can’t tell you. Let `s` be the sibling, the other child of `p`. It is never empty, because its side has more black nodes than the side of `x`. Of the children of `s`, the **near** one, `n`, is on the same side as `x`, and the **far** one, `f`, is on the other side. In the diagrams `x` is on the left, and `?` means either colour.

**Case 1: the sibling is red.** Colour the sibling black and the parent red, and rotate the parent towards `x`. Now `x` has a black sibling, the old near child. `x` is still short, so go on to cases 2 to 4 with the new sibling.

```text
      pb                  sb
     /  \                /  \
    x    sr     -->    pr    fb
        /  \          /  \
      nb    fb       x    nb   <- the new sibling
```

**Case 2: the sibling and both its children are black.** Colour the sibling red. Both sides of `p` are now equally short. If `p` is red, colour it black and you are finished. If `p` is black, the whole subtree at `p` is short. Finish if `p` is the root. Otherwise repeat step 3 with `x` as `p`.

```text
      p?                  p?   <- short, unless p was red
     /  \                /  \
    x    sb     -->     x    sr
        /  \                /  \
      nb    fb            nb    fb
```

**Case 3: the sibling is black, the far child is black and the near child is red.** Colour the near child black and the sibling red, and rotate the sibling away from `x`. The near child is the new sibling, and its far child is red. Go on to case 4.

```text
      p?                  p?
     /  \                /  \
    x    sb     -->     x    nb   <- the new sibling
        /  \                   \
      nr    fb                  sr
                                  \
                                   fb
```

**Case 4: the sibling is black and the far child is red.** Give the sibling the parent’s colour. Colour the parent black and the far child black, and rotate the parent towards `x`. `x` is no longer short, and you are finished.

```text
      p?                  s?   <- the colour p had
     /  \                /  \
    x    sb     -->    pb    fb
        /  \          /  \
      n?    fr       x    n?
```

**A worked example.** In the first tree, deleting 10 exchanges it with 15, whose place is a red leaf, so nothing more is needed. Deleting 20 then exchanges it with 25, whose place is a black leaf. The left side of 30 is short, its sibling is 40, the near child 35 is red and the far child is empty. That is case 3, then case 4.

```text
          20b                       20b                        25b
       /       \                 /       \                  /       \
    10b         30r           15b         30r            15b         35r
   /   \       /   \         /           /   \          /           /   \
 5r    15r   25b   40b     5r          25b   40b      5r          30b   40b
                   /                         /
                 35r                       35r

      the start                after deleting 10           after deleting 20
```

Your tree may look different after the same steps and still be right. The tests check the rules, not one exact shape.

### Storing the nodes

In C++ you would use pointers, and in TypeScript object references. A Blood value has one owner, so two nodes can’t both own a third, and a child can’t own its parent.

Keep all nodes in one `Vec`, and let each link be the index of another node. A number can be copied freely, so parent links are no problem. The cost is that the compiler no longer checks your links: a wrong index is your bug to find.

There is a second reason for this design. In 0.0.21, a **generic** type that contains itself passes `blood check`, but `blood test` then refuses to build it, with the message `generic_in_concrete`. That rules out a `Node<K, V>` that holds an `Option<Box<Node<K, V>>>`. A node that holds only numbers doesn’t contain itself.

## 4. Specification

The program has six parts. The function names and signatures below are the contract your tests rely on, so keep them. You may add your own helpers.

These signatures compile with Blood 0.0.21. The bounds, such as `V: Storable`, are the ones that most designs need. You may write fewer or more, because the tests only use ordinary key and value types.

### Project layout

| File | Holds | May use `Stdio` |
| --- | --- | --- |
| `tree.blood` | `TreeMap`: Parts A, C, F and the insertion in Part B | No |
| `rules.blood` | Colours, shapes and the rule checker in Part B | No |
| `sorted_vec.blood` | The rival in Part E | No |
| `shell.blood` | The commands and the input loop in Part D | Only in `run_shell` |
| `bench.blood` | The benchmarks in Part E | No |
| `main.blood` | `main` | Yes |
| `*_tests.blood` | Tests | Captured only |

Every file starts with `namespace ordmap`. Files in the same namespace can use each other’s items without imports.

### Part A: Plain search tree and traversals

```rust
pub struct TreeMap<K, V> { ... }     // private fields, your design

@derive(Copy, Eq, Show)
pub enum Order { Pre, In, Post, Level }

pub fn TreeMap.new<K, V>() -> TreeMap<K, V>
pub fn TreeMap.len<K, V>(t: TreeMap<K, V>) -> u64
pub fn TreeMap.insert_unbalanced<K: Ord, V: Storable>(mut t: TreeMap<K, V>, move key: K, move value: V) -> Option<V>
pub fn TreeMap.get_view<K: Ord, V>(t: TreeMap<K, V>, key: K) -> Option<view V>
pub fn TreeMap.get<K: Ord, V: Clone>(t: TreeMap<K, V>, key: K) -> V fails { NotFound }
pub fn TreeMap.keys<K: Clone, V>(t: TreeMap<K, V>, order: Order) -> Vec<K>
```

- **A1.** `TreeMap.new` returns an empty map. `len` returns the number of entries. Mark every field `priv`.
- **A2.** `insert_unbalanced` is plain search-tree insertion, as in section 3. It never moves a node that is already there. For a new key it returns `.None`. If the key is already present, it replaces the value, returns the old value, and changes nothing else.
- **A3.** Compare keys only through `Ord`. Any key type that has it must work, including your own.
- **A4.** `get_view` lends the stored value without copying it, or returns `.None`.
- **A5.** `get` returns a clone of the value, or fails with `NotFound`, which `std` already defines.
- **A6.** `keys` returns every key in the order asked for. `.In` must use a loop and a stack that you keep yourself, not recursion. `.Level` needs a queue. The other two may use recursion. No test can see the difference, so a marker reads the code.

`insert_unbalanced` stays in the finished program. Its trees have one fixed shape, so the traversals can be tested exactly, and it shows what goes wrong without balancing. Don’t mix it with `insert` or `remove` on the same map. What happens then is not specified.

### Part B: Red-black insertion and its checker

```rust
@derive(Copy, Eq, Show)
pub enum Colour { Red, Black }

pub enum Shape {
    Empty,
    Node { key: i64, colour: Colour, left: Shape, right: Shape },
}

@derive(Copy, Eq, Show)
pub enum RuleError { KeyOrder, RedRoot, RedRed, BlackHeight }

pub fn Shape.height(s: Shape) -> u64
pub fn check_rules(s: Shape) -> u64 fails { RuleError }
pub fn TreeMap.shape<V>(t: TreeMap<i64, V>) -> Shape
pub fn TreeMap.insert<K: Ord, V: Storable>(mut t: TreeMap<K, V>, move key: K, move value: V) -> Option<V>
```

A `Shape` is a picture of a tree. It lets a test look at colours and links without knowing how you store them. It also lets a test build a broken tree by hand and give it to your checker. It works for `i64` keys only, because a generic `Shape<K>` would contain itself.

- **B1.** `TreeMap.shape` returns the real keys, colours and links of the map. An empty place is `.Empty`.
- **B2.** `Shape.height` counts levels of nodes: 0 for `.Empty`, 1 for a single node.
- **B3.** `check_rules` returns the black height of a legal tree, or fails with the rule that is broken.

| Error | Broken rule |
| --- | --- |
| `.KeyOrder` | Some key is not larger than everything on its left and smaller than everything on its right |
| `.RedRoot` | The root is red |
| `.RedRed` | A red node has a red child |
| `.BlackHeight` | Two paths from the root to an empty place pass different numbers of black nodes |

- **B4.** If a tree breaks several rules, `check_rules` reports the one that comes first in the table.
- **B5.** After every `insert`, the tree obeys all four rules.
- **B6.** `insert` returns the same values as `insert_unbalanced`, and a repeated key replaces the value in the same way.
- **B7.** `get`, `get_view` and `insert` visit one path from the root, not the whole tree. Rebalancing may walk back up that path.

### Part C: Ordered queries

```rust
pub fn TreeMap.first<K: Clone, V: Clone>(t: TreeMap<K, V>) -> Option<(K, V)>
pub fn TreeMap.last<K: Clone, V: Clone>(t: TreeMap<K, V>) -> Option<(K, V)>
pub fn TreeMap.floor<K: Ord + Clone, V: Clone>(t: TreeMap<K, V>, key: K) -> Option<(K, V)>
pub fn TreeMap.ceiling<K: Ord + Clone, V: Clone>(t: TreeMap<K, V>, key: K) -> Option<(K, V)>
pub fn TreeMap.range<K: Ord + Clone, V: Clone>(t: TreeMap<K, V>, lo: K, hi: K) -> Vec<(K, V)>
```

- **C1.** `first` and `last` return the entries with the smallest and largest keys, or `.None` for an empty map.
- **C2.** `floor` returns the entry with the largest key that is less than or equal to `key`. `ceiling` returns the entry with the smallest key that is greater than or equal to `key`. Each returns `.None` if there is no such entry.
- **C3.** `range` returns the entries with `lo <= key` and `key < hi`, in ascending order. It returns an empty list if `lo` is equal to or above `hi`.
- **C4.** The first four visit one path from the root. `range` skips every subtree that can’t hold an answer.

### Part D: Command shell

```rust
@derive(Copy, Eq, Show)
pub enum CommandError { Unknown, WrongWords, BadKey }

pub fn execute(mut t: TreeMap<i64, str>, line: str) -> str fails { CommandError }

pub fn run_shell() -> u64
    needs { std.sys.Stdio }
    fails { std.sys.IoError, std.Malformed, std.io.TooLong }
```

- **D1.** `execute` runs one line on the map and returns the answer, without a newline at the end. Commands are in lower case.

| Command | Answer | If there is nothing to show |
| --- | --- | --- |
| `set KEY VALUE` | `added KEY`, or `changed KEY` if it was present | |
| `get KEY` | `KEY VALUE` | `none` |
| `first`, `last` | `KEY VALUE` | `none` |
| `floor KEY`, `ceiling KEY` | `KEY VALUE` | `none` |
| `range LO HI` | `KEY VALUE` for each entry, with a newline between entries | `none` |
| `len` | The number of entries | |
| `check` | `ok` if the tree obeys the four rules, otherwise `broken` | |
| `del KEY` (Part F) | `removed KEY` | `none` |

- **D2.** One or more spaces separate the words. Ignore spaces, tabs and line endings at both ends of the line. A value is a single word. A key is anything that `std.num.parse_i64` accepts, and is printed as a plain number. A blank line returns an empty string.
- **D3.** A line that can’t be run fails, and leaves the map unchanged. Check in this order: an unknown command is `.Unknown`, too many or too few words is `.WrongWords`, and a key that isn’t an `i64` is `.BadKey`. Until you reach Part F, `del` is an unknown command.
- **D4.** `run_shell` starts with an empty map and reads lines until the end of input. It prints each answer and a newline, and prints nothing for a blank line. For a refused line it prints the message from section 5 to standard output and goes on. It returns the number of refused lines. If reading itself fails, because the input isn’t valid UTF-8 or a line is longer than `StdinLineReader` allows, `run_shell` passes the error on and the program ends. That isn’t a trap and costs no marks.
- **D5.** `main` runs the shell. The exit status is 0 if no line was refused, and 1 otherwise.

### Part E: Rival and benchmark

```rust
pub struct SortedVec<K, V> { priv items: Vec<(K, V)> }

pub fn SortedVec.new<K, V>() -> SortedVec<K, V>
pub fn SortedVec.insert<K: Ord, V: Storable>(mut s: SortedVec<K, V>, move key: K, move value: V) -> Option<V>
pub fn SortedVec.get<K: Ord, V: Clone>(s: SortedVec<K, V>, key: K) -> V fails { NotFound }
pub fn SortedVec.entries<K: Clone, V: Clone>(s: SortedVec<K, V>) -> Vec<(K, V)>
```

- **E1.** `SortedVec` is a `Vec` of pairs kept in key order. `insert` and `get` find the place with a binary search that you write yourself. They return the same values as the functions of `TreeMap`. `entries` returns a clone of the pairs in ascending order.
- **E2.** `bench.blood` holds twelve public functions, one for each mix of map, job and size: `bench_tree_insert_100`, `bench_tree_get_100`, `bench_vec_insert_100`, `bench_vec_get_100`, and the same four names ending in `_1000` and `_10000`.
- **E3.** For size n, insert the keys `i * 7919 % n` for i from 0 to n - 1. That gives every key from 0 to n - 1 once, in a scattered order. An `insert` benchmark builds a whole map of n entries in each step. A `get` benchmark builds the map once, before its loop, and looks up every key once in each step, in the same scattered order.

`blood bench` finds the functions by name. Each takes a `Bencher` and returns a `u64`, and code before the loop isn’t timed. This one only adds numbers:

```rust
pub fn bench_sum(mut b: std.perf.Bencher) -> u64 {
    let total = 0u64
    while b.step() { total = total.wrapping_add(1) }
    total
}
```

Build the returned number from your results, so that the optimiser can’t remove the work.

### Part F: Deletion

```rust
pub fn TreeMap.remove<K: Ord, V>(mut t: TreeMap<K, V>, key: K) -> Option<V>
```

- **F1.** `remove` takes the entry out and returns its value. If the key is absent, it returns `.None` and changes nothing.
- **F2.** After every `remove`, the tree obeys all four rules. The cost is as in B7.
- **F3.** Every other function keeps working after removals, for all key and value types.
- **F4.** Storage is reused. A map that never holds more than 100 entries must not grow for ever, however many entries come and go. No test can see this, so a marker reads the code.
- **F5.** Add the `del` command to the shell.

## 5. Expected outcomes

Your output should match these samples exactly, including the message wording. The expected results come from a separate reference program written in Python.

### A session

These lines on standard input:

```text
set 20 twenty
set 10 ten
set 30 thirty
set 20 TWENTY
get 20
get 25
floor 25
ceiling 25
range 10 30
range 30 10
first
len
check
```

give this output, and exit status 0:

```text
added 20
added 10
added 30
changed 20
20 TWENTY
none
20 TWENTY
30 thirty
10 ten
20 TWENTY
none
10 ten
3
ok
```

### Messages for refused lines

| Situation | Output |
| --- | --- |
| The first word isn’t a command | `error: unknown command` |
| Too many or too few words | `error: wrong number of words` |
| A key isn’t an `i64` number | `error: bad key` |

For example, `jump 5`, `set 5` and `set five 5` give the three messages in that order.

### Queries

For a map with the keys 10, 20, 30, 40 and 50:

| Key asked for | 5 | 10 | 15 | 25 | 50 | 55 |
| --- | --- | --- | --- | --- | --- | --- |
| `floor` | none | 10 | 10 | 20 | 50 | 50 |
| `ceiling` | 10 | 10 | 20 | 30 | 50 | none |

| Range | 10 to 30 | 11 to 30 | 10 to 31 | 30 to 30 | 40 to 20 |
| --- | --- | --- | --- | --- | --- |
| Keys | 10, 20 | 20 | 10, 20, 30 | none | none |

## 6. Acceptance criteria

A submission is accepted for full marking when every item below passes. If you skip Part F, leave out AC21 to AC24 and the part of AC12 about removals. Tick each one only after an automated test or a manual run proves it.

### Plain tree and traversals

- [ ] **AC1.** `insert_unbalanced` stores new keys, and `get` finds exactly those keys.
- [ ] **AC2.** A repeated key replaces the value, returns the old one and leaves `len` alone.
- [ ] **AC3.** The four orders of the tree in section 3 match the table there.
- [ ] **AC4.** Sorted input of 2,000 keys, rising or falling, gives the traversals of a chain.
- [ ] **AC5.** After 2,000 random insertions, all four orders match the Python program.

### Checker and balanced insertion

- [ ] **AC6.** `check_rules` accepts legal trees and names the broken rule in trees broken by hand. For each legal colouring of four nodes, it accepts exactly one of the 256 ways to fill in the keys 1 to 4.
- [ ] **AC7.** Run on every possible coloured tree with keys in the right order, `check_rules` gives these counts:

| Nodes | Trees | Legal | `RedRoot` | `RedRed` | `BlackHeight` |
| --- | --- | --- | --- | --- | --- |
| 1 | 2 | 1 | 1 | 0 | 0 |
| 2 | 8 | 2 | 4 | 0 | 2 |
| 3 | 40 | 2 | 20 | 4 | 14 |
| 4 | 224 | 4 | 112 | 38 | 70 |
| 5 | 1,344 | 8 | 672 | 308 | 356 |
| 6 | 8,448 | 16 | 4,224 | 2,348 | 1,860 |
| 7 | 54,912 | 33 | 27,456 | 17,463 | 9,960 |

- [ ] **AC8.** `shape` shows the real keys and links of a tree made with `insert_unbalanced`.
- [ ] **AC9.** Every order of inserting 1 to 7 keys gives a legal tree.
- [ ] **AC10.** 300 sorted insertions keep the tree legal at every step. With 1,000 sorted keys the height is 1,000 from `insert_unbalanced`, and at most 19 from `insert`.
- [ ] **AC11.** Random insertions match a slow model after every step, and 20,000 of them match the Python program.
- [ ] **AC12.** With 65,536 keys, lookups, insertions, queries and removals each use at most 20,000 steps on average.

The legal counts in AC7 are a known sequence, [A001137 in the On-Line Encyclopedia of Integer Sequences](https://oeis.org/A001137). This is how you know that the checker works before you use it to judge your tree.

AC12 uses Blood’s step counter, `@budget(max_steps: ...)`. The reference solution needs about 600 steps for a lookup and about 4,400 for a range of ten entries. A simple loop over every node needs almost 2 million. If you break the limit, the test stops with `step_budget_exceeded`.

### Ordered queries

- [ ] **AC13.** `first`, `last`, `floor` and `ceiling` match section 5.
- [ ] **AC14.** `range` matches section 5, including empty and backwards ranges.
- [ ] **AC15.** On random maps, every query matches a slow model for every pair of bounds.

### Shell

- [ ] **AC16.** The session in section 5 gives exactly the output shown.
- [ ] **AC17.** Each kind of bad line fails with the right error and changes nothing.
- [ ] **AC18.** The shell goes on after a refused line, prints nothing for a blank line, and accepts a last line without a newline.

### Rival and benchmark

- [ ] **AC19.** `SortedVec` and `TreeMap` always agree on random input.
- [ ] **AC20.** `blood bench` runs all twelve benchmarks.

### Deletion

- [ ] **AC21.** `remove` returns the value and forgets the key, down to an empty map that can be filled again.
- [ ] **AC22.** The tree is legal after every removal, for every order of inserting and removing 1 to 5 keys, and for each single key removed from trees of 1 to 40 keys.
- [ ] **AC23.** Random insertions and removals match a slow model after every step, and 20,000 of them match the Python program.
- [ ] **AC24.** `del` works in the shell.

### Quality

- [ ] **AC25.** `blood check` and `blood test` finish without errors, and `blood lint` shows no warnings about your own source files, except those named `unwired_export`. Those are expected, because only tests call some required functions, and they make lint exit with status 1 even when nothing else is wrong. Any other warning fails `check_cli.sh`. Lines marked `advice` and warnings about `*_tests.blood` files don’t count.
- [ ] **AC26.** `tree.blood`, `rules.blood` and `sorted_vec.blood` contain no `needs` clause and use nothing that section 1 forbids.
- [ ] **AC27.** A release build made with `blood build -o ./ordmap` runs the session in section 5, and inserts 100,000 sorted keys through the shell.

### Required tests

The supplied test pack checks the acceptance criteria, but it doesn’t count towards the Tests marks. Write your own as well. Include at least one test of each kind:

1. **Example tests** for a lookup, a traversal, each case of insertion and one tree that breaks each rule.
2. **A property test** on random input that checks these facts after every change:
   - `check_rules` accepts the tree.
   - `len` rises by 1 for a new key and stays the same for a repeated one.
   - The keys from `.In` are in strictly ascending order.
3. **A comparison test** that runs the same random operations on your tree and on a simple slow model, and compares every answer. The supplied tests already do this with a sorted `Vec` of pairs, so write another model, such as an unsorted `Vec` that you search from end to end.
4. **An end-to-end run** that feeds typed lines to `run_shell` and checks the output.

Property tests and end-to-end runs take these forms:

```rust
test "random insertions keep the rules" (seed: u64) {
    let random = std.tape.fresh(seed)
    let t = TreeMap.new<i64, i64>()
    // Use random.pick(n) for a number from 0 to n - 1.
    // Don’t take a std.Tape as a parameter instead. Blood refuses long tests that do.
}

test "a typed session" {
    provide { std.sys.Stdio.Capture } {
        std.sys.Stdio.Capture.feed_text("set 1 one\nget 1\n")
        let refused = run_shell()?
        let out = std.sys.Stdio.Capture.stdout_text()?
        assert out == "added 1\n1 one\n"
        assert refused == 0
    }
}
```

A test with a `seed` runs eight times, with seeds 0 to 7.

## 7. Marking scheme

The core assignment is worth 100 marks, and 50 is a pass. Extensions can add up to 10, with the total capped at 100. Without Part F you can still reach 85.

| Component | Marks | Full marks | Pass level |
| --- | --- | --- | --- |
| Plain tree and traversals (Part A) | 20 | AC1 to AC5 pass, and `.In` uses your own stack | Insert, `get` and in-order work |
| Checker (Part B) | 10 | AC6 to AC8 pass | Finds a red root and a red-red pair |
| Balanced insertion (Part B) | 15 | AC9 to AC11 pass, and AC12 passes for lookups and insertions | AC9 passes for up to 3 keys |
| Ordered queries (Part C) | 10 | AC13 to AC15 pass, and AC12 passes for queries | `first`, `last` and `floor` work |
| Shell (Part D) | 5 | AC16 to AC18 and AC27 pass, and output matches section 5 | `set` and `get` work |
| Rival and benchmark (Part E) | 5 | AC19 and AC20 pass | `SortedVec` works |
| Deletion (Part F) | 15 | AC21 to AC24 pass, and AC12 passes for removals | Removes red leaves and keeps the tree legal |
| Tests | 10 | All four kinds, and a deliberate bug makes one fail | Example tests for insertion and traversal |
| Code quality | 5 | AC25 and AC26 pass, clear names, small functions, mirror cases not written twice, no needless `.clone()` | Readable, with the tree kept apart from input and output |
| Report | 5 | Specific answers with numbers and examples from your code | Every question answered |

### Deductions

- **Doesn’t compile with the pinned version:** maximum 40 marks overall.
- **Uses something section 1 forbids:** no marks for the part that uses it.
- **Stops with a trap on typed input:** 5 marks for each distinct cause, up to 15.
- **Output wording differs from section 5:** 1 mark for each message, up to 5.

## 8. Milestones and submission

Work in this order and commit after each milestone. Each one leaves you with a program that runs.

1. **Setup:** the new project checks, tests and runs. If your work isn’t in Git yet, run `git init` before your first commit.
2. **Plain tree:** `insert_unbalanced`, `get_view` and `get` pass AC1 and AC2.
3. **Traversals:** `keys` passes AC3 to AC5.
4. **Checker:** colours, `Shape` and `check_rules` pass AC6 to AC8. Give new nodes the colour red. Nothing balances yet.
5. **Balanced insertion:** rotations and `insert` pass AC9 to AC11, and AC12 for lookups and insertions. The rest of AC12 comes with milestones 6 and 9. Start with sorted input, which needs only cases 1 and 3.
6. **Ordered queries:** Part C passes AC13 to AC15.
7. **Shell:** Part D passes AC16 to AC18, and `blood run` reads commands.
8. **Rival and benchmark:** Part E passes AC19, and `blood bench` runs.
9. **Deletion:** Part F passes AC21 to AC24. Do step 2 first, for red nodes and red children, then the four repair cases.
10. **Finish:** your own tests, lint, release build and report.

If you skip Part F, go from milestone 8 to 10.

### When to add each supplied test file

Copy a file from `supplied-tests/` only once the code it needs exists. If a test file names something that doesn’t exist yet, `blood test` fails and may run no tests at all. Give your own test files other names, such as `my_tests.blood`, because copying a supplied file replaces one with the same name. Add the files in this order, because later files use helpers from earlier ones.

| Milestone | Add | Needs |
| --- | --- | --- |
| 2 | `plain_tests.blood` | Part A, except `Order` and `keys` |
| 3 | `traversal_tests.blood` | All of Part A |
| 4 | `rules_tests.blood` | Part B, except `insert` |
| 5 | `insert_tests.blood` | `insert` |
| 6 | `query_tests.blood` | Part C |
| 7 | `shell_tests.blood` | Part D, except `del` |
| 8 | `rival_tests.blood` | `SortedVec` |
| 9 | `remove_tests.blood` | Part F, including `del` |
| 10 | `check_cli.sh` | Everything |

Helper functions in these files start with `t_`, and helper types with a capital `T`, such as `TModel`. Avoid such names in your own code.

For example, from inside `ordmap/`:

```sh
cp ../supplied-tests/plain_tests.blood .
blood test
```

Run the last one with `sh check_cli.sh`, or with `sh check_cli.sh --skip-delete` if you skipped Part F.

### What to submit

- [ ] A Git repository with your source, tests and `package.blood`
- [ ] A `README.md` that says how to build, run, test and benchmark the program
- [ ] A `REPORT.md` of 600 to 900 words
- [ ] The output of one full `blood bench` run

### Report questions

1. How do your nodes refer to each other? Which mistakes with those links can the compiler catch, and which can’t it?
2. `get_view` returns a view, `get` returns a clone and `remove` returns a moved value. Why does each need its own kind? What does the compiler say if you call `insert` while a view from `get_view` is still in use?
3. How do you know that `check_rules` is right? What would your other tests prove if it always returned 1?
4. Show your benchmark results as the time for one operation, by dividing by n. At which sizes does the tree win for insertion, and for lookup? Explain with big-O and with the processor’s cache.
5. Describe one balancing bug you had. If you had none, put one in on purpose, for example by leaving out case 2 of insertion. Which test found it, and which rule was broken?

### Hints

- **Queues:** a `Vec` and a number that says where the front is make a good queue. `Vec.remove(0)` works too, but shifts everything each time.
- **Empty links:** `Option<u64>` is safe and clear. A reserved number such as the largest `u64` gives shorter code, but the compiler won’t remind you to check it.
- **Mirror cases:** give a rotation the side as a parameter, with a small two-value enum and a function that returns the other side. This removes half the code.
- **Comparing generic keys:** `key.cmp(other)` gives `.Less`, `.Equal` or `.Greater`, and `<` works too. `==` needs `Eq`, which `Ord` doesn’t include.
- **Moving a value out of a `Vec`:** you can’t move an element out by its index. See `std.mem.replace`, and `Vec.swap_remove` for deletion.
- **`swap_remove` moves a node:** the last node lands in the hole, so its index changes. Every link to it must change too.
- **`get`:** clone the stored value straight from its node. In 0.0.21, `.to_owned()` on a `view V` in a generic function still counts as a borrow, and the compiler reports `view_escapes`.
- **Key order:** comparing each node with its children isn’t enough. Pass down the limits that all the ancestors set.
- **Debugging a tree:** write a small function that turns a `Shape` into text, and print it with `let _ = dbg(text)`. A test can’t end with a value, which is why the `let _ =` is there. A passing test hides the output unless you run `blood test --show-output`. Shrink the failing case by hand to the fewest keys.
- **Failures that can’t happen:** `Vec.insert` and `Vec.swap_remove` fail with `NotFound` if the index is wrong. If you know that an insertion is right, `xs.insert(at, move x) ?? ()` says so. `swap_remove` returns the item, so leave the function instead: `let last = xs.swap_remove(at) ?? { return .None }`. A `catch` arm that only returns `()`, or a catch-all arm such as `_ => .None`, causes a lint warning.
- **Reading lines:** see `std.io.StdinLineReader`. Create it once, before the loop.
- **Numbers:** when a literal’s type is unclear, write it out, as in `0u64`.

### Extensions (up to 10 marks)

| Extension | Marks |
| --- | --- |
| Write an in-memory B-tree with `insert` and `get`, and add it to the benchmark | 5 |
| Add `rank` (how many keys are smaller) and `select` (the entry at a position), both visiting one path, by storing subtree sizes | 4 |
| Add a persistent version: each insertion adds a new root to one shared store of nodes, lookups in every older version still work, and only the changed path is copied | 4 |
| Add a cursor that steps through the entries in order without allocating memory, and prove it with `@budget(max_heap_allocs: 0)` | 3 |
| Add `std.BTreeMap` to the benchmark, and explain the difference | 2 |

## References

- [Robert Sedgewick and Kevin Wayne, Algorithms: Balanced Search Trees](https://algs4.cs.princeton.edu/33balanced/), which describes a shorter variant with one extra rule
- [Wikipedia: Red–black tree](https://en.wikipedia.org/wiki/Red%E2%80%93black_tree), with every case drawn
- [Linux kernel: Red-black Trees (rbtree)](https://docs.kernel.org/core-api/rbtree.html)
- [Abseil: B-tree Containers](https://abseil.io/about/design/btree), on why a B-tree map is often faster than `std::map`
- Cormen, Leiserson, Rivest and Stein, *Introduction to Algorithms*, the chapter on red-black trees
- [Blood language guide](https://github.com/anomalyco/blood/blob/HEAD/docs/guide/language.md)
- [Blood ownership guide](https://github.com/anomalyco/blood/blob/HEAD/docs/guide/ownership.md)
- [Blood testing guide](https://github.com/anomalyco/blood/blob/HEAD/docs/guide/testing.md)
- [Blood performance guide](https://github.com/anomalyco/blood/blob/HEAD/docs/guide/perf.md)
- [Common traps](https://github.com/anomalyco/blood/blob/HEAD/docs/guide/traps.md)
