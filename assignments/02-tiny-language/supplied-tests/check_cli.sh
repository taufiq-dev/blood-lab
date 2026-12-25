#!/bin/sh
# Part D and AC17 to AC20: files, options, exit codes, layout and the release build.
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
        if [ -n "$timer" ]; then exec perl -e "$timer" "$real" "$tmp/tiny" "$@"; fi
        exec "$tmp/tiny" "$@"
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
short() { LC_ALL=C cut -c 1-200 | head -n 40; }
# run INPUT ARGS...: runs the program, keeping its output, errors and exit status.
run() {
    input=$1
    shift
    { printf '%s' "$input" | program "$@"; } 2>/dev/null
    ended $?
}
# same NAME STREAM TEXT: the whole stream must be exactly TEXT.
same() {
    printf '%s' "$3" >"$tmp/want"
    if cmp -s "$tmp/want" "$tmp/$2"; then ok "$1"; else
        bad "$1"
        echo "      wanted:"; sed 's/^/        /' "$tmp/want"
        echo "      got:"; short <"$tmp/$2" | LC_ALL=C sed 's/^/        /'
    fi
}
refuses() {
    name=$1
    shift
    run '' "$@"
    check "$name exits 2" 2 "$status"
    if [ -s "$tmp/err" ]; then ok "$name explains on standard error"; else bad "$name explains on standard error"; fi
    same "$name prints nothing on standard output" out ''
}

if blood check >"$tmp/log" 2>&1; then ok "AC18 blood check"; else bad "AC18 blood check"; cat "$tmp/log"; fi
# Functions that only tests call cause `unwired_export` warnings, so skip those.
blood lint >"$tmp/log" 2>&1
grep -vE ': (warning|advice) lint\[' "$tmp/log" | grep -E 'error|rejected' >"$tmp/lint"
# Some warnings name a test and not its file, so look for warnings only in the files that aren't tests.
# Files that aren't part of the package, such as those in hidden folders, are "not found" here. Skip them.
find . -type f -name '*.blood' ! -name '*_tests.blood' ! -path './.blood/*' -exec blood lint {} \; 2>&1 |
    grep ': warning lint\[' | grep -v 'unwired_export' >>"$tmp/lint"
if [ -s "$tmp/lint" ]; then bad "AC18 blood lint"; cat "$tmp/lint"; else ok "AC18 blood lint"; fi
for f in lexer.blood parser.blood; do
    if [ ! -f "$f" ]; then bad "AC19 $f exists"
    elif sed 's://.*::' "$f" | grep -qw needs; then bad "AC19 $f has no needs clause"
    else ok "AC19 $f has no needs clause"; fi
done
if [ ! -f eval.blood ]; then bad "AC19 eval.blood exists"
elif sed 's://.*::' eval.blood | grep -qE 'std\.(sys\.(Stdio|Fs|Env|Host)|os)([^A-Za-z]|$)'; then bad "AC19 eval.blood needs only Output"
else ok "AC19 eval.blood needs only Output"; fi

if ! blood build -o "$tmp/tiny" >"$tmp/log" 2>&1; then
    bad "AC20 release build"
    cat "$tmp/log"
    exit 1
fi
ok "AC20 release build"

cat >"$tmp/sample.tiny" <<'TINY'
// Greatest common divisor, by Euclid's algorithm.
fn gcd(a, b) {
    while b != 0 { let rest = a % b; a = b; b = rest; }
    return a;
}
let n = 1;
while n <= 3 { print gcd(n * 12, 18); n = n + 1; }
if gcd(17, 5) == 1 && !false { print "co" + "prime"; } else if n < 0 { print nil; }
TINY
run '' "$tmp/sample.tiny"
check "AC17 a working file exits 0" 0 "$status"
same "AC17 a working file prints its output" out '6
6
18
coprime
'
same "AC17 a working file reports no errors" err ''

run '' --ast "$tmp/sample.tiny"
check "AC17 --ast exits 0" 0 "$status"
same "AC17 --ast prints the tree" out 'fn gcd(a, b) {
    while (b != 0) {
        let rest = (a % b);
        a = b;
        b = rest;
    }
    return a;
}
let n = 1;
while (n <= 3) {
    print gcd((n * 12), 18);
    n = (n + 1);
}
if ((gcd(17, 5) == 1) && (!false)) {
    print ("co" + "prime");
} else {
    if (n < 0) {
        print nil;
    }
}
'

printf 'print 1;\nprint 1 / 0; print 2;\n' >"$tmp/crash.tiny"
run '' "$tmp/crash.tiny"
check "AC17 a runtime error exits 1" 1 "$status"
same "AC17 output before the error stays" out '1
'
same "AC17 the runtime error is on standard error" err "runtime error at 2:9: division by zero
"
run '' --ast "$tmp/crash.tiny"
check "AC17 --ast doesn't run the program" 0 "$status"

printf 'print 1;\nprint (2;\n' >"$tmp/typo.tiny"
run '' "$tmp/typo.tiny"
check "AC17 a syntax error exits 1" 1 "$status"
same "AC17 a syntax error stops everything" out ''
same "AC17 the syntax error is on standard error" err "syntax error at 2:9: expected ')', found ';'
"
run '' --ast "$tmp/typo.tiny"
check "AC17 --ast with a syntax error exits 1" 1 "$status"
same "AC17 --ast reports the syntax error" err "syntax error at 2:9: expected ')', found ';'
"
run '' --tokens "$tmp/typo.tiny"
check "AC17 --tokens exits 0" 0 "$status"
same "AC17 --tokens prints the tokens" out '1:1 print
1:7 number 1
1:8 ;
2:1 print
2:7 (
2:8 number 2
2:9 ;
3:1 end
'
printf 'let a = "x' >"$tmp/open.tiny"
run '' --tokens "$tmp/open.tiny"
check "AC17 --tokens with a bad token exits 1" 1 "$status"
same "AC17 --tokens reports the bad token" err 'syntax error at 1:9: unterminated string
'

printf 'fn f(n) { return f(n + 1); }\nprint f(0);\n' >"$tmp/deep.tiny"
run '' "$tmp/deep.tiny"
check "AC17 endless recursion exits 1" 1 "$status"
same "AC17 endless recursion is reported" err "runtime error at 1:18: too many nested calls
"
: >"$tmp/empty.tiny"
run '' "$tmp/empty.tiny"
check "AC17 an empty file exits 0" 0 "$status"

run '' "$tmp/missing.tiny"
check "AC17 a missing file exits 2" 2 "$status"
same "AC17 a missing file is named" err "cannot read '$tmp/missing.tiny'
"
printf 'print \377;' >"$tmp/bytes.tiny"
run '' "$tmp/bytes.tiny"
check "AC17 a file that isn't UTF-8 exits 2" 2 "$status"
same "AC17 a file that isn't UTF-8 is named" err "cannot read '$tmp/bytes.tiny'
"
refuses "AC17 an unknown option" --colour "$tmp/sample.tiny"
refuses "AC17 --ast without a file" --ast
refuses "AC17 two files" "$tmp/sample.tiny" "$tmp/crash.tiny"

run 'let x = 6;
print x * 7;
print z;
quit
'
check "AC16 the prompt exits 0, even after an error" 0 "$status"
same "AC16 the prompt's output" out 'tiny> tiny> 42
tiny> tiny> '
same "AC16 the prompt's errors" err "runtime error at 1:7: unknown name 'z'
"

echo
echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
