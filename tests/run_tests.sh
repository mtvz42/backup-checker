#!/usr/bin/env bash
# =============================================================================
#  tests/run_tests.sh - tests for check_backup.py and check_backup.sh
#
#  Builds test folders, runs BOTH implementations on each scenario and checks
#  that:
#    - the exit status is the expected one;
#    - the output contains the expected lines;
#    - the Python and Bash outputs (and CSV reports) are byte-for-byte identical.
#
#  Usage:  tests/run_tests.sh            (PYTHON=python3.12 tests/run_tests.sh)
# =============================================================================

set -u
cd "$(dirname "$0")/.." || exit 2
ROOT=$(pwd)
PY=${PYTHON:-python3}
T=$(mktemp -d 2>/dev/null || mktemp -d -t cbtest) || exit 2
trap 'chmod -R u+rwx "$T" 2>/dev/null; rm -rf "$T"' EXIT

PASS=0
FAIL=0
ok()  { PASS=$((PASS + 1)); printf '  ok    %s\n' "$1"; }
bad() { FAIL=$((FAIL + 1)); printf '  FAIL  %s\n' "$1"; }

# file PATH CONTENT [TIMESTAMP as [[CC]YY]MMDDhhmm[.SS]]
file() {
    mkdir -p "$(dirname "$1")"
    printf '%s' "$2" > "$1"
    touch -t "${3:-202601011200.00}" "$1"
}

# Fixture: SRC and BAK with one example of every case
make_fixture() {
    local s=$1 b=$2
    mkdir -p "$s" "$b"
    file "$s/same.txt"            "identical"
    file "$b/same.txt"            "identical"
    file "$s/new.txt"             "only in source"
    file "$s/sub dir/deep/new2.bin" "0123456789012345678901234567890123456789"
    file "$s/size.txt"            "longer in the source"
    file "$b/size.txt"            "shorter"
    file "$s/edited.txt"          "AAAA"  202601011300.00     # same size, other content, newer
    file "$b/edited.txt"          "BBBB"  202601011200.00
    file "$s/touched.txt"         "same"  202601011300.00     # same content, newer
    file "$b/touched.txt"         "same"  202601011200.00
    file "$s/backup_newer.txt"    "xx"    202601011200.00
    file "$b/backup_newer.txt"    "xx"    202601021200.00
    file "$s/fat_rounding.txt"    "fat"   202601011200.01     # 1 s apart: within tolerance
    file "$b/fat_rounding.txt"    "fat"   202601011200.02
    file "$s/comma, \"quoted\".txt" "csv"
    file "$s/case.txt"            "case"
    file "$b/CASE.txt"            "case"
    file "$s/$(printf 'caf\303\251.txt')"  "nfc vs nfd"       # é precomposed
    file "$b/$(printf 'cafe\314\201.txt')" "nfc vs nfd"       # e + combining accent
    file "$b/old/gone.txt"        "only in backup"
    file "$s/Thumbs.db"           "excluded by default"
    file "$s/\$RECYCLE.BIN/x.txt" "excluded by default"
    file "$s/.DS_Store"           "excluded by default"
    mkdir -p "$s/empty folder"
}

# run NAME EXPECTED_EXIT ARGS...   runs both implementations from $T/py and $T/sh
run() {
    local name=$1 want=$2 rc_py rc_sh
    shift 2
    mkdir -p "$T/py" "$T/sh"
    rm -f "$T/py/report.csv" "$T/sh/report.csv"
    ( cd "$T/py" && "$PY" "$ROOT/check_backup.py" "$@" > "$T/$name.py.out" 2> "$T/$name.py.err" < /dev/null )
    rc_py=$?
    ( cd "$T/sh" && bash "$ROOT/check_backup.sh" "$@" > "$T/$name.sh.out" 2> "$T/$name.sh.err" < /dev/null )
    rc_sh=$?
    if [ "$rc_py" = "$want" ] && [ "$rc_sh" = "$want" ]; then
        ok "$name: exit status $want"
    else
        bad "$name: exit status python=$rc_py bash=$rc_sh, expected $want"
        sed 's/^/        py: /' "$T/$name.py.err"; sed 's/^/        sh: /' "$T/$name.sh.err"
    fi
    same "$name"
}

# same NAME: Python and Bash outputs (and reports) must be identical
same() {
    if cmp -s "$T/$1.py.out" "$T/$1.sh.out"; then
        ok "$1: identical output"
    else
        bad "$1: outputs differ"
        diff "$T/$1.py.out" "$T/$1.sh.out" | sed 's/^/        /'
    fi
    if [ -f "$T/py/report.csv" ] || [ -f "$T/sh/report.csv" ]; then
        if cmp -s "$T/py/report.csv" "$T/sh/report.csv"; then
            ok "$1: identical CSV report"
            cp "$T/py/report.csv" "$T/$1.csv"
        else
            bad "$1: CSV reports differ"
            diff "$T/py/report.csv" "$T/sh/report.csv" | sed 's/^/        /'
        fi
    fi
}

# expect NAME TEXT      the output of NAME contains the line TEXT
expect() {
    if grep -qxF -- "$2" "$T/$1.py.out"; then ok "$1: has '$2'"; else bad "$1: missing '$2'"; fi
}
# reject NAME TEXT      the output of NAME does not contain TEXT
reject() {
    if grep -qF -- "$2" "$T/$1.py.out"; then bad "$1: should not contain '$2'"; else ok "$1: no '$2'"; fi
}
# expect_err NAME TEXT  stderr of both versions contains TEXT
expect_err() {
    if grep -qF -- "$2" "$T/$1.py.err" && grep -qF -- "$2" "$T/$1.sh.err"; then
        ok "$1: error '$2'"
    else
        bad "$1: error '$2' not printed by both versions"
    fi
}

S="$T/src"
B="$T/bak"
make_fixture "$S" "$B"

echo "== basic comparison (case-sensitive)"
run basic 1 "$S" "$B" --case-sensitive
expect basic "  + new.txt (14 B)"
expect basic "  + sub dir/deep/new2.bin (40 B)"
expect basic '  + comma, "quoted".txt (3 B)'
expect basic "  + case.txt (4 B)"
expect basic "  - CASE.txt (4 B)"
expect basic "  - old/gone.txt (14 B)"
expect basic "  ~ size.txt  [size differs]  source 20 B | backup 7 B"
expect basic "  ~ edited.txt  [same size, source newer]  source 4 B | backup 4 B"
expect basic "  ~ touched.txt  [same size, source newer]  source 4 B | backup 4 B"
expect basic "  ~ backup_newer.txt  [same size, backup newer (!)]  source 2 B | backup 2 B"
expect basic "  Identical:          3"
expect basic "  Total in source:    11"
expect basic "  Total in backup:    9"
reject basic "fat_rounding"
reject basic "caf"
reject basic "Thumbs.db"
reject basic "RECYCLE"
reject basic ".DS_Store"

echo "== --ignore-case"
run ignorecase 1 "$S" "$B" --ignore-case
expect ignorecase "  Identical:          4"
reject ignorecase "case.txt"

echo "== --content"
run content 1 "$S" "$B" --case-sensitive --content
expect content "  ~ edited.txt  [content differs]  source 4 B | backup 4 B"
reject content "touched.txt"
reject content "backup_newer.txt"
expect content "  Identical:          5"

echo "== --tolerance"
run tolerance 1 "$S" "$B" --case-sensitive --tolerance 86400
reject tolerance "edited.txt"
reject tolerance "backup_newer.txt"
run tolerance0 1 "$S" "$B" --case-sensitive --tolerance 0
expect tolerance0 "  ~ fat_rounding.txt  [same size, backup newer (!)]  source 3 B | backup 3 B"

echo "== --exclude and --no-default-excludes"
run exclude 1 "$S" "$B" --case-sensitive --exclude "*.bin" --exclude old --exclude "comma*"
reject exclude "new2.bin"
reject exclude "gone.txt"
reject exclude "comma"
run noexcl 1 "$S" "$B" --case-sensitive --no-default-excludes
expect noexcl "  + Thumbs.db (19 B)"
expect noexcl "  + \$RECYCLE.BIN/x.txt (19 B)"
expect noexcl "  + .DS_Store (19 B)"

echo "== --max-lines"
run maxlines 1 "$S" "$B" --case-sensitive --max-lines 2
expect maxlines "  ... and 2 more (use --report for the full list)"
[ "$(grep -c '^  \.\.\. and 2 more' "$T/maxlines.py.out")" = 2 ] \
    && ok "maxlines: two truncated sections" || bad "maxlines: two truncated sections"

echo "== --report"
run report 1 "$S" "$B" --case-sensitive --content --report report.csv
expect report "Report written to: report.csv"
if [ -f "$T/report.csv" ]; then
    [ "$(head -c 3 "$T/report.csv" | od -An -tx1 | tr -d ' ')" = efbbbf ] \
        && ok "report: UTF-8 BOM" || bad "report: UTF-8 BOM"
    grep -q 'status,path,source_size,backup_size,note$' "$T/report.csv" \
        && ok "report: header" || bad "report: header"
    grep -qxF 'new,"comma, ""quoted"".txt",3,,' "$T/report.csv" \
        && ok "report: CSV quoting" || bad "report: CSV quoting"
    grep -qxF 'modified,edited.txt,4,4,content differs' "$T/report.csv" \
        && ok "report: modified row" || bad "report: modified row"
    grep -qxF 'only_in_backup,old/gone.txt,,14,' "$T/report.csv" \
        && ok "report: only_in_backup row" || bad "report: only_in_backup row"
fi

echo "== up-to-date backup"
mkdir -p "$T/copy"
cp -Rp "$S/." "$T/copy/"
run uptodate 0 "$S" "$T/copy"
expect uptodate "Backup is up to date."
expect uptodate "  Data to copy:       0 B"

echo "== empty backup"
mkdir -p "$T/empty"
run empty 1 "$S" "$T/empty" --case-sensitive
expect empty "  Total in backup:    0"
expect empty "  To copy (new):      11"

echo "== duplicate names when ignoring case"
file "$T/dup/Photo.jpg" "a"
file "$T/dup/photo.jpg" "b"
mkdir -p "$T/dupbak"
run dupcase 1 "$T/dup" "$T/dupbak" --ignore-case
expect dupcase "  ! [source] photo.jpg: skipped, same name as Photo.jpg (ignoring case)"
expect dupcase "  Total in source:    1"

echo "== large sizes"
mkdir -p "$T/big" "$T/bigbak"
dd if=/dev/null of="$T/big/disk.img" bs=1048576 seek=5000 2>/dev/null
run big 1 "$T/big" "$T/bigbak"
expect big "  + disk.img (4.88 GB)"

echo "== unreadable folder"
if [ "$(id -u)" = 0 ]; then
    echo "  skip  running as root: permissions are not enforced"
else
    file "$T/locked/ok.txt" "x"
    file "$T/locked/secret/hidden.txt" "x"
    mkdir -p "$T/lockedbak"
    chmod 000 "$T/locked/secret"
    run unreadable 1 "$T/locked" "$T/lockedbak"
    expect unreadable "  ! [source] secret: Permission denied"
    chmod 755 "$T/locked/secret"
fi

echo "== interactive mode"
for impl in py sh; do
    if [ $impl = py ]; then cmd=("$PY" "$ROOT/check_backup.py"); else cmd=(bash "$ROOT/check_backup.sh"); fi
    ( cd "$T" && printf '%s\n' " \"src\" " "'bak'" | "${cmd[@]}" --case-sensitive > "$T/interactive.$impl.out" 2>&1 )
    echo $? > "$T/interactive.$impl.rc"
done
[ "$(cat "$T/interactive.py.rc")" = 1 ] && [ "$(cat "$T/interactive.sh.rc")" = 1 ] \
    && ok "interactive: exit status 1" || bad "interactive: exit status"
same interactive
expect interactive "  Source: src"
for impl in py sh; do
    if [ $impl = py ]; then cmd=("$PY" "$ROOT/check_backup.py"); else cmd=(bash "$ROOT/check_backup.sh"); fi
    ( cd "$T" && printf '%s\n' 'src/sub\ dir ' "$T/empty" | "${cmd[@]}" > "$T/dragged.$impl.out" 2>&1 )
done
same dragged
expect dragged "  Source: src/sub dir"

echo "== invalid arguments"
run missing 2 "$T/nope" "$B"
expect_err missing "source folder '$T/nope' does not exist or is not a folder."
run samefolder 2 "$S" "$S/"
expect_err samefolder "source and backup are the same folder."
run nested 2 "$S" "$S/sub dir"
expect_err nested "one folder is inside the other."
run nested2 2 "$S/sub dir" "$S"
expect_err nested2 "one folder is inside the other."
( cd "$T" && printf '' | "$PY" "$ROOT/check_backup.py" > /dev/null 2>&1 ); a=$?
( cd "$T" && printf '' | bash "$ROOT/check_backup.sh" > /dev/null 2>&1 ); b=$?
[ $a = 2 ] && [ $b = 2 ] && ok "no input: exit status 2" || bad "no input: python=$a bash=$b"
for args in "--tolerance -1" "--max-lines x" "--ignore-case --case-sensitive" "--bogus"; do
    # shellcheck disable=SC2086
    ( "$PY" "$ROOT/check_backup.py" $args "$S" "$B" > /dev/null 2>&1 ); a=$?
    # shellcheck disable=SC2086
    ( bash "$ROOT/check_backup.sh" $args "$S" "$B" > /dev/null 2>&1 ); b=$?
    [ $a = 2 ] && [ $b = 2 ] && ok "rejects $args" || bad "rejects $args: python=$a bash=$b"
done

echo
echo "Passed: $PASS   Failed: $FAIL"
[ "$FAIL" = 0 ]
