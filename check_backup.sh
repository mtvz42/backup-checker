#!/usr/bin/env bash
# =============================================================================
#  check_backup.sh - compare a source folder with its backup.
#
#  Lists the files that must be copied (only in the source), the files that
#  must be updated (changed since the last backup) and the files that exist
#  only in the backup. It only reads: nothing is ever copied, moved or deleted.
#
#      ./check_backup.sh                      # asks for the two folders
#      ./check_backup.sh SOURCE BACKUP
#      ./check_backup.sh SOURCE BACKUP --content --report diff.csv
#
#  Exit status: 0 = backup up to date, 1 = differences or read errors found,
#  2 = invalid arguments.
#
#  Same options and same output as check_backup.py.
#  Runs on bash >= 3.2 (Linux, macOS, Windows via Git Bash or WSL) with the
#  standard find, stat, sort, awk, cmp and xargs (GNU or BSD).
#  perl is optional: it is used to normalise Unicode names (NFC) and for
#  case-insensitive comparison of non-ASCII names.
# =============================================================================

set -u

VERSION="1.0.0"
US=$'\037'            # field separator used in the temporary lists

# System files and folders that are skipped unless --no-default-excludes
DEFAULT_EXCLUDES=("Thumbs.db" "desktop.ini" ".DS_Store" "._*"
    '$RECYCLE.BIN' "System Volume Information" ".Spotlight-V100"
    ".Trashes" ".fseventsd")

LINE="======================================================================"
RULE="----------------------------------------------------------------------"

usage() {
    cat <<'EOF'
usage: check_backup.sh [options] [source] [backup]

Compare a source folder with its backup and list what must be copied or
updated. Read-only: nothing is ever modified.

positional arguments:
  source                 folder to back up (asked if omitted)
  backup                 backup folder (asked if omitted)

options:
  -h, --help             show this help message and exit
  --content              compare the contents of files with the same size,
                         byte by byte (slower, ignores modification times)
  --tolerance SEC        maximum difference between modification times, in
                         seconds (default: 2)
  --ignore-case          treat 'Photo.jpg' and 'photo.jpg' as the same file
                         (default on Windows and macOS)
  --case-sensitive       treat 'Photo.jpg' and 'photo.jpg' as different files
                         (default on Linux)
  --exclude PATTERN      skip files and folders whose name matches PATTERN,
                         e.g. '*.tmp' (repeatable)
  --no-default-excludes  do not skip Thumbs.db, desktop.ini, .DS_Store,
                         $RECYCLE.BIN, ...
  --report FILE          write the full list to a CSV file
  --max-lines N          maximum lines shown per section (default: 50)
  --version              show program's version number and exit
EOF
}

die() { printf 'Error: %s\n' "$1" >&2; exit 2; }

is_uint() { case $1 in ''|*[!0-9]*) return 1 ;; esac; return 0; }

# ---------------------------------------------------------------- arguments
CONTENT=0
TOLERANCE=2
IGNORE_CASE=""
EXCLUDES=()
NO_DEFAULT_EXCLUDES=0
REPORT=""
MAX_LINES=50
POSITIONAL=()

need_value() { [ $# -ge 2 ] || die "argument $1: expected one argument"; }

while [ $# -gt 0 ]; do
    case $1 in
        -h|--help) usage; exit 0 ;;
        --version) echo "check_backup.sh $VERSION"; exit 0 ;;
        --content) CONTENT=1 ;;
        --tolerance) need_value "$@"; TOLERANCE=$2; shift ;;
        --tolerance=*) TOLERANCE=${1#*=} ;;
        --ignore-case)
            [ "$IGNORE_CASE" = 0 ] && die "--ignore-case and --case-sensitive are mutually exclusive"
            IGNORE_CASE=1 ;;
        --case-sensitive)
            [ "$IGNORE_CASE" = 1 ] && die "--ignore-case and --case-sensitive are mutually exclusive"
            IGNORE_CASE=0 ;;
        --exclude) need_value "$@"; EXCLUDES+=("$2"); shift ;;
        --exclude=*) EXCLUDES+=("${1#*=}") ;;
        --no-default-excludes) NO_DEFAULT_EXCLUDES=1 ;;
        --report) need_value "$@"; REPORT=$2; shift ;;
        --report=*) REPORT=${1#*=} ;;
        --max-lines) need_value "$@"; MAX_LINES=$2; shift ;;
        --max-lines=*) MAX_LINES=${1#*=} ;;
        --) shift; while [ $# -gt 0 ]; do POSITIONAL+=("$1"); shift; done; break ;;
        -?*) die "unrecognized argument: $1 (see --help)" ;;
        *) POSITIONAL+=("$1") ;;
    esac
    shift
done

is_uint "$TOLERANCE" || die "--tolerance must be 0 or more"
is_uint "$MAX_LINES" || die "--max-lines must be 0 or more"
[ ${#POSITIONAL[@]} -le 2 ] || die "too many arguments (see --help)"

if [ -z "$IGNORE_CASE" ]; then
    case $(uname -s) in
        Darwin|MINGW*|MSYS*|CYGWIN*) IGNORE_CASE=1 ;;
        *) IGNORE_CASE=0 ;;
    esac
fi

if [ "$NO_DEFAULT_EXCLUDES" = 0 ]; then
    EXCLUDES=("${DEFAULT_EXCLUDES[@]}" ${EXCLUDES[@]+"${EXCLUDES[@]}"})
fi

# ---------------------------------------------------------------- folders
clean_path() {
    local p=$1
    p="${p#"${p%%[![:space:]]*}"}"                        # trim spaces
    p="${p%"${p##*[![:space:]]}"}"
    while :; do case $p in \"*|\'*) p=${p#?} ;; *) break ;; esac; done
    while :; do case $p in *\"|*\') p=${p%?} ;; *) break ;; esac; done
    # shellcheck disable=SC2088  # a literal ~ typed by the user
    case $p in
        "~") p=$HOME ;;
        "~/"*) p=$HOME/${p#"~/"} ;;
    esac
    printf '%s' "$p"
}

# macOS Terminal escapes a dragged folder: My\ Photos -> My Photos
unescape_dragged() {
    local p=$1
    case $(uname -s) in
        MINGW*|MSYS*|CYGWIN*) ;;
        *) case $p in *\\*) [ -e "$p" ] || p=$(printf '%s' "$p" | sed 's/\\\(.\)/\1/g') ;; esac ;;
    esac
    printf '%s' "$p"
}

# ask VARIABLE PROMPT
ask() {
    local answer
    printf '%s' "$2"
    if ! IFS= read -r answer; then
        echo
        die "no folder given."
    fi
    printf -v "$1" '%s' "$answer"
}

printf '%s\nBACKUP CHECK\n%s\n' "$LINE" "$LINE"
if [ ${#POSITIONAL[@]} -ge 1 ]; then SOURCE=${POSITIONAL[0]}; else ask SOURCE "Source folder: "; SOURCE=$(unescape_dragged "$(clean_path "$SOURCE")"); fi
if [ ${#POSITIONAL[@]} -ge 2 ]; then BACKUP=${POSITIONAL[1]}; else ask BACKUP "Backup folder: "; BACKUP=$(unescape_dragged "$(clean_path "$BACKUP")"); fi
SOURCE=$(clean_path "$SOURCE")
BACKUP=$(clean_path "$BACKUP")
[ -n "$SOURCE" ] && [ -n "$BACKUP" ] || die "both folders are required."

[ -d "$SOURCE" ] || die "source folder '$SOURCE' does not exist or is not a folder."
[ -d "$BACKUP" ] || die "backup folder '$BACKUP' does not exist or is not a folder."
s_real=$(cd -- "$SOURCE" && pwd -P) || die "cannot open source folder '$SOURCE'."
b_real=$(cd -- "$BACKUP" && pwd -P) || die "cannot open backup folder '$BACKUP'."
case $(uname -s) in
    MINGW*|MSYS*|CYGWIN*)              # Windows paths are case-insensitive
        s_real=$(printf '%s' "$s_real" | tr '[:upper:]' '[:lower:]')
        b_real=$(printf '%s' "$b_real" | tr '[:upper:]' '[:lower:]') ;;
esac
[ "$s_real" != "$b_real" ] || die "source and backup are the same folder."
case "${b_real%/}/" in "${s_real%/}/"*) die "one folder is inside the other." ;; esac
case "${s_real%/}/" in "${b_real%/}/"*) die "one folder is inside the other." ;; esac

# ---------------------------------------------------------------- setup
TMP=$(mktemp -d 2>/dev/null || mktemp -d -t check_backup) || die "cannot create a temporary folder."
trap 'rm -rf "$TMP"' EXIT
trap 'printf "\nInterrupted.\n" >&2; exit 130' INT TERM

if stat --version >/dev/null 2>&1; then
    STAT=(stat --printf "%s${US}%Y${US}%n\n")         # GNU coreutils
else
    STAT=(stat -f "%z${US}%m${US}%N")                 # BSD / macOS
fi

if [ "$IGNORE_CASE" = 1 ]; then export CB_IGNORE_CASE=1; else export CB_IGNORE_CASE=; fi

HAVE_PERL=0
if command -v perl >/dev/null 2>&1 && perl -MUnicode::Normalize -MEncode -e1 2>/dev/null; then
    HAVE_PERL=1
else
    echo "Warning: perl not found, Unicode names are not normalised and --ignore-case only folds ASCII letters." >&2
fi

# find expression that skips excluded names
FIND_EXPR=()
if [ ${#EXCLUDES[@]} -gt 0 ]; then
    FIND_EXPR+=("(")
    for pat in "${EXCLUDES[@]}"; do
        [ ${#FIND_EXPR[@]} -gt 1 ] && FIND_EXPR+=(-o)
        FIND_EXPR+=(-name "$pat")
    done
    FIND_EXPR+=(")" -prune -o)
fi
FIND_EXPR+=(-type f -print0)

# Comparison key: Unicode NFC (macOS may store names as NFD), optional lower case.
# Input and output lines: key US rel US size US mtime (input key is empty).
make_keys() {
    if [ "$HAVE_PERL" = 1 ]; then
        perl -MUnicode::Normalize -MEncode -ne '
            chomp; my ($k, $rest) = split /\x1f/, $_, 2;
            my ($rel) = split /\x1f/, $rest, 2;
            my $key = NFC(decode("UTF-8", $rel));
            $key = lc $key if $ENV{CB_IGNORE_CASE};
            print encode("UTF-8", $key), "\x1f", $rest, "\n";'
    else
        LC_ALL=C awk -F "$US" -v OFS="$US" '{ k = $2; if (ENVIRON["CB_IGNORE_CASE"]) k = tolower(k); $1 = k; print }'
    fi
}

# scan ROOT SIDE OUT ERR
#   OUT: key US rel US size US mtime, sorted by rel, one line per key
#   ERR: side US rel US message
scan() {
    local root=$1 side=$2 out=$3 err=$4
    local list="$TMP/list.$side" ferr="$TMP/finderr.$side"
    ( cd -- "$root" && LC_ALL=C find . -mindepth 1 "${FIND_EXPR[@]}" ) > "$list" 2> "$ferr"
    if [ -s "$list" ]; then
        ( cd -- "$root" && xargs -0 "${STAT[@]}" < "$list" 2>/dev/null )
    fi | LC_ALL=C awk -F "$US" -v OFS="$US" '{ rel = $3; sub(/^\.\//, "", rel); print "", rel, $1, $2 }' \
       | make_keys \
       | LC_ALL=C sort -t "$US" -k2,2 \
       | LC_ALL=C awk -F "$US" -v OFS="$US" -v side="$side" -v errfile="$err.dup" '
            ($1 in first) { print side, $2, "skipped, same name as " first[$1] " (ignoring case)" > errfile; next }
            { first[$1] = $2; print }' > "$out"
    # find errors: GNU "find: './x': msg"   BSD "find: ./x: msg"
    LC_ALL=C sed -n -e "s/^find: '\(.*\)': \(.*\)\$/\1${US}\2/p" -e t \
                    -e "s/^find: \(.*\): \(.*\)\$/\1${US}\2/p" "$ferr" \
        | LC_ALL=C awk -F "$US" -v OFS="$US" -v side="$side" '
            { p = $1; if (p != ".") sub(/^\.\//, "", p); print side, p, $2 }' > "$err"
    [ -f "$err.dup" ] && cat "$err.dup" >> "$err"
    LC_ALL=C sort -t "$US" -k2,2 -k3,3 -o "$err" "$err"
}

printf '\n  Source: %s\n  Backup: %s\n\n' "$SOURCE" "$BACKUP"
echo "Scanning source folder..."
scan "$SOURCE" source "$TMP/src" "$TMP/err.src"
echo "  $(wc -l < "$TMP/src" | tr -d ' ') files"
echo "Scanning backup folder..."
scan "$BACKUP" backup "$TMP/bak" "$TMP/err.bak"
echo "  $(wc -l < "$TMP/bak" | tr -d ' ') files"
cat "$TMP/err.src" "$TMP/err.bak" > "$TMP/err"

# ---------------------------------------------------------------- compare
# classify into N (new), M (modified), I (identical), B (only in backup),
# C (same size, contents to compare)
LC_ALL=C awk -F "$US" -v OFS="$US" -v tol="$TOLERANCE" -v content="$CONTENT" \
    -v d="$TMP" '
    NR == FNR { srel[$1] = $2; ssize[$1] = $3; smt[$1] = $4; next }
    { brel[$1] = $2; bsize[$1] = $3; bmt[$1] = $4 }
    END {
        for (k in srel) {
            if (!(k in brel)) { print srel[k], ssize[k] > (d "/new"); continue }
            if (ssize[k] != bsize[k]) {
                print srel[k], ssize[k], bsize[k], "size differs" > (d "/mod"); continue
            }
            if (content) { print k, srel[k], brel[k], ssize[k] > (d "/cand"); continue }
            diff = smt[k] - bmt[k]; if (diff < 0) diff = -diff
            if (diff > tol) {
                why = (smt[k] > bmt[k]) ? "source newer" : "backup newer (!)"
                print srel[k], ssize[k], bsize[k], "same size, " why > (d "/mod")
            } else identical++
        }
        for (k in brel) if (!(k in srel)) print brel[k], bsize[k] > (d "/only")
        print identical + 0 > (d "/identical")
    }' "$TMP/src" "$TMP/bak"
touch "$TMP/new" "$TMP/mod" "$TMP/only" "$TMP/cand"
IDENTICAL=$(cat "$TMP/identical")

if [ -s "$TMP/cand" ]; then
    LC_ALL=C sort -t "$US" -k1,1 -o "$TMP/cand" "$TMP/cand"
    total=$(wc -l < "$TMP/cand" | tr -d ' ')
    i=0
    while IFS=$US read -r _key srel brel size; do
        i=$((i + 1))
        printf '\r  Comparing contents %d/%d...' "$i" "$total" >&2
        if cmp -s -- "$SOURCE/$srel" "$BACKUP/$brel" 2>"$TMP/cmperr"; then
            IDENTICAL=$((IDENTICAL + 1))
        elif [ $? -eq 1 ]; then
            printf '%s\n' "$srel$US$size$US$size${US}content differs" >> "$TMP/mod"
        else
            cmp -- "$SOURCE/$srel" "$BACKUP/$brel" >/dev/null 2>"$TMP/cmperr"
            msg=$(sed -n '1s/.*: //p' "$TMP/cmperr")
            printf '%s\n' "content$US$srel$US${msg:-cannot read file}" >> "$TMP/err"
        fi
    done < "$TMP/cand"
    echo >&2
fi

for f in new mod only; do LC_ALL=C sort -t "$US" -k1,1 -o "$TMP/$f" "$TMP/$f"; done

# ---------------------------------------------------------------- report
AWK_FMT='
function fmt(n,    units, i, s) {
    if (n < 1024) return sprintf("%.0f B", n)
    split("KB MB GB TB PB", units, " ")
    s = n
    for (i = 1; i <= 5; i++) {
        s = s / 1024
        if (s < 1024 || i == 5) return sprintf("%.2f %s", s, units[i])
    }
}'

# section TITLE FILE KIND
section() {
    local n
    n=$(wc -l < "$2" | tr -d ' ')
    [ "$n" -gt 0 ] || return 0
    printf '\n%s: %s\n%s\n' "$1" "$n" "$RULE"
    LC_ALL=C awk -F "$US" -v kind="$3" -v max="$MAX_LINES" -v n="$n" "$AWK_FMT"'
        NR <= max {
            if (kind == "new")  printf "  + %s (%s)\n", $1, fmt($2)
            if (kind == "mod")  printf "  ~ %s  [%s]  source %s | backup %s\n", $1, $4, fmt($2), fmt($3)
            if (kind == "only") printf "  - %s (%s)\n", $1, fmt($2)
            if (kind == "err")  printf "  ! [%s] %s: %s\n", $1, $2, $3
        }
        END { if (n > max) printf "  ... and %d more (use --report for the full list)\n", n - max }' "$2"
}

section "[+] TO COPY (only in source)" "$TMP/new" new
section "[~] TO UPDATE" "$TMP/mod" mod
section "[-] ONLY IN BACKUP (deleted or moved in source?)" "$TMP/only" only
section "[!] ERRORS / WARNINGS (these files may be missing from the comparison)" "$TMP/err" err

count() { wc -l < "$1" | tr -d ' '; }
N_NEW=$(count "$TMP/new"); N_MOD=$(count "$TMP/mod"); N_ONLY=$(count "$TMP/only")
N_ERR=$(count "$TMP/err"); N_SRC=$(count "$TMP/src"); N_BAK=$(count "$TMP/bak")
TO_COPY=$(cat "$TMP/new" "$TMP/mod" | LC_ALL=C awk -F "$US" "$AWK_FMT"'
    { t += $2 } END { print fmt(t + 0) }')

printf '\n%s\nSUMMARY\n%s\n' "$LINE" "$LINE"
printf '  Identical:          %s\n' "$IDENTICAL"
printf '  To copy (new):      %s\n' "$N_NEW"
printf '  To update:          %s\n' "$N_MOD"
printf '  Only in backup:     %s\n' "$N_ONLY"
printf '  Errors/warnings:    %s\n' "$N_ERR"
printf '  Total in source:    %s\n' "$N_SRC"
printf '  Total in backup:    %s\n' "$N_BAK"
printf '  Data to copy:       %s\n' "$TO_COPY"
printf '%s\n' "$LINE"
[ "$N_NEW" = 0 ] && [ "$N_MOD" = 0 ] && [ "$N_ERR" = 0 ] && echo "Backup is up to date."

if [ -n "$REPORT" ]; then
    {
        printf '\357\273\277'          # UTF-8 BOM: Excel reads accented characters correctly
        echo "status,path,source_size,backup_size,note"
        { awk -v t=new  '{ print t "\037" $0 }' "$TMP/new"
          awk -v t=mod  '{ print t "\037" $0 }' "$TMP/mod"
          awk -v t=only '{ print t "\037" $0 }' "$TMP/only"
          awk -v t=err  '{ print t "\037" $0 }' "$TMP/err"
        } | LC_ALL=C awk -F "$US" '
            function q(s) {
                if (s ~ /[",\r\n]/) { gsub(/"/, "\"\"", s); return "\"" s "\"" }
                return s
            }
            $1 == "new"  { printf "new,%s,%.0f,,\n", q($2), $3 }
            $1 == "mod"  { printf "modified,%s,%.0f,%.0f,%s\n", q($2), $3, $4, q($5) }
            $1 == "only" { printf "only_in_backup,%s,,%.0f,\n", q($2), $3 }
            $1 == "err"  { printf "error,%s,,,%s\n", q($3), q($2 ": " $4) }'
    } > "$REPORT" 2>/dev/null || die "cannot write report '$REPORT'."
    printf '\nReport written to: %s\n' "$REPORT"
fi

[ "$N_NEW" = 0 ] && [ "$N_MOD" = 0 ] && [ "$N_ERR" = 0 ] && exit 0
exit 1
