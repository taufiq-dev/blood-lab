#!/bin/sh
# Part E, AC18 to AC22: the built program, files that outlive it, and the layout of the project.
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
# reaches $cpu seconds of processor time, or the biggest size allowed for a file: 10 to 20 MB, and 50 to 100 MB in the big loads.
# On a Mac, a loop that only makes short system calls, such as reading at the end of a file, never reaches the
# limit on processor time, and a program that waits uses none. So there is a limit of $real seconds too.
# `timer` sets it, if there is a Perl that works.
cpu=5
real=20
blocks=20000
timer='$SIG{ALRM} = "DEFAULT"; alarm shift; exec { $ARGV[0] } @ARGV; exit 127'
export PERL_BADLANG=0
if ! out=$(perl -e "$timer" 5 true </dev/null 2>&1) || [ -n "$out" ]; then timer=; fi
program() {
    (
        { ulimit -S -t "$cpu"; ulimit -S -f "$blocks"; } 2>/dev/null
        if [ -n "$timer" ]; then exec perl -e "$timer" "$real" "$tmp/pagedb" "$@"; fi
        exec "$tmp/pagedb" "$@"
    ) >"$tmp/out" 2>"$tmp/err"
}
# patient: longer limits, for the big loads. A slow program can still be correct.
patient() { cpu=60; real=240; blocks=100000; }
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
# db ARGS...: runs the program, keeping its output, errors and exit status.
db() {
    program "$@" </dev/null 2>/dev/null
    ended $?
}
# expect NAME STATUS OUTPUT ARGS...: OUTPUT is the whole standard output, one line.
expect() {
    name=$1
    want=$2
    text=$3
    shift 3
    db "$@"
    check "$name status" "$want" "$status"
    check "$name output" "$text" "$(cat "$tmp/out")"
}
# refuses NAME STATUS TEXT ARGS...: TEXT must be on standard error, and standard output empty.
refuses() {
    name=$1
    want=$2
    text=$3
    shift 3
    db "$@"
    check "$name status" "$want" "$status"
    if grep -qF -- "$text" "$tmp/err"; then ok "$name message"; else bad "$name message (missing: $text)"; fi
    if [ -s "$tmp/out" ]; then bad "$name prints nothing on standard output"; else ok "$name prints nothing on standard output"; fi
}

if blood check >"$tmp/log" 2>&1; then ok "AC20 blood check"; else bad "AC20 blood check"; cat "$tmp/log"; fi
# The required signatures cause `unwired_export` warnings (only tests call them), so skip those.
blood lint >"$tmp/log" 2>&1
grep -vE ': (warning|advice) lint\[' "$tmp/log" | grep -E 'error|rejected' >"$tmp/lint"
# Some warnings name a test and not its file, so look for warnings only in the files that aren't tests.
# Files that aren't part of the package, such as those in hidden folders, are "not found" here. Skip them.
find . -type f -name '*.blood' ! -name '*_tests.blood' ! -path './.blood/*' -exec blood lint {} \; 2>&1 |
    grep ': warning lint\[' | grep -v 'unwired_export' >>"$tmp/lint"
if [ -s "$tmp/lint" ]; then bad "AC20 blood lint"; cat "$tmp/lint"; else ok "AC20 blood lint"; fi
if [ ! -f node.blood ]; then bad "AC21 node.blood exists"
elif sed 's://.*::' node.blood | grep -qw needs; then bad "AC21 node.blood has no needs clause"
else ok "AC21 node.blood has no needs clause"; fi
for f in *.blood; do
    case $f in package.blood | main.blood | commands.blood | *_tests.blood) continue ;; esac
    if sed 's://.*::' "$f" | grep -q 'Stdio'; then bad "AC21 $f doesn't use Stdio"; else ok "AC21 $f doesn't use Stdio"; fi
done

if ! blood build -o "$tmp/pagedb" >"$tmp/log" 2>&1; then
    bad "AC22 release build"
    cat "$tmp/log"
    exit 1
fi
ok "AC22 release build"

zoo=$tmp/zoo.pdb
expect "AC18 put" 0 "inserted" "$zoo" put 7 seven
expect "AC18 put with spaces" 0 "inserted" "$zoo" put 12 "a dozen"
expect "AC18 put again" 0 "updated" "$zoo" put 7 sieben
expect "AC18 get in a new process" 0 "a dozen" "$zoo" get 12
expect "AC18 delete" 0 "deleted" "$zoo" delete 12
refuses "AC18 get a missing key" 1 "not found" "$zoo" get 12
expect "AC18 scan" 0 "7 sieben" "$zoo" scan
stopped= # The next two checks look at the file, not at the last run.
check "AC1 the file starts with BLOODPDB" "BLOODPDB" "$(head -c 8 "$zoo")"
check "AC1 the file is two pages long" 8192 "$(($(cat "$zoo" 2>/dev/null | wc -c)))"

refuses "AC19 no arguments" 2 "usage: pagedb FILE put KEY VALUE"
refuses "AC19 an unknown command" 2 "usage: pagedb FILE put KEY VALUE" "$zoo" fly
refuses "AC19 a key that isn't a number" 2 "usage: pagedb FILE put KEY VALUE" "$zoo" get seven
refuses "AC19 a missing file" 1 "error: $tmp/none.pdb: no such file" "$tmp/none.pdb" get 7
if [ -e "$tmp/none.pdb" ]; then bad "AC19 get creates no file"; else ok "AC19 get creates no file"; fi
echo "not a database, just a long line of text" >"$tmp/text"
head -c 9000 /dev/zero >>"$tmp/text"
refuses "AC19 a text file" 1 "error: $tmp/text: not a pagedb file" "$tmp/text" stats

# load NAME LINES SHAPE: loads the lines on standard input into a new file and checks its shape.
load() {
    rm -f "$tmp/big.pdb"
    [ -n "$endless" ] || patient
    program "$tmp/big.pdb" load <"$tmp/lines" 2>/dev/null
    ended $?
    endless=$stopped
    cpu=5
    real=20
    blocks=20000
    check "$1 loads" "loaded $2" "$(cat "$tmp/out")"
    db "$tmp/big.pdb" stats
    check "$1 shape" "$3" "$(tr '\n' ' ' <"$tmp/out")"
    expect "$1 check" 0 "ok" "$tmp/big.pdb" check
    db "$tmp/big.pdb" scan
    if sort -n "$tmp/lines" | cmp -s - "$tmp/out"; then ok "$1 scan"; else bad "$1 scan"; fi
}
# If loading one line never ends, don't wait long for the big loads.
echo "1 one" >"$tmp/lines"
program "$tmp/one.pdb" load <"$tmp/lines" 2>/dev/null
ended $?
endless=$stopped
[ -z "$endless" ] || bad "AC22 loading one line"
awk 'BEGIN { for (i = 1; i <= 20000; i++) print i, "value-" i }' >"$tmp/lines"
load "AC22 20000 keys going up" 20000 "keys 20000 height 3 pages 631 "
awk 'BEGIN { for (i = 20000; i >= 1; i--) print i, "value-" i }' >"$tmp/lines"
load "AC22 20000 keys going down" 20000 "keys 20000 height 3 pages 631 "
awk 'BEGIN { for (i = 1; i <= 10000; i++) print i * 7919 % 10007, "value-" i }' >"$tmp/lines"
load "AC22 10000 scattered keys" 10000 "keys 10000 height 3 pages 258 "

printf '1 one\n2 \377\n3 three\n' >"$tmp/lines"
program "$tmp/bytes.pdb" load <"$tmp/lines" 2>/dev/null
ended $?
check "E3 a line that isn't UTF-8 status" 1 "$status"
check "E3 a line that isn't UTF-8 message" "error: line 2: expected KEY VALUE" "$(cat "$tmp/err")"
expect "E3 the lines before it are kept" 0 "1 one" "$tmp/bytes.pdb" scan

head -c 500000 "$tmp/big.pdb" >"$tmp/cut.pdb"
refuses "AC19 a truncated file" 1 "error: $tmp/cut.pdb: file is too short" "$tmp/cut.pdb" get 7

echo
echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
