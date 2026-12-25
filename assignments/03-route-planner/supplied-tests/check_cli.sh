#!/bin/sh
# Part D and the quality criteria: AC24 to AC27. Arguments, exit codes, purity and the release build.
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
        cd "$tmp" || exit
        if [ -n "$timer" ]; then exec perl -e "$timer" "$real" ./routes "$@"; fi
        exec ./routes "$@"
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
# prints NAME FILE: standard output is exactly the contents of FILE.
prints() { if cmp -s "$2" "$tmp/out"; then ok "$1"; else bad "$1"; diff "$2" "$tmp/out" | short; fi; }
explains() { if [ "$(cat "$tmp/err")" = "$2" ]; then ok "$1"; else bad "$1 (wanted: $2, got: $(short <"$tmp/err"))"; fi; }
silent() { if [ -s "$tmp/$2" ]; then bad "$1"; else ok "$1"; fi; }
refuses() {
    name=$1
    shift
    run "$@"
    check "$name exits 2" 2 "$status"
    if [ -s "$tmp/err" ]; then ok "$name explains on standard error"; else bad "$name explains on standard error"; fi
    silent "$name prints nothing on standard output" out
}

if blood check >"$tmp/log" 2>&1; then ok "AC25 blood check"; else bad "AC25 blood check"; cat "$tmp/log"; fi
# The required signatures cause `unwired_export` warnings (only tests call them), so skip those.
blood lint >"$tmp/log" 2>&1
grep -vE ': (warning|advice) lint\[' "$tmp/log" | grep -E 'error|rejected' >"$tmp/lint"
# Some warnings name a test and not its file, so look for warnings only in the files that aren't tests.
# Files that aren't part of the package, such as those in hidden folders, are "not found" here. Skip them.
find . -type f -name '*.blood' ! -name '*_tests.blood' ! -path './.blood/*' -exec blood lint {} \; 2>&1 |
    grep ': warning lint\[' | grep -v 'unwired_export' >>"$tmp/lint"
if [ -s "$tmp/lint" ]; then bad "AC25 blood lint"; cat "$tmp/lint"; else ok "AC25 blood lint"; fi
for f in heap.blood graph.blood grid.blood search.blood; do
    if [ ! -f "$f" ]; then bad "AC26 $f exists"
    elif sed 's://.*::' "$f" | grep -qw needs; then bad "AC26 $f has no needs clause"
    else ok "AC26 $f has no needs clause"; fi
done
: >"$tmp/used"
for f in $(find . -name '*.blood' ! -name '*_tests.blood' ! -path './.blood/*'); do
    sed 's://.*::' "$f" | grep -HnE 'BinaryHeap|BTreeMap|OrderedMap|std\.Unsafe' | sed "s:^[^0-9]*:$f\::" >>"$tmp/used"
done
if [ -s "$tmp/used" ]; then bad "AC26 no ready-made heap or ordered map"; cat "$tmp/used"; else ok "AC26 no ready-made heap or ordered map"; fi

if ! blood build -o "$tmp/routes" >"$tmp/log" 2>&1; then
    bad "AC27 release build"
    cat "$tmp/log"
    exit 1
fi
ok "AC27 release build"

mkdir "$tmp/maps"
cat >"$tmp/maps/river.txt" <<'MAP'
S%..~~...G
.##.~~.%..
.#..~~.%..
.#.%~~..:.
....:..:..
.%%.~~.#..
MAP
printf 'S..#G\n.%%.##\n.....\n' >"$tmp/maps/island.txt"
printf 'S..\n..?\n..G\n' >"$tmp/maps/typo.txt"
printf 'S.G\r\n' >"$tmp/maps/windows.txt"
printf 'S.\377G\n' >"$tmp/maps/binary.txt"
: >"$tmp/maps/empty.txt"

cat >"$tmp/river" <<'MAP'
S%..~~***G
*##.~~*%..
*#..~~*%..
*#.%~~*.:.
*******:..
.%%.~~.#..
MAP
{ echo "Fewest steps: 9"; echo; echo "Dijkstra: cost 18, 17 steps, 48 squares expanded"; cat "$tmp/river"; } >"$tmp/dijkstra"
{ echo "Fewest steps: 9"; echo; echo "A*: cost 18, 17 steps, 25 squares expanded"; cat "$tmp/river"; } >"$tmp/astar"
{ cat "$tmp/dijkstra"; echo; sed 1,2d "$tmp/astar"; } >"$tmp/both"
printf 'Fewest steps: no route\n\nDijkstra: no route, 11 squares expanded\n\nA*: no route, 11 squares expanded\n' >"$tmp/none"

run maps/river.txt
prints "AC24 no option runs both algorithms" "$tmp/both"
check "AC24 a route exits 0" 0 "$status"
silent "AC24 a route leaves standard error empty" err
run --algorithm both maps/river.txt
prints "AC24 --algorithm both" "$tmp/both"
run maps/river.txt --algorithm dijkstra
prints "AC24 --algorithm dijkstra" "$tmp/dijkstra"
run --algorithm astar maps/river.txt
prints "AC24 --algorithm astar" "$tmp/astar"
run maps/windows.txt --algorithm astar
check "AC24 Windows line endings exit 0" 0 "$status"
run maps/island.txt
prints "AC24 no route" "$tmp/none"
check "AC24 no route exits 1" 1 "$status"

run maps/typo.txt
check "AC24 a bad map exits 2" 2 "$status"
explains "AC24 a bad map is explained" "maps/typo.txt: line 2, column 3: unknown square"
silent "AC24 a bad map prints nothing on standard output" out
run maps/empty.txt
explains "AC24 an empty map is explained" "maps/empty.txt: the map is empty"
run maps/nowhere.txt
check "AC24 a missing file exits 2" 2 "$status"
explains "AC24 a missing file is explained" "cannot read maps/nowhere.txt"
run maps/binary.txt
check "AC24 a file that isn't text exits 2" 2 "$status"
explains "AC24 a file that isn't text is explained" "cannot read maps/binary.txt"
run maps
check "AC24 a folder exits 2" 2 "$status"
explains "AC24 a folder is explained" "cannot read maps"

refuses "AC24 no map"
refuses "AC24 two maps" maps/river.txt maps/island.txt
refuses "AC24 --algorithm fast" maps/river.txt --algorithm fast
refuses "AC24 --algorithm with no value" maps/river.txt --algorithm
refuses "AC24 an unknown option" maps/river.txt --colour red

echo
echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
