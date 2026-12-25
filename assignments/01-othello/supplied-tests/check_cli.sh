#!/bin/sh
# Part D, AC14 to AC16 and the messages in section 5: arguments, exit codes, purity and the release build.
# Run from the project folder: sh check_cli.sh
set -u
pass=0
fail=0
tmp=$(mktemp -d) || exit 1
trap 'rm -rf "$tmp"' EXIT
trap 'exit 1' HUP INT TERM

ok() { pass=$((pass + 1)); echo "ok    $1"; }
bad() { fail=$((fail + 1)); echo "FAIL  $1"; }
check() { if [ "$2" = "$3" ]; then ok "$1"; else bad "$1 (wanted $2, got $3)"; fi; }

# play INPUT ARGS...: runs the program, keeping its output, errors and exit status. A program that loops
# for ever runs into a limit: 5 seconds of processor time, or 1 to 2 MB of output. On a Mac, a loop that
# only makes short system calls, such as reading at the end of the input, never reaches the limit on
# processor time, and a program that waits uses none. So there is a limit of 30 seconds too. `timer` sets
# it, if there is a Perl that works.
# `problem` says what went wrong if the program crashed or never stopped. Otherwise it's empty.
endless="the program had to be stopped. Is it in an endless loop, waiting, or very slow?"
timer='$SIG{ALRM} = "DEFAULT"; alarm shift; exec { $ARGV[0] } @ARGV; exit 127'
export PERL_BADLANG=0
if ! out=$(perl -e "$timer" 5 true </dev/null 2>&1) || [ -n "$out" ]; then timer=; fi
play() {
    input=$1
    shift
    {
        printf "$input" | (
            { ulimit -S -t 5; ulimit -S -f 2000; } 2>/dev/null
            if [ -n "$timer" ]; then exec perl -e "$timer" 30 "$tmp/play" "$@"; fi
            exec "$tmp/play" "$@"
        ) >"$tmp/out" 2>"$tmp/err"
    } 2>/dev/null
    status=$?
    problem=$(grep -E 'blood (trap|crash):' "$tmp/err" | head -n 1)
    # 128 plus the number of the signal that each limit sends
    case $status in 142 | 152 | 153) problem=$endless ;; esac
    # What you type isn't in the output, so the text after a prompt follows on the same line. Split it off.
    # But whoever was just asked can't be the one who passes or plays next, so leave such a line whole.
    LC_ALL=C awk '
        !/Black \(X\) to move: ?Black|White \(O\) to move: ?White/ { gsub(/ to move: ?/, " to move:\n") }
        { print }' "$tmp/out" >"$tmp/lines"
}
# says NAME LINE: the program ended normally, and LINE is a whole line of its output.
says() {
    if [ -n "$problem" ]; then bad "$1 ($problem)"
    elif [ "$status" -ne 0 ]; then bad "$1 (wanted exit status 0, got $status)"
    elif grep -qxF -- "$2" "$tmp/lines"; then ok "$1"
    elif grep -qF -- "$2" "$tmp/lines"; then
        bad "$1 (wanted the line: $2)"
        # cat -v makes characters such as a carriage return visible.
        grep -F -- "$2" "$tmp/lines" | head -n 1 | cat -v | sed 's/.*/      got the line: [&]/'
    else bad "$1 (missing: $2)"; fi
}
exits_0() { if [ -n "$problem" ]; then bad "$1 ($problem)"; else check "$1" 0 "$status"; fi; }
# helps OPTION: the lines on standard error that could help. An error that `main` doesn't handle is printed
# as "blood failure: ...". That helps only if it names the option or the allowed values, or shows the usage.
# The second `sed` drops an empty usage and splits names such as BadDepth and bad_depth into words.
helps() {
    grep -v '^blood failure:' "$tmp/err"
    sed -n 's/^blood failure://p' "$tmp/err" |
        sed 's/usage: ,//; s/\([a-z]\)\([A-Z]\)/\1 \2/g; s/_/ /g' |
        grep -iwE -- "usage|ai|both|depth|8|$1"
}
refuses() {
    name=$1
    shift
    play 'quit\n' "$@"
    if [ "$problem" = "$endless" ]; then bad "$name exits non-zero ($problem)"
    elif [ "$status" -ne 0 ]; then ok "$name exits non-zero"
    else bad "$name exits non-zero (got 0)"; fi
    if [ -n "$problem" ]; then bad "$name explains on standard error ($problem)"
    elif helps "${1#--}" | grep -q .; then ok "$name explains on standard error"
    else bad "$name explains on standard error (got: $(head -n 1 "$tmp/err"))"; fi
    if grep -qF "to move:" "$tmp/out"; then bad "$name doesn't start a game"; else ok "$name doesn't start a game"; fi
}

if blood check >"$tmp/log" 2>&1; then ok "AC14 blood check"; else bad "AC14 blood check"; cat "$tmp/log"; fi
blood lint >"$tmp/log" 2>&1
status=$?
# Lint exits with 1 when it has something to say. Warnings and advice are allowed, but errors aren't.
grep -vE ': (warning|advice) lint\[' "$tmp/log" | grep -E 'error|rejected' >"$tmp/lint"
if [ "$status" -gt 1 ] || [ -s "$tmp/lint" ]; then bad "AC14 blood lint"; cat "$tmp/lint"; else ok "AC14 blood lint"; fi
# Show the warnings, but don't count them. The required signatures cause `unwired_export` warnings
# (only tests call them), so leave those out, and also lines that start with a test file's name.
grep ': warning lint\[' "$tmp/log" | grep -vE 'unwired_export|^[^:]*_tests\.blood:' | sed 's/^/note  /'
for f in board.blood ai.blood; do
    if [ ! -f "$f" ]; then bad "AC15 $f exists"
    elif sed 's://.*::' "$f" | grep -qw needs; then bad "AC15 $f has no needs clause"
    else ok "AC15 $f has no needs clause"; fi
done

if ! blood build -o "$tmp/play" >"$tmp/log" 2>&1; then
    bad "AC16 release build"
    cat "$tmp/log"
    exit 1
fi
ok "AC16 release build"

play 'd3\nc3\nf5\nf4\nf3\nd2\nd1\ne3\nb3\n'
exits_0 "D4 a finished game exits 0"
says "AC16 the release build finishes a game" "Game over: Black wins 13-0."
play 'quit\n'
exits_0 "D4 quit exits 0"
says "D1 no arguments means two humans" "Black (X) to move:"
play ''
exits_0 "D4 end of input exits 0"
play 'z9\na1\nquit\n'
says "C2 input that isn't a square" "Enter a square such as d3, or quit."
says "C2 an illegal move" "a1 is not a legal move."
says "C4 quit" "Game abandoned."
play 'c4\nc3\ne6\nb4\na4\na5\nc2\na3\n'
says "C3 a forced pass" "Black (X) has no legal move and passes."
draw="d3 c5 f6 e3 f3 g7 c6 f2 e6 c3 b5 f5 g5 g6 g4 g3 e2 f4 b3 a3 h2 h3 h8 e7 d6 f1 b2 b7 d7 d8 b4 h1 e1 c1 c2 a5 a1 b1
    a4 d2 h5 b6 f7 h6 h7 d1 a2 g8 f8 e8 a7 c4 c8 a6 c7 a8 h4 b8 g1 g2"
play "$(printf '%s\\n' $draw)"
says "C5 a draw" "Game over: draw 32-32."
play 'd3\nquit\n' --ai none
says "D1 --ai none" "White (O) to move:"
# White answers c4 with g6 only at depth 4, and only if a person plays Black.
play 'd3\nf5\nc4\nquit\n' --ai white
says "D1 --ai white" "White (O) plays g6."
play 'd3\nquit\n' --ai white --depth 3
says "D2 --depth changes the computer's choice" "White (O) plays c5."
# Black answers e3 with f2. At depth 2, the computer never plays f2 against itself.
play 'e3\nquit\n' --ai black --depth 2
says "D1 --ai black" "Black (X) plays f2."
play '' --ai both --depth 1
exits_0 "D4 --ai both exits 0"
says "D1 --ai both --depth 1" "Game over: White wins 45-19."
play '' --ai both --depth 3
says "D1 --ai both --depth 3" "Game over: Black wins 46-18."
play '' --ai both
says "D2 --depth defaults to 4" "Game over: White wins 46-18."
play 'quit\n' --depth 8
exits_0 "D2 --depth 8 is allowed"

refuses "D3 --ai purple" --ai purple
refuses "D3 --depth 0" --depth 0
refuses "D3 --depth 9" --depth 9
refuses "D3 --depth abc" --depth abc
refuses "D3 --depth -1" --depth -1
refuses "D3 an unknown option" --colour red

echo
echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
