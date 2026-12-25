#!/bin/sh
# Part F and AC18 to AC20: arguments, exit codes, purity and the release build.
# Run from the project folder: sh check_cli.sh
set -u
pass=0
fail=0
tmp=$(mktemp -d) || exit 1
trap 'rm -rf "$tmp"' EXIT
trap 'exit 1' HUP INT TERM

# Nothing is ok about a program that had to be stopped, even if it printed the right text first.
ok() { if [ -n "$stopped" ]; then bad "$1"; else pass=$((pass + 1)); echo "ok    $1"; fi; }
bad() { fail=$((fail + 1)); echo "FAIL  $1${stopped:+ ($stopped)}"; }
stopped=
check() { if [ "$2" = "$3" ]; then ok "$1"; else bad "$1 (wanted $2, got $(printf '%s\n' "$3" 2>/dev/null | short))"; fi; }

# program ARGS...: runs the program under limits, keeping its output and errors. A program that loops for ever
# reaches $cpu seconds of processor time, or the biggest size allowed for its output: 1 to 2 MB.
# On a Mac, a loop that only makes short system calls, such as reading at the end of a file, never reaches the
# limit on processor time, and a program that waits uses none. So there is a limit of $real seconds too.
# `timer` sets it, if there is a Perl that works.
cpu=1
real=20
timer='$SIG{ALRM} = "DEFAULT"; alarm shift; exec { $ARGV[0] } @ARGV; exit 127'
export PERL_BADLANG=0
if ! out=$(perl -e "$timer" 5 true </dev/null 2>&1) || [ -n "$out" ]; then timer=; fi
program() {
    (
        { ulimit -S -t "$cpu"; ulimit -S -f 2000; } 2>/dev/null
        if [ -n "$timer" ]; then exec perl -e "$timer" "$real" "$tmp/heap" "$@"; fi
        exec "$tmp/heap" "$@"
    ) >"$tmp/out" 2>"$tmp/err"
}
# ended STATUS: keeps the exit status, and why the program was stopped if it reached a limit. Those statuses are
# 128 plus the number of the signal that each limit sends. `ok` and `bad` use the reason.
ended() {
    status=$1
    case $status in
        152) stopped="stopped at the limit on processor time. Is it in an endless loop, or very slow?" ;;
        153) stopped="stopped for writing too much. Is it in an endless loop?" ;;
        142) stopped="stopped after $real s. Is it in an endless loop, or waiting for something?" ;;
        *) stopped= ;;
    esac
}
# short: the start of a long text, so that an endless one doesn't fill the screen.
short() { LC_ALL=C cut -c 1-200 | head -n 20; }
# run ARGS...: runs the program, keeping its output, errors and exit status.
run() {
    program "$@" </dev/null 2>/dev/null
    ended $?
}
# prints NAME: the output must be exactly the text in $tmp/want, with nothing on standard error.
prints() {
    if cmp -s "$tmp/want" "$tmp/out" && [ ! -s "$tmp/err" ]; then ok "$1"; else
        bad "$1"
        diff "$tmp/want" "$tmp/out" | short
        short <"$tmp/err"
    fi
}
# stops NAME LINE: exit status 1, this one line on standard error, and no report.
stops() {
    check "$1 exits 1" 1 "$status"
    check "$1 explains on standard error" "$2" "$(cat "$tmp/err")"
    if grep -q "operations:" "$tmp/out"; then bad "$1 prints no report"; else ok "$1 prints no report"; fi
}
refuses() {
    name=$1
    shift
    run "$@"
    if [ "$status" -ne 0 ]; then ok "$name exits non-zero"; else bad "$name exits non-zero (got 0)"; fi
    if grep -qE 'blood (trap|crash):' "$tmp/err"; then bad "$name doesn't crash"; else ok "$name doesn't crash"; fi
    if [ -s "$tmp/err" ]; then ok "$name explains on standard error"; else bad "$name explains on standard error"; fi
    if [ -s "$tmp/out" ]; then bad "$name prints nothing else"; else ok "$name prints nothing else"; fi
}

if blood check >"$tmp/log" 2>&1; then ok "AC19 blood check"; else bad "AC19 blood check"; cat "$tmp/log"; fi
# The required signatures can cause `unwired_export` warnings (only tests call them), so skip those.
blood lint >"$tmp/log" 2>&1
grep -vE ': (warning|advice) lint\[' "$tmp/log" | grep -E 'error|rejected' >"$tmp/lint"
# Some warnings name a test and not its file, so look for warnings only in the files that aren't tests.
# Files that aren't part of the package, such as those in hidden folders, are "not found" here. Skip them.
find . -type f -name '*.blood' ! -name '*_tests.blood' ! -path './.blood/*' -exec blood lint {} \; 2>&1 |
    grep ': warning lint\[' | grep -v 'unwired_export' >>"$tmp/lint"
if [ -s "$tmp/lint" ]; then bad "AC19 blood lint"; cat "$tmp/lint"; else ok "AC19 blood lint"; fi
for f in block.blood heap.blood check.blood trace.blood; do
    if [ ! -f "$f" ]; then bad "AC20 $f exists"
    elif sed 's://.*::' "$f" | grep -qw needs; then bad "AC20 $f has no needs clause"
    else ok "AC20 $f has no needs clause"; fi
done
if ls ./*.blood | grep -v '_tests\.blood$' | xargs sed 's://.*::' | grep -q 'std\.Unsafe'; then bad "AC20 no std.Unsafe"; else ok "AC20 no std.Unsafe"; fi

if ! blood build -o "$tmp/heap" >"$tmp/log" 2>&1; then
    bad "AC20 release build"
    cat "$tmp/log"
    exit 1
fi
ok "AC20 release build"

cat >"$tmp/demo.trace" <<'END'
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
END

cat >"$tmp/want" <<'END'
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
END
run "$tmp/demo.trace" --fit first --heap 640 --map
check "F1 a finished trace exits 0" 0 "$status"
prints "F2 the demo trace with first fit"

cat >"$tmp/want" <<'END'
|#######|..............................  a 0 100 -> 16
|#######|##|...........................  a 1 24 -> 144
|#######|##|###|.......................  a 2 40 -> 192
|#######|##|###|##|....................  a 3 24 -> 256
|.......|##|###|##|....................  f 0
|.......|##|...|##|....................  f 2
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
END
run "$tmp/demo.trace" --fit best --heap 640 --map
prints "F2 the demo trace with best fit"

cat >"$tmp/want" <<'END'
|#######|..............................  a 0 100 -> 16
|#######|##|...........................  a 1 24 -> 144
|#######|##|###|.......................  a 2 40 -> 192
|#######|##|###|##|....................  a 3 24 -> 256
|.......|##|###|##|....................  f 0
|.......|##|...|##|....................  f 2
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
END
run "$tmp/demo.trace" --fit next --heap 640 --map
prints "F2 the demo trace with next fit"

cat >"$tmp/want" <<'END'
operations: 10
moved: 0
live blocks: 3
requested bytes: 200
used bytes: 272
free bytes: 3808
free blocks: 3
largest free: 3664
peak requested: 224
high water: 424
utilisation: 52.8%
internal fragmentation: 26.4%
external fragmentation: 3.7%
END
run "$tmp/demo.trace"
prints "F1 the defaults are first fit, 4096 bytes and no map"

# 3000 requests. Every fit must finish, with exactly these results.
awk 'BEGIN {
    x = 7
    for (i = 0; i < 3000; i++) {
        x = (x * 16807) % 2147483647; id = x % 60
        x = (x * 16807) % 2147483647; size = 1 + x % 400
        if (!(id in live)) { print "a", id, size; live[id] = 1 }
        else if (x % 3 == 0) { print "f", id; delete live[id] }
        else print "r", id, size
    }
}' >"$tmp/long.trace"

cat >"$tmp/want" <<'END'
operations: 3000
moved: 493
live blocks: 49
requested bytes: 9434
used bytes: 10592
free bytes: 22160
free blocks: 28
largest free: 16976
peak requested: 12112
high water: 16536
utilisation: 73.2%
internal fragmentation: 10.9%
external fragmentation: 23.3%
END
run "$tmp/long.trace" --fit first --heap 32768
prints "AC18 3000 requests with first fit"

cat >"$tmp/want" <<'END'
operations: 3000
moved: 541
live blocks: 49
requested bytes: 9434
used bytes: 10608
free bytes: 22144
free blocks: 22
largest free: 18336
peak requested: 12112
high water: 16360
utilisation: 74.0%
internal fragmentation: 11.0%
external fragmentation: 17.1%
END
run "$tmp/long.trace" --fit best --heap 32768
prints "AC18 3000 requests with best fit"

cat >"$tmp/want" <<'END'
operations: 3000
moved: 309
live blocks: 49
requested bytes: 9434
used bytes: 10528
free bytes: 22224
free blocks: 37
largest free: 5328
peak requested: 12112
high water: 32728
utilisation: 37.0%
internal fragmentation: 10.3%
external fragmentation: 76.0%
END
run "$tmp/long.trace" --fit next --heap 32768
prints "AC18 3000 requests with next fit"

printf 'a 0 10\n\nb 0 10\n' >"$tmp/bad.trace"
run "$tmp/bad.trace" --heap 640
stops "F3 a syntax error" "line 3: expected \"a ID SIZE\", \"r ID SIZE\" or \"f ID\""

printf 'a 0 10\na 1 1000\n' >"$tmp/bad.trace"
run "$tmp/bad.trace" --heap 640
stops "F3 running out of memory" "line 2: out of memory"

printf 'a 0 10\nf 0\nf 0\n' >"$tmp/bad.trace"
run "$tmp/bad.trace" --heap 640
stops "F3 freeing twice" "line 3: block 0 is not live"

run "$tmp/nowhere.trace"
check "F4 a missing file exits 1" 1 "$status"
if [ -s "$tmp/err" ]; then ok "F4 a missing file is explained"; else bad "F4 a missing file is explained"; fi

refuses "F5 --fit worst" "$tmp/demo.trace" --fit worst
refuses "F5 --heap 0" "$tmp/demo.trace" --heap 0
refuses "F5 --heap 100" "$tmp/demo.trace" --heap 100
refuses "F5 --heap 16777232" "$tmp/demo.trace" --heap 16777232
refuses "F5 --heap abc" "$tmp/demo.trace" --heap abc
refuses "F5 an unknown option" "$tmp/demo.trace" --colour red
refuses "F5 no trace file"
echo
echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
