# Assignment: Route planner in Blood

Build a program that reads a text map and finds the cheapest way across it. You will write a binary heap, a graph library, Dijkstra's algorithm and A\*. It is an individual assignment worth 100 marks.

Difficulty: **Medium**.

## 1. Overview

You start from the plain hello program and use only Blood and its standard library. The finished program reads a map like the one on the left and prints the route on the right.

```text
S%..~~...G        S%..~~***G
.##.~~.%..        *##.~~*%..
.#..~~.%..        *#..~~*%..
.#.%~~..:.        *#.%~~*.:.
....:..:..        *******:..
.%%.~~.#..        .%%.~~.#..
```

### Learning outcomes

By the end you should be able to:

1. Write a generic container, and choose read, `mut` and `move` parameters for each of its functions.
2. Return a view instead of a copy, and explain when the borrow ends.
3. Store a graph as adjacency lists, and say when to use breadth-first search and when to use Dijkstra's algorithm.
4. Handle arithmetic overflow and other expected errors with `fails`, `?`, `??` and `try`/`catch`.
5. Implement A\*, and explain why its estimate must never be too high.
6. Keep logic apart from files and output using `needs`, then test both without touching the disk.
7. Test fast code against slow code that is easy to trust.

### Assumed knowledge

You can already program and you know what a graph is. You have written a little Blood: structs, enums, `match`, `Vec` and tests. No experience with heaps or shortest paths is assumed.

### Constraints

- Use only `std` and the bundled `cli` command-line parser for the 100 core marks. The `tui` package is allowed only for extensions.
- Write the heap yourself. Don't use `std.BinaryHeap`, `std.BTreeMap`, `std.OrderedMap` or a list that you keep sorted in its place. `Vec`, `Map`, `Set` and `std.VecDeque` are allowed.
- Your own test files may use anything in `std`.
- Don't use `std.Unsafe` or C code.
- You may use documentation, and AI tools for explanations and review. Record any AI help in your report.

## 2. Is this useful today?

**The heap: yes.** Many programs need "the smallest item next". React's scheduler keeps its tasks in a [min-heap](https://github.com/facebook/react/blob/main/packages/scheduler/src/SchedulerMinHeap.js), and Node.js keeps its timers in [another one](https://github.com/nodejs/node/blob/main/lib/internal/priority_queue.js). LLVM's register allocator takes values from a [priority queue](https://blog.llvm.org/2011/09/greedy-register-allocation-in-llvm-30.html) to decide which gets a register first.

**Shortest paths: yes.** Network routers that speak [OSPF](https://www.rfc-editor.org/rfc/rfc2328) run Dijkstra's algorithm. Games use A\* and its relatives to move characters.

**When you would not write it yourself.** At work, use the heap in your standard library. Blood has `std.BinaryHeap`. For real roads, use a routing engine such as [OSRM](https://project-osrm.org/). Plain Dijkstra is too slow for a continent, so those engines [prepare the map in advance](https://arxiv.org/abs/1504.05140).

**What it teaches here.** A generic heap shows what ownership means for a container: items move in, move out, and are only lent in between. The searches show the pattern behind many compiler passes: a list of work, a rule for what comes next, and a table of the best answer so far.

## 3. Setup

Blood is already installed. The project is in `routes/`, pinned to 0.0.21. Run these from inside `routes/`:

```sh
blood check
blood test
blood run
```

Setup is complete when `blood test` passes and `blood run` prints `hello from routes`.

### Everyday commands

| Command | Use |
| --- | --- |
| `blood check` | Check types and ownership without building |
| `blood test` | Run the tests |
| `blood test -k "AC7"` | Run only tests whose name contains "AC7" |
| `blood run -- maps/river.txt` | Run the program with arguments |
| `blood lint` | Find style problems |
| `blood build -o ./routes` | Build a release program (`.gitignore` already skips it) |
| `blood map --sig "std.VecDeque*"` | Look up signatures |
| `blood show std.Ord` | Read the source of anything in `std` |

## 4. Background

### Maps

A map is a rectangle of characters. You move one square at a time: up, down, left or right, never diagonally. **The cost of a step is the cost of the square you step onto.** The square you start from costs nothing.

| Character | Terrain | Cost to step onto it |
| --- | --- | --- |
| `.` | Road | 1 |
| `:` | Grass | 2 |
| `%` | Forest | 4 |
| `~` | Water | 8 |
| `#` | Wall | Can't be entered |
| `S` | The start, on a road | 1 |
| `G` | The goal, on a road | 1 |

Squares are numbered row by row from 0. On a map 10 squares wide, the second square of the second row is 11. The number is `row * width + column`, counting both from 0.

The cheapest route isn't always the shortest. On this map, called `small`, two steps through the forest cost 4 + 1 = 5. Four steps by road cost 1 + 1 + 1 + 1 = 4.

```text
S%G
...
```

### The heap

A binary min-heap is a list that you read as a tree. The children of item `i` are items `2 * i + 1` and `2 * i + 2`. No item is larger than its children, so the smallest is always first. `push` and `pop` repair one path through the tree, so they take about log n steps.

### The two searches

Both searches keep a heap of squares they have reached but not expanded, each with the cost of getting there. The heap begins with one entry: the start, at cost 0.

1. Take the least entry from the heap. If its square was expanded before, drop the entry and go back to step 1.
2. Expand the square: count it. If it is the goal, stop.
3. For each open neighbour, work out the cost of reaching it through this square. If that is the first cost for the neighbour, or a lower one than before, remember it and add an entry to the heap.
4. Go back to step 1. If the heap is empty, there is no route.

A square can have several entries in the heap, because a cheaper way to it may turn up later. Step 1 takes care of the old ones.

They differ only in what "least" means:

| | Compare first | Then | Then |
| --- | --- | --- | --- |
| Dijkstra | Lowest cost so far | Lowest square number | |
| A\* | Lowest cost so far + estimate | Lowest estimate | Lowest square number |

The **estimate** is the number of rows plus the number of columns between a square and the goal. No terrain costs less than 1, so the real cost is never lower than this.

On `small`, Dijkstra expands squares 0, 3, 4, 5, 1, 2 in that order, which is 6 squares. A\* expands 0, 3, 4, 5, 2, which is 5 squares.

## 5. Specification

The program has four parts. The function names and signatures below are the contract your tests rely on, so keep them. You may add your own helpers.

These signatures compile with Blood 0.0.21. The three structs written `{ ... }` are yours to design: replace the dots with `priv` fields.

### Project layout

| File | Holds | May use services |
| --- | --- | --- |
| `heap.blood` | The heap | No |
| `graph.blood` | Graphs, breadth-first search and Dijkstra | No |
| `grid.blood` | Reading and drawing maps | No |
| `search.blood` | Searching maps, and the report text | No |
| `app.blood` | `run_file` | `Fs` and `Stdio` |
| `main.blood` | Command-line arguments and `main` | Yes |
| `*_tests.blood` | Tests, beside the file they cover | In memory only |

Every file starts with `namespace routes`. Files in the same namespace can use each other's items without imports.

### Part A: The heap

```rust
pub struct Heap<T> { ... }

pub fn Heap.new<T>() -> Heap<T>
pub fn Heap.from_vec<T: Ord>(move items: Vec<T>) -> Heap<T>
pub fn Heap.len<T>(h: Heap<T>) -> u64
pub fn Heap.is_empty<T>(h: Heap<T>) -> bool
pub fn Heap.peek<T>(h: Heap<T>) -> Option<view T>
pub fn Heap.push<T: Ord>(mut h: Heap<T>, move item: T)
pub fn Heap.pop<T: Ord>(mut h: Heap<T>) -> Option<T>

pub fn heap_sort<T: Ord>(move items: Vec<T>) -> Vec<T>
```

- **A1.** `Heap.new` returns an empty heap.
- **A2.** `push` adds an item. The same value may be in the heap more than once.
- **A3.** `peek` lends the smallest item without removing it, or returns `.None` when the heap is empty.
- **A4.** `pop` removes the smallest item and hands it over, or returns `.None` when the heap is empty.
- **A5.** `from_vec` builds a heap from a list in linear time. Pushing the items one by one is too slow: repair the list from the bottom up instead.
- **A6.** `heap_sort` returns the items from smallest to largest, using your heap.
- **A7.** Order comes from `std.Ord` alone. The type parameter has no `Clone` bound, so items must be moved, never copied.

### Part B: Graphs

```rust
@derive(Copy, Eq, Show)
pub enum GraphError { NoSuchNode, CostTooLarge }

@derive(Copy, Eq, Show)
pub struct Edge { pub to: u64, pub cost: u64 }

@derive(Eq, Show)
pub struct Route { pub cost: u64, pub stops: Vec<u64> }

pub struct Graph { ... }

pub fn Graph.new(nodes: u64) -> Graph
pub fn Graph.len(g: Graph) -> u64
pub fn Graph.add_edge(mut g: Graph, from: u64, to: u64, cost: u64) fails { GraphError }
pub fn Graph.edges_from(g: Graph, node: u64) -> [Edge] fails { GraphError }
pub fn Graph.hops(g: Graph, start: u64) -> Vec<Option<u64>> fails { GraphError }
pub fn Graph.costs(g: Graph, start: u64) -> Vec<Option<u64>> fails { GraphError }
pub fn Graph.route(g: Graph, start: u64, goal: u64) -> Option<Route> fails { GraphError }
```

- **B1.** `Graph.new(n)` has the nodes 0 to n - 1 and no edges. `len` is the number of nodes.
- **B2.** `add_edge` adds a one-way edge. An edge may lead back to its own node, may repeat, and may cost 0.
- **B3.** `edges_from` lends the edges that leave a node, in the order they were added.
- **B4.** `hops` uses breadth-first search. For each node it gives the fewest edges from `start`, or `.None` if the node can't be reached. It ignores costs.
- **B5.** `costs` uses Dijkstra's algorithm and your heap. For each node it gives the cheapest total cost from `start`, or `.None` if the node can't be reached.
- **B6.** `route` gives the cheapest cost and the stops from `start` to `goal`, both included. If several routes share the cheapest cost, any of them is correct. It returns `.None` if there is no way through.
- **B7.** A route from a node to itself costs 0 and has one stop.
- **B8.** Any function given a node that doesn't exist fails with `.NoSuchNode`. `add_edge` then adds nothing.
- **B9.** A total that doesn't fit in a `u64` can't be used, and never counts as cheaper than one that fits. If a node can be reached, but at no cost that fits, `costs` fails with `.CostTooLarge`. `route` does so only when that node is the goal. The total 18446744073709551615, the largest `u64`, still fits.

### Part C: Maps and searches

```rust
@derive(Copy, Eq, Show)
pub enum Terrain { Road, Grass, Forest, Water, Wall }

@derive(Copy, Eq, Show)
pub enum MapError {
    Empty,
    BadSquare { line: u64, column: u64 },
    Repeated { line: u64, column: u64 },
    Uneven { line: u64 },
    NoStart,
    NoGoal,
}

@derive(Copy, Eq, Show)
pub enum Algorithm { Dijkstra, AStar }

@derive(Eq, Show)
pub struct Search { pub route: Option<Route>, pub expanded: u64 }

pub struct Grid { ... }

pub fn Terrain.cost(t: Terrain) -> Option<u64>

pub fn Grid.parse(text: str) -> Grid fails { MapError }
pub fn Grid.width(g: Grid) -> u64
pub fn Grid.height(g: Grid) -> u64
pub fn Grid.start(g: Grid) -> u64
pub fn Grid.goal(g: Grid) -> u64
pub fn Grid.terrain(g: Grid, sq: u64) -> Option<Terrain>
pub fn Grid.neighbours(g: Grid, sq: u64) -> Vec<u64>
pub fn Grid.draw(g: Grid, stops: Vec<u64>) -> str
pub fn Grid.to_graph(g: Grid) -> Graph
pub fn Grid.estimate(g: Grid, from: u64, to: u64) -> u64

pub fn find_route(g: Grid, from: u64, to: u64, how: Algorithm) -> Search
pub fn fewest_steps(g: Grid) -> Option<u64>
```

- **C1.** `Terrain.cost` gives the cost from the table in section 4, or `.None` for a wall.
- **C2.** `Grid.parse` reads a map. Lines end with `\n` or `\r\n`, and the last line ending is optional. Use `str.lines`, which splits text in this way. It also drops a single `\r` at the very end of the file, and that is fine. A map has one `S`, one `G`, and lines of equal width.
- **C3.** `Grid.parse` reads the lines from top to bottom, and each line from left to right. It fails with the first problem it meets. Lines and columns in errors count from 1.

| Error | When |
| --- | --- |
| `Empty` | There are no lines, or line 1 has no characters |
| `BadSquare` | A character isn't in the table in section 4 |
| `Repeated` | A second `S` or a second `G` |
| `Uneven` | All characters of a line are fine, but it isn't as wide as line 1. A blank line counts |
| `NoStart` | The whole map is read and has no `S` |
| `NoGoal` | The whole map is read and has an `S` but no `G` |

- **C4.** `terrain` returns `.None` for a number outside the map. `S` and `G` are roads.
- **C5.** `neighbours` lists the open squares directly above, below, left and right, in any order. It returns an empty list for a wall or a number outside the map.
- **C6.** `draw` returns the map with a `*` on each square in `stops`. `S` and `G` always stay visible. Every line ends with `\n`. You may assume that all the stops are on the map.
- **C7.** `find_route` searches from `from` to `to`, which can be any two squares. In section 4, read `from` as the start and `to` as the goal. The route's stops include both ends. If several routes share the cheapest cost, any of them is correct.
- **C8.** If `from` or `to` is a wall or outside the map, there is no route and `expanded` is 0. If both are the same open square, the cost is 0, there is one stop, and `expanded` is 1.
- **C9.** `to_graph` returns a graph with one node per square, walls included. It has one edge for each possible step, with the cost of that step.
- **C10.** `fewest_steps` gives the fewest steps from the start to the goal, whatever they cost. Use `to_graph` and `hops`.
- **C11.** `estimate` is the number of rows plus the number of columns between two squares of the map.
- **C12.** `expanded` counts the squares that step 2 in section 4 expands, including `from` and `to`. No square counts twice. The heap must use the order in section 4, so the count is the same for every correct program.

Terrain costs are so small that a map search can't overflow.

### Part D: The program

```rust
pub fn MapError.message(e: MapError) -> str
pub fn report(g: Grid, how: Algorithm) -> str

pub fn run_file(path: str, algorithms: Vec<Algorithm>) -> u8
    needs { std.sys.Fs, std.sys.Stdio }
    fails { std.sys.IoError }
```

| Command | Behaviour |
| --- | --- |
| `blood run -- maps/river.txt` | Runs Dijkstra, then A\* |
| `blood run -- maps/river.txt --algorithm dijkstra` | Runs only Dijkstra |
| `blood run -- maps/river.txt --algorithm astar` | Runs only A\* |

- **D1.** `MapError.message` returns the text in section 6. Put it in `grid.blood`.
- **D2.** `report` searches from the start to the goal and returns one block of output for one algorithm, as shown in section 6. Every line of the block ends with `\n`, including the last one, with or without a route. The blank line before the block isn't part of it. Put it in `search.blood`.
- **D3.** `run_file` reads the map, then prints the fewest steps and one report for each algorithm, in the order given. A blank line comes before each report.
- **D4.** `run_file` returns the exit status in the table below. When it returns 2, it prints one line to standard error and nothing to standard output. When it returns 0 or 1, it prints nothing to standard error. It fails with `IoError` only if printing fails.
- **D5.** `--algorithm` accepts `dijkstra`, `astar` or `both`, and defaults to `both`.
- **D6.** Bad arguments print a helpful message to standard error and exit with status 2. That includes no map, two maps and unknown options.

| Status | Meaning |
| --- | --- |
| 0 | A route was found |
| 1 | The map is fine, but there is no route |
| 2 | Bad arguments, a file that can't be read, or a bad map |

## 6. Expected outcomes

Your output should match these samples exactly, including the message wording. The numbers come from a separate reference model written in Python. Each sample map has only one cheapest route, so your drawing should match too.

Save the maps in a `maps` folder inside `routes/`.

### maps/river.txt

```text
S%..~~...G
.##.~~.%..
.#..~~.%..
.#.%~~..:.
....:..:..
.%%.~~.#..
```

`blood run -- maps/river.txt` prints:

```text
Fewest steps: 9

Dijkstra: cost 18, 17 steps, 48 squares expanded
S%..~~***G
*##.~~*%..
*#..~~*%..
*#.%~~*.:.
*******:..
.%%.~~.#..

A*: cost 18, 17 steps, 25 squares expanded
S%..~~***G
*##.~~*%..
*#..~~*%..
*#.%~~*.:.
*******:..
.%%.~~.#..
```

The fewest steps go straight through the river. The cheapest route walks round it.

### maps/small.txt

```text
S%G
...
```

`blood run -- maps/small.txt --algorithm astar` prints:

```text
Fewest steps: 2

A*: cost 4, 4 steps, 5 squares expanded
S%G
***
```

The words are always `steps` and `squares`, even in `1 steps` and `1 squares expanded`.

### maps/island.txt

```text
S..#G
.%.##
.....
```

`blood run -- maps/island.txt` prints this and exits with status 1:

```text
Fewest steps: no route

Dijkstra: no route, 11 squares expanded

A*: no route, 11 squares expanded
```

### Messages

These lines go to standard error. The path is printed as it was typed.

| Situation | Output |
| --- | --- |
| A missing file, a folder, or a file that isn't UTF-8 text | `cannot read maps/lost.txt` |
| `Empty` | `maps/bad.txt: the map is empty` |
| `BadSquare` | `maps/bad.txt: line 2, column 3: unknown square` |
| `Repeated` | `maps/bad.txt: line 2, column 3: second start or goal` |
| `Uneven` | `maps/bad.txt: line 2: not as wide as line 1` |
| `NoStart` | `maps/bad.txt: the map has no start` |
| `NoGoal` | `maps/bad.txt: the map has no goal` |

`MapError.message` returns the part after the path and its colon and space.

## 7. Acceptance criteria

A submission is accepted for full marking when every item below passes. Tick each one only after an automated test or a manual run proves it.

### The heap

- [ ] **AC1.** After pushing 5, 2, 8, 1, 9, 1, `pop` returns 1, 1, 2, 5, 8, 9 and then `.None`.
- [ ] **AC2.** The heap also works for `str`, and for structs that derive `Ord`.
- [ ] **AC3.** `heap_sort` agrees with `Vec.sort` on 400 random lists. Random pushes and pops agree with a plain list.
- [ ] **AC4.** Sorting 20,000 items and building a heap of 200,000 items stay inside a budget of steps. The budgets count work, not seconds, and leave room for a simple solution.

### Graphs

- [ ] **AC5.** Missing nodes fail with `.NoSuchNode`, and a failed `add_edge` changes nothing.
- [ ] **AC6.** `hops` is right on loops, cycles, repeated edges and 300 random graphs.
- [ ] **AC7.** The graph below gives costs 0, 8, 9, 5, 7 from node 0. Its cheapest route from 0 to 2 is 0, 3, 1, 2 and costs 9.

| From | Edges, as node:cost |
| --- | --- |
| 0 | 1:10, 3:5 |
| 1 | 2:1, 3:2 |
| 2 | 4:4 |
| 3 | 1:3, 2:9, 4:2 |
| 4 | 0:7, 2:6 |

- [ ] **AC8.** A route from a node to itself costs 0, and an unreachable goal gives `.None`.
- [ ] **AC9.** Edges that cost 0 never cause an endless loop, even in a circle.
- [ ] **AC10.** Costs up to 18446744073709551615 work. A cost that is one larger fails with `.CostTooLarge` and never stops the program.
- [ ] **AC11.** `costs` and `route` agree with the Bellman-Ford algorithm on 360 small random graphs. A graph of 20,000 nodes stays inside its budget of steps.

### Maps

- [ ] **AC12.** Maps load with the right size, start, goal and terrain, with either kind of line ending.
- [ ] **AC13.** Every bad map in C3 gives the right error, line and column.
- [ ] **AC14.** Neighbours never wrap around the edge of the map and never include walls.
- [ ] **AC15.** Reading a map and drawing it with no stops gives the same text back, except that every line, including the last, ends with `\n`.

### Searches

- [ ] **AC16.** Both algorithms find the cheapest cost on 13 fixed maps, and every step of the route is legal.
- [ ] **AC17.** Both algorithms expand the right number of squares, including these:

| Map | Dijkstra | A\* |
| --- | --- | --- |
| `small` | 6 | 5 |
| `river` | 48 | 25 |
| `island` | 11 | 11 |
| 8 × 8 roads, `S` top left, `G` bottom right | 64 | 15 |

- [ ] **AC18.** The special cases in C8 and unreachable goals work.
- [ ] **AC19.** Both algorithms agree with a slow model on 300 random maps, and with `Graph.costs` on 60 more.
- [ ] **AC20.** A\* never expands more squares than Dijkstra on 400 random maps. A map of 19,200 squares stays inside its budget of steps.

### The program

- [ ] **AC21.** `report` matches section 6.
- [ ] **AC22.** `run_file` prints the samples in section 6 and returns the right status.
- [ ] **AC23.** Every message in section 6 appears as written, on standard error, with status 2.
- [ ] **AC24.** The command line works as described in D5 and D6.

### Quality

- [ ] **AC25.** `blood check` and `blood test` finish without errors, and `blood lint` shows no warnings about your own source files, except those named `unwired_export`. Those are expected, because only tests call some required functions, and they make lint exit with status 1 even when nothing else is wrong. Any other warning fails `check_cli.sh`. Lines marked `advice` and warnings about `*_tests.blood` files don't count.
- [ ] **AC26.** `heap.blood`, `graph.blood`, `grid.blood` and `search.blood` contain no `needs` clause, and nothing uses a ready-made heap.
- [ ] **AC27.** A release build made with `blood build -o ./routes` runs the river sample.

### Required tests

The supplied test pack checks the acceptance criteria, but it doesn't count towards the Tests marks. Write your own as well. Include at least one test of each kind:

1. **Example tests** for AC1, AC5, AC8, AC10, AC13 and AC18, with values of your own.
2. **Property tests** on random input that check these facts:
   - After any mix of pushes and pops, the items come out in order and none is lost.
   - Every step of a route goes to a neighbour, and the steps add up to its cost.
   - Dijkstra and A\* find the same cost.
3. **A comparison** of `Graph.costs` with a slow model on random graphs. The supplied tests use Bellman-Ford, so write the Floyd-Warshall algorithm.
4. **A run from start to finish** that writes a map to a file in memory, calls `run_file`, and checks the output and the status.

Property tests and full runs take these forms:

```rust
test "nothing gets lost" (seed: u64) {
    let random = std.tape.fresh(seed)
    // Use random.pick(n) to choose a number from 0 to n - 1.
    // Don't take a std.Tape as a parameter instead. Blood refuses long tests that do.
}

test "a small map from start to finish" {
    provide { std.sys.MemFs, std.sys.Stdio.Capture } {
        std.sys.write_text("small.txt", "S%G\n...\n")?
        let status = run_file("small.txt", [.AStar])?
        let out = std.sys.Stdio.Capture.stdout_text()?
        assert status == 0
        assert out.contains("A*: cost 4, 4 steps, 5 squares expanded")
    }
}
```

## 8. Marking scheme

The core assignment is worth 100 marks, and 50 is a pass. Extensions can add up to 10, with the total capped at 100.

| Component | Marks | Full marks | Pass level |
| --- | --- | --- | --- |
| Heap (Part A) | 15 | AC1 to AC4 pass | `push` and `pop` give the right order |
| Graphs (Part B) | 20 | AC5 to AC11 pass | `hops` works, and `costs` is right on the AC7 example |
| Maps and searches (Part C) | 20 | AC12 to AC20 pass | Good maps load, and Dijkstra finds the cheapest cost |
| Program (Part D) | 10 | AC21 to AC24 and AC27 pass | Prints a report for a good map |
| Tests | 15 | All four kinds, and a deliberate bug makes one fail | Example tests for the heap and the graph |
| Code quality | 10 | AC25 and AC26 pass, clear names, small functions, no needless `.clone()` | Readable, with logic kept apart from files and output |
| Report | 10 | Specific answers with examples from your code | Every question answered |

### Deductions

- **Doesn't compile with the pinned version:** maximum 40 marks overall.
- **Uses a ready-made heap or a sorted list in place of a heap:** no marks for Part A.
- **Crashes on a map file or an argument:** 5 marks for each distinct cause, up to 15.
- **Output wording differs from section 6:** 1 mark for each message, up to 5.

## 9. Milestones and submission

Work in this order and commit after each milestone. Each one leaves you with a program that runs.

1. **Setup:** the project builds, tests and runs. If your work isn't in Git yet, run `git init` before your first commit.
2. **Heap:** `push`, `pop` and `peek` first, then `from_vec` and `heap_sort`.
3. **Graph:** `add_edge`, `edges_from` and breadth-first search.
4. **Dijkstra:** `costs`, then `route`, then overflow.
5. **Maps:** `parse`, `draw`, `neighbours` and `to_graph`.
6. **Searches:** `find_route` with Dijkstra, then A\*, then `fewest_steps`.
7. **Program:** `report` and `run_file`, then the command line.
8. **Finish:** your own tests, lint, release build and report.

Until milestone 7, `main` can stay as it is, or print whatever you want to look at.

### When to add each supplied test file

The files are in `supplied-tests/`. Copy each one into `routes/` only once the code it needs exists. If a test file names something that doesn't exist yet, `blood test` fails and may run no tests at all. Give your own test files other names, such as `my_tests.blood`, because copying a supplied file replaces one with the same name. Names that start with `t_`, and the types `TJob`, `TKnown` and `TRun`, are taken by the supplied tests.

| Milestone | Add | Needs |
| --- | --- | --- |
| 2 | `heap_tests.blood` | All of Part A |
| 3 | `hops_tests.blood` | `GraphError`, `Edge`, and `Graph` up to `hops` |
| 4 | `costs_tests.blood` | All of Part B |
| 5 | `grid_tests.blood` | `Terrain`, `MapError`, and `Grid` up to `to_graph` |
| 6 | `search_tests.blood` | The rest of Part C |
| 7 | `app_tests.blood` | `MapError.message`, `report` and `run_file` |
| 7 | `check_cli.sh` | The command line. Run it with `sh check_cli.sh` |

Later files use helpers from earlier ones, so keep them all.

At milestone 6, you can let the estimate be 0 for `.AStar` at first. It then behaves like Dijkstra, and only the A\* tests for AC17 and AC20 fail.

### What to submit

- [ ] A Git repository with your source, tests, maps and `package.blood`
- [ ] A `README.md` that says how to build, run and test the program
- [ ] A `REPORT.md` of 600 to 900 words
- [ ] A pasted transcript of the program on a map of your own

### Report questions

1. Why does `push` take `move item`, `pop` take `mut h`, and `peek` return `view T`? What does the compiler say if you push while you still use the result of `peek`, and what is it protecting you from?
2. Make three maps: one where A\* expands far fewer squares than Dijkstra, one where it saves a little, and one where it saves nothing. Give the counts and explain them.
3. Why can A\* never expand more squares than Dijkstra on these maps? What would go wrong if roads cost 0, or if the estimate were doubled?
4. What would the AC10 example do in TypeScript with `number`, and in C++ with `uint64_t`? How does your code notice the problem?
5. Read `pop` in the standard library with `blood show std.BinaryHeap.pop`. Name one thing it does differently from yours, and say why.

### Hints

- **Order in the heap:** `@derive(Copy, Eq, Ord)` on a struct compares the fields from top to bottom. Two bids for the same thing might be `struct Bid { price: u64, seller: u64 }`: the lower price wins, and the lower seller number settles a tie.
- **Taking the smallest item out:** you can't move an item out of the middle of a `Vec` with `v[i]`. Look at `Vec.swap`, `Vec.swap_remove` and `Vec.pop`.
- **Lending an item:** `Vec.get_view` returns `Option<view T>`.
- **List literals:** `let xs = [3, 1, 2]` doesn't compile, because the numbers have no type, and `[3u64, 1, 2]` is a fixed-size array. For a list, write `let xs: Vec<u64> = [3, 1, 2]`, or name the type in the call, as in `heap_sort<u64>([3, 1, 2])`.
- **Queues:** `Vec.remove(0)` shifts every other item. Use `std.VecDeque`, or a `Vec` and an index of the next item to read.
- **Overflow:** `a + b` stops the program when it overflows. `a.checked_add(b)` fails instead, so you can catch it.
- **Overflow or unreachable?** When Dijkstra has no cost for a node, `hops` can tell you which of the two it is.
- **Edges of the map:** `u64` subtraction below zero stops the program. Compare before you subtract, both in `neighbours` and in `estimate`.
- **Bytes are enough:** every valid map character is one byte. The first bad character has the same column whether you count bytes or characters.
- **A failure that can't happen:** `to_graph` can't pass on a `GraphError`, and its edges are always valid. Catch the error and `assert false` there, so a bug shows itself instead of hiding.
- **One search, not two:** Dijkstra's algorithm is A\* with an estimate of 0.
- **Budgets:** a test that ends with `step_budget_exceeded` did far more work than a heap needs, or never finished.
- **Reading a file:** `std.sys.Fs.read_text` fails with `std.sys.IoError` or `std.Malformed`. Catch both around the read alone, so that a failure to print isn't reported as a bad file.
- **Command line:** `cli.run` parses the arguments, prints usage errors and returns the exit status. This unrelated program greets someone:

```rust
@derive(cli.Command)
pub struct Args {
    /// Who to greet
    @cli.Command(positional: true)
    pub name: str,
    /// How many times
    pub times: u64 = 1,
}

pub fn main() -> u8 needs { std.sys.Env, std.sys.Process, std.sys.Stdio } fails { std.sys.IoError } {
    cli.run() { a: Args =>
        for _ in 0..a.times { std.sys.Stdio.write_out("hello ${a.name}\n")? }
        0
    }
}
```

An option can also be an enum of your own. Add `cli.Value` to its `@derive`, in the same brackets as `Copy` and the others. Its variants are spelled in kebab case, so `DarkBlue` becomes `dark-blue`. Write `@cli.Value(name: "navy")` on the line above a variant to choose the spelling yourself.

### Extensions (up to 10 marks)

| Extension | Marks |
| --- | --- |
| Generate mazes with union-find and Kruskal's algorithm, and prove by test that every square can be reached | 4 |
| Write a heap that can lower the cost of an item already inside, and measure whether it beats extra entries | 3 |
| Search from both ends at once, and test that the cost is still the cheapest | 3 |
| Animate the search in the terminal with the `tui` package | 2 |

## References

- [Introduction to A\*, with diagrams you can step through](https://www.redblobgames.com/pathfinding/a-star/introduction.html)
- [Priority queues, from Algorithms, 4th edition](https://algs4.cs.princeton.edu/24pq/)
- [Shortest paths, from Algorithms, 4th edition](https://algs4.cs.princeton.edu/44sp/)
- [Route Planning in Transportation Networks, a survey](https://arxiv.org/abs/1504.05140)
- [Language guide](https://github.com/anomalyco/blood/blob/HEAD/docs/guide/language.md)
- [Ownership guide](https://github.com/anomalyco/blood/blob/HEAD/docs/guide/ownership.md)
- [Effects and errors guide](https://github.com/anomalyco/blood/blob/HEAD/docs/guide/effects.md)
- [Testing guide](https://github.com/anomalyco/blood/blob/HEAD/docs/guide/testing.md)
- [Common traps](https://github.com/anomalyco/blood/blob/HEAD/docs/guide/traps.md)
- [Blood 0.0.21 release notes](https://github.com/anomalyco/blood/blob/HEAD/releases/v0.0.21.md)
