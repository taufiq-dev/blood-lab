# blood-lab

Assignments, notes and projects for learning [Blood](https://blood-lang.org/) and how compilers work.

## What's here

| Folder | Holds |
| --- | --- |
| `assignments/` | Set work, each with a brief and supplied tests |
| `notes/` | What you learn along the way |
| `experiments/` | Small throwaway programs |
| `projects/` | Your own ideas |

## Install Blood once

```sh
xcode-select --install     # skip if you already have the command line tools
curl -fsSLO https://github.com/anomalyco/blood/raw/HEAD/tools/install/install.sh
less install.sh            # read it before running it
sh install.sh --version 0.0.21
export PATH="$HOME/.blood/bin:$PATH"     # add this line to ~/.zshrc too
blood --version
```

## Start assignment 1

```sh
cd assignments/01-othello/othello
blood check
blood test
blood run                  # prints: hello from othello
```

The brief is `assignments/01-othello/ASSIGNMENT.md`. Supplied tests wait in `supplied-tests/`.
Copy each one in only when you reach its milestone, for example:

```sh
cp ../supplied-tests/rules_tests.blood .
```

## Progress

- [ ] 01 Othello
- [ ] 02 Tiny language: lexer, parser and evaluator
- [ ] 03 Route planner: graphs, a heap and shortest paths
- [ ] 04 Ordered map: a red-black tree
- [ ] 05 Heap allocator: malloc, free and fragmentation
- [ ] 06 Virtual memory: page tables, a TLB and page replacement
- [ ] 07 Storage engine: a B+ tree on disk

Suggested order: 01, 02, 05, 03, 04, 06, 07.
