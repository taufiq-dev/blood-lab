#!/bin/sh
# Part F and AC17 to AC21: the samples, arguments, exit codes, purity and the release build.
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
        if [ -n "$timer" ]; then exec perl -e "$timer" "$real" "$tmp/vmem" "$@"; fi
        exec "$tmp/vmem" "$@"
    ) >"$tmp/out" 2>"$tmp/err"
}
# patient: longer limits, for the run with 20,000 accesses. A slow program can still be correct.
patient() { cpu=60; real=240; }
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
# go ARGS...: runs the program, keeping its output, errors and exit status.
go() {
    program "$@" </dev/null 2>/dev/null
    ended $?
}
# prints NAME ARGS...: the output must equal $tmp/want, with status 0 and no errors.
prints() {
    name=$1
    shift
    go "$@"
    check "$name exits 0" 0 "$status"
    if cmp -s "$tmp/want" "$tmp/out"; then ok "$name output"; else
        bad "$name output"
        diff "$tmp/want" "$tmp/out" | short
    fi
}
says() { if grep -qF -- "$2" "$tmp/out"; then ok "$1"; else bad "$1 (missing: $2)"; fi; }
refuses() {
    name=$1
    shift
    go "$@"
    if [ "$status" -ne 0 ]; then ok "$name exits non-zero"; else bad "$name exits non-zero (got 0)"; fi
    if grep -qE 'blood (trap|crash):' "$tmp/err"; then bad "$name doesn't crash"; else ok "$name doesn't crash"; fi
    if [ -s "$tmp/err" ]; then ok "$name explains on standard error"; else bad "$name explains on standard error"; fi
    if [ -s "$tmp/out" ]; then bad "$name prints nothing on standard output"; else ok "$name prints nothing on standard output"; fi
}

if blood check >"$tmp/log" 2>&1; then ok "AC19 blood check"; else bad "AC19 blood check"; cat "$tmp/log"; fi
# Signatures that only tests call cause `unwired_export` warnings, so skip those.
blood lint >"$tmp/log" 2>&1
grep -vE ': (warning|advice) lint\[' "$tmp/log" | grep -E 'error|rejected' >"$tmp/lint"
# Some warnings name a test and not its file, so look for warnings only in the files that aren't tests.
# Files that aren't part of the package, such as those in hidden folders, are "not found" here. Skip them.
find . -type f -name '*.blood' ! -name '*_tests.blood' ! -path './.blood/*' -exec blood lint {} \; 2>&1 |
    grep ': warning lint\[' | grep -v 'unwired_export' >>"$tmp/lint"
if [ -s "$tmp/lint" ]; then bad "AC19 blood lint"; cat "$tmp/lint"; else ok "AC19 blood lint"; fi
for f in addr memory table policy machine tlb trace; do
    if [ ! -f "$f.blood" ]; then bad "AC20 $f.blood exists"
    elif sed 's://.*::' "$f.blood" | grep -qw needs; then bad "AC20 $f.blood has no needs clause"
    else ok "AC20 $f.blood has no needs clause"; fi
done
# Files that you added yourself.
for f in *.blood; do
    case $f in addr.blood | memory.blood | table.blood | policy.blood | machine.blood | tlb.blood | trace.blood | main.blood | *_tests.blood) continue ;; esac
    if sed 's://.*::' "$f" | grep -qw needs; then bad "AC20 only main.blood has a needs clause ($f has one)"; fi
done

if ! blood build -o "$tmp/vmem" >"$tmp/log" 2>&1; then
    bad "AC21 release build"
    cat "$tmp/log"
    exit 1
fi
ok "AC21 release build"

cat >"$tmp/copy.trace" <<'END'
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
END
cat >"$tmp/want" <<'END'
accesses: 16 (11 reads, 5 writes)
pages: 6  frames: 3  TLB slots: 2

policy  faults  evictions  write-backs  TLB hits  fault rate
FIFO        12          9            3         1       75.0%
LRU         11          8            4         2       68.8%
Clock       13         10            4         2       81.3%
OPT          8          5            2         4       50.0%
END
prints "AC17 copy.trace, 3 frames, 2 slots" "$tmp/copy.trace" --frames 3 --tlb 2
prints "F6 options before the file" --tlb 2 --frames 3 "$tmp/copy.trace"
cat >"$tmp/want" <<'END'
accesses: 16 (11 reads, 5 writes)
pages: 6  frames: 8  TLB slots: 4

policy  faults  evictions  write-backs  TLB hits  fault rate
FIFO         6          0            0         9       37.5%
LRU          6          0            0         9       37.5%
Clock        6          0            0         9       37.5%
OPT          6          0            0         9       37.5%
END
prints "F6 the defaults are 8 frames and 4 slots" "$tmp/copy.trace"
go "$tmp/copy.trace" --frames 1 --tlb 0
check "F6 --frames 1 --tlb 0 is allowed" 0 "$status"
says "F6 --frames 1 --tlb 0" "pages: 6  frames: 1  TLB slots: 0"
go "$tmp/copy.trace" --frames 1024 --tlb 64
check "F6 --frames 1024 --tlb 64 is allowed" 0 "$status"
says "F6 --frames 1024 --tlb 64" "pages: 6  frames: 1024  TLB slots: 64"

# A longer run, 20,000 accesses to 40 pages, to show that the release build copes.
awk 'BEGIN { x = 7; for (i = 0; i < 20000; i++) { x = (x * 1103 + 12345) % 65536
    printf "%s 0x%x\n", (x % 5 == 0 ? "w" : "r"), int(x / 1639) * 4096 } }' >"$tmp/long.trace"
cat >"$tmp/want" <<'END'
accesses: 20000 (15983 reads, 4017 writes)
pages: 40  frames: 16  TLB slots: 8

policy  faults  evictions  write-backs  TLB hits  fault rate
FIFO     11933      11917         3621      3927       59.7%
LRU      12062      12046         3575      3921       60.3%
Clock    11993      11977         3600      3921       60.0%
OPT       6045       6029         2729      4919       30.2%
END
[ -n "$stopped" ] || patient
prints "AC21 a trace of 20,000 accesses" "$tmp/long.trace" --frames 16 --tlb 8
cpu=1
real=20

printf 'r 0x1000\n\nw 4096 1\n' >"$tmp/broken.trace"
refuses "AC18 a bad line" "$tmp/broken.trace"
if grep -qF "broken.trace:3:" "$tmp/err"; then ok "AC18 the message names the file and line"; else bad "AC18 the message names the file and line (wanted broken.trace:3:)"; short <"$tmp/err"; fi
refuses "AC18 a missing file" "$tmp/nothing.trace"
if grep -qF "nothing.trace" "$tmp/err"; then ok "AC18 the message names the missing file"; else bad "AC18 the message names the missing file"; short <"$tmp/err"; fi
printf 'r 0x1000\n\377\376\n' >"$tmp/binary.trace"
refuses "AC18 a file that isn't text" "$tmp/binary.trace"
refuses "AC18 no file"
refuses "AC18 two files" "$tmp/copy.trace" "$tmp/copy.trace"
refuses "AC18 --frames 0" "$tmp/copy.trace" --frames 0
refuses "AC18 --frames 1025" "$tmp/copy.trace" --frames 1025
refuses "AC18 --frames -1" "$tmp/copy.trace" --frames -1
refuses "AC18 --frames many" "$tmp/copy.trace" --frames many
refuses "AC18 --tlb 65" "$tmp/copy.trace" --tlb 65
refuses "AC18 --tlb -1" "$tmp/copy.trace" --tlb -1
refuses "AC18 an unknown option" "$tmp/copy.trace" --colour red

echo
echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
