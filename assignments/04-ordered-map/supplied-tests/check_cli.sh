#!/bin/sh
# Parts D, E and F from outside, and AC20, AC25 to AC27: the release build, exit status, the
# benchmark names, lint, and the rules about what your code may use.
# Run from the project folder:  sh check_cli.sh
# If you leave out Part F:      sh check_cli.sh --skip-delete
set -u
pass=0
fail=0
delete=yes
[ "${1:-}" = "--skip-delete" ] && delete=no
tmp=$(mktemp -d) || exit 1
trap 'rm -rf "$tmp"' EXIT
trap 'exit 1' HUP INT TERM

# Nothing is ok about a program that had to be stopped, even if it printed the right text first.
ok() { if [ -n "$stopped" ]; then bad "$1"; else pass=$((pass + 1)); echo "ok    $1"; fi; }
bad() { fail=$((fail + 1)); echo "FAIL  $1${stopped:+ ($stopped)}"; }
stopped=
check() { if [ "$2" = "$3" ]; then ok "$1"; else bad "$1 (wanted $2, got $(printf '%s\n' "$3" 2>/dev/null | short))"; fi; }

# program ARGS...: runs the program under limits, keeping its output and errors. A program that loops for ever
# reaches $cpu seconds of processor time, or the biggest size allowed for its output: 5 to 10 MB.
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
        { ulimit -S -t "$cpu"; ulimit -S -f 10000; } 2>/dev/null
        if [ -n "$timer" ]; then exec perl -e "$timer" "$real" "$tmp/ordmap" "$@"; fi
        exec "$tmp/ordmap" "$@"
    ) >"$tmp/out" 2>"$tmp/err"
}
# patient: longer limits, for the run with 100,000 keys. A slow program can still be correct.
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
# talk INPUT: runs the program on typed lines, keeping its output and exit status.
talk() {
    { printf "$1" | program; } 2>/dev/null
    ended $?
}
# prints NAME TEXT: the whole output must be exactly TEXT.
prints() {
    printf "$2" >"$tmp/want"
    if cmp -s "$tmp/want" "$tmp/out"; then ok "$1"; else
        bad "$1"
        diff "$tmp/want" "$tmp/out" | short
    fi
}

# ---- Quality ----

if blood check >"$tmp/log" 2>&1; then ok "AC25 blood check"; else bad "AC25 blood check"; cat "$tmp/log"; fi
# The required functions cause `unwired_export` warnings (only tests call them), so skip those.
# Lines marked `advice` are suggestions, so skip those too.
blood lint >"$tmp/log" 2>&1
grep -vE ': (warning|advice) lint\[' "$tmp/log" | grep -E 'error|rejected' >"$tmp/lint"
# Some warnings name a test and not its file, so look for warnings only in the files that aren't tests.
# Files that aren't part of the package, such as those in hidden folders, are "not found" here. Skip them.
find . -type f -name '*.blood' ! -name '*_tests.blood' ! -path './.blood/*' -exec blood lint {} \; 2>&1 |
    grep ': warning lint\[' | grep -v 'unwired_export' >>"$tmp/lint"
if [ -s "$tmp/lint" ]; then bad "AC25 blood lint"; cat "$tmp/lint"; else ok "AC25 blood lint"; fi

for f in tree.blood rules.blood sorted_vec.blood; do
    if [ ! -f "$f" ]; then bad "AC26 $f exists"; continue; fi
    sed 's://.*::' "$f" >"$tmp/code"
    if grep -qw needs "$tmp/code"; then bad "AC26 $f has no needs clause"; else ok "AC26 $f has no needs clause"; fi
    if grep -nE '\b(OrderedMap|SecureMap|BTreeMap|BinaryHeap|Map|Set|Unsafe)\b|\.(sort[a-z_]*|binary_search[a-z_]*|insert_top_k)\b' "$tmp/code" >"$tmp/used"
    then bad "AC26 $f does its own work"; cat "$tmp/used"
    else ok "AC26 $f does its own work"; fi
done

# ---- The release build ----

if ! blood build -o "$tmp/ordmap" >"$tmp/log" 2>&1; then
    bad "AC27 release build"
    cat "$tmp/log"
    exit 1
fi
ok "AC27 release build"

talk 'set 20 twenty\nset 10 ten\nset 30 thirty\nset 20 TWENTY\nget 20\nget 25\nfloor 25\nceiling 25\nrange 10 30\nrange 30 10\nfirst\nlen\ncheck\n'
prints "AC27 the session in the brief" 'added 20\nadded 10\nadded 30\nchanged 20\n20 TWENTY\nnone\n20 TWENTY\n30 thirty\n10 ten\n20 TWENTY\nnone\n10 ten\n3\nok\n'
check "D5 exit status 0 when every line was accepted" 0 "$status"
# If this short session never ends, don't wait long for the others.
endless=$stopped

talk 'set 1 a\nget x\nget 1\n'
prints "D3 a refused line does not stop the shell" 'added 1\nerror: bad key\n1 a\n'
check "D5 exit status 1 when a line was refused" 1 "$status"

talk ''
prints "D4 no input prints nothing" ''
check "D5 exit status 0 for no input" 0 "$status"

awk 'BEGIN { for (i = 1; i <= 100000; i++) print "set", i, "v" i; print "len"; print "check"; print "range 49999 50002" }' >"$tmp/in"
[ -n "$endless" ] || patient
program <"$tmp/in" 2>/dev/null
ended $?
cpu=1
real=20
tail -5 "$tmp/out" >"$tmp/last"
mv "$tmp/last" "$tmp/out"
prints "AC27 100,000 sorted keys through the shell" '100000\nok\n49999 v49999\n50000 v50000\n50001 v50001\n'

if [ "$delete" = yes ]; then
    talk 'set 1 a\nset 2 b\nset 3 c\ndel 2\ndel 2\nrange 0 9\ncheck\n'
    prints "AC24 del" 'added 1\nadded 2\nadded 3\nremoved 2\nnone\n1 a\n3 c\nok\n'
fi

# ---- Benchmarks: that they exist and run. The numbers are for your report. ----

# Building them takes about a minute of processor time on a slow computer, so an endless loop takes longer to
# reach the limit here. Don't start if the short session above never ended.
bench() {
    (
        { ulimit -S -t 180; } 2>/dev/null
        exec env TMPDIR="$tmp" blood bench --samples 1 --min-ms 1 --warmup-ms 1
    ) >"$tmp/log" 2>&1
}
stopped=$endless
: >"$tmp/log"
if [ -n "$endless" ]; then bad "AC20 blood bench runs (not tried)"
elif bench 2>/dev/null; then ok "AC20 blood bench runs"
else
    [ $? -ne 152 ] || stopped="building the benchmarks took more than 180 s of processor time"
    bad "AC20 blood bench runs"
    tail -20 "$tmp/log" | sed 's/killed by signal 24/& (the limit on processor time). Is it in an endless loop?/'
    : >"$tmp/log" # The message can name a benchmark, but none of them has a result.
fi
for map in tree vec; do
    for job in insert get; do
        for size in 100 1000 10000; do
            name="bench_${map}_${job}_${size}"
            if grep -qw "$name" "$tmp/log"; then ok "AC20 $name"; else bad "AC20 $name"; fi
        done
    done
done

echo
echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
