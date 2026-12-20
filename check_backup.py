#!/usr/bin/env python3
"""
check_backup.py - compare a source folder with its backup.

Lists the files that must be copied (only in the source), the files that must
be updated (changed since the last backup) and the files that exist only in
the backup. It only reads: nothing is ever copied, moved or deleted.

    python3 check_backup.py                      # asks for the two folders
    python3 check_backup.py SOURCE BACKUP
    python3 check_backup.py SOURCE BACKUP --content --report diff.csv

Exit status: 0 = backup up to date, 1 = differences or read errors found,
2 = invalid arguments.

A Bash version with the same options and output is in check_backup.sh.
Requires Python >= 3.8, standard library only.
"""

import argparse
import csv
import filecmp
import fnmatch
import os
import re
import sys
import unicodedata

VERSION = "1.0.0"

# System files and folders that are skipped unless --no-default-excludes
DEFAULT_EXCLUDES = [
    "Thumbs.db", "desktop.ini", ".DS_Store", "._*",
    "$RECYCLE.BIN", "System Volume Information", ".Spotlight-V100",
    ".Trashes", ".fseventsd",
]

# FAT32/exFAT store modification times with a 2-second resolution
DEFAULT_TOLERANCE = 2

LINE = "=" * 70
RULE = "-" * 70


def die(message):
    print(f"Error: {message}", file=sys.stderr)
    sys.exit(2)


def default_ignore_case():
    """Windows and macOS file systems are case-insensitive by default."""
    return os.name == "nt" or sys.platform in ("darwin", "cygwin")


def long_path(path):
    """On Windows, add the \\\\?\\ prefix to get past the 260-character limit."""
    if os.name != "nt":
        return path
    path = os.path.abspath(path)
    if path.startswith("\\\\?\\"):
        return path
    if path.startswith("\\\\"):                      # network path \\server\share
        return "\\\\?\\UNC\\" + path[2:]
    return "\\\\?\\" + path


def make_key(rel, ignore_case):
    """Comparison key: Unicode NFC (macOS may store names as NFD), optional lower case."""
    key = unicodedata.normalize("NFC", rel)
    return key.lower() if ignore_case else key


def excluded(name, patterns):
    return any(fnmatch.fnmatchcase(name, p) for p in patterns)


def scan(root, side, excludes, ignore_case):
    """
    Return (files, errors).
    files:  key -> (relative path with '/', size in bytes, mtime in whole seconds)
    errors: list of (side, relative path, message)
    """
    found, errors = [], []

    def walk(directory, rel_dir):
        try:
            with os.scandir(directory) as it:
                entries = list(it)
        except OSError as e:
            errors.append((side, rel_dir or ".", e.strerror or str(e)))
            return
        for entry in entries:
            if excluded(entry.name, excludes):
                continue
            rel = f"{rel_dir}/{entry.name}" if rel_dir else entry.name
            try:
                if entry.is_dir(follow_symlinks=False):
                    walk(entry.path, rel)
                elif entry.is_file(follow_symlinks=False):
                    st = entry.stat(follow_symlinks=False)
                    found.append((rel, st.st_size, st.st_mtime_ns // 1_000_000_000))
            except OSError as e:
                errors.append((side, rel, e.strerror or str(e)))

    walk(long_path(root), "")

    files = {}
    for rel, size, mtime in sorted(found):
        key = make_key(rel, ignore_case)
        if key in files:
            errors.append((side, rel, f"skipped, same name as {files[key][0]} (ignoring case)"))
        else:
            files[key] = (rel, size, mtime)
    return files, errors


def compare(source, backup, excludes, ignore_case, tolerance, content):
    print("Scanning source folder...")
    src, src_err = scan(source, "source", excludes, ignore_case)
    print(f"  {len(src)} files")
    print("Scanning backup folder...")
    bak, bak_err = scan(backup, "backup", excludes, ignore_case)
    print(f"  {len(bak)} files")

    r = {"new": [], "modified": [], "only_backup": [], "identical": 0,
         "errors": sorted(src_err) + sorted(bak_err),
         "total_source": len(src), "total_backup": len(bak)}

    same_size = [k for k in sorted(src) if k in bak and bak[k][1] == src[k][1]]
    checked = 0

    for key in sorted(src):
        rel, s_size, s_mtime = src[key]
        if key not in bak:
            r["new"].append((rel, s_size))
            continue
        b_rel, b_size, b_mtime = bak[key]
        if s_size != b_size:
            r["modified"].append((rel, s_size, b_size, "size differs"))
        elif content:
            checked += 1
            print(f"\r  Comparing contents {checked}/{len(same_size)}...",
                  end="", file=sys.stderr, flush=True)
            try:
                same = filecmp.cmp(long_path(os.path.join(source, rel)),
                                   long_path(os.path.join(backup, b_rel)), shallow=False)
            except OSError as e:
                r["errors"].append(("content", rel, e.strerror or str(e)))
                continue
            if same:
                r["identical"] += 1
            else:
                r["modified"].append((rel, s_size, b_size, "content differs"))
        elif abs(s_mtime - b_mtime) > tolerance:
            why = "source newer" if s_mtime > b_mtime else "backup newer (!)"
            r["modified"].append((rel, s_size, b_size, f"same size, {why}"))
        else:
            r["identical"] += 1
    if checked:
        print(file=sys.stderr)

    for key in sorted(bak):
        if key not in src:
            r["only_backup"].append(bak[key][:2])

    for name in ("new", "modified", "only_backup"):
        r[name].sort()
    return r


def format_size(n):
    if n < 1024:
        return f"{n} B"
    size = float(n)
    for unit in ("KB", "MB", "GB", "TB", "PB"):
        size /= 1024
        if size < 1024 or unit == "PB":
            return f"{size:.2f} {unit}"


def print_report(r, max_lines):
    def section(title, items, fmt):
        print(f"\n{title}: {len(items)}")
        print(RULE)
        for item in items[:max_lines]:
            print(fmt(item))
        if len(items) > max_lines:
            print(f"  ... and {len(items) - max_lines} more (use --report for the full list)")

    if r["new"]:
        section("[+] TO COPY (only in source)", r["new"],
                lambda x: f"  + {x[0]} ({format_size(x[1])})")
    if r["modified"]:
        section("[~] TO UPDATE", r["modified"],
                lambda x: f"  ~ {x[0]}  [{x[3]}]  source {format_size(x[1])} | backup {format_size(x[2])}")
    if r["only_backup"]:
        section("[-] ONLY IN BACKUP (deleted or moved in source?)", r["only_backup"],
                lambda x: f"  - {x[0]} ({format_size(x[1])})")
    if r["errors"]:
        section("[!] ERRORS / WARNINGS (these files may be missing from the comparison)", r["errors"],
                lambda x: f"  ! [{x[0]}] {x[1]}: {x[2]}")

    to_copy = sum(s for _, s in r["new"]) + sum(m[1] for m in r["modified"])
    print(f"\n{LINE}\nSUMMARY\n{LINE}")
    print(f"  Identical:          {r['identical']}")
    print(f"  To copy (new):      {len(r['new'])}")
    print(f"  To update:          {len(r['modified'])}")
    print(f"  Only in backup:     {len(r['only_backup'])}")
    print(f"  Errors/warnings:    {len(r['errors'])}")
    print(f"  Total in source:    {r['total_source']}")
    print(f"  Total in backup:    {r['total_backup']}")
    print(f"  Data to copy:       {format_size(to_copy)}")
    print(LINE)
    if not (r["new"] or r["modified"] or r["errors"]):
        print("Backup is up to date.")


def write_report(r, path):
    try:
        # utf-8-sig: the BOM makes Excel read accented characters correctly
        with open(path, "w", newline="", encoding="utf-8-sig") as f:
            w = csv.writer(f, lineterminator="\n")
            w.writerow(["status", "path", "source_size", "backup_size", "note"])
            for rel, s in r["new"]:
                w.writerow(["new", rel, s, "", ""])
            for rel, s, b, why in r["modified"]:
                w.writerow(["modified", rel, s, b, why])
            for rel, b in r["only_backup"]:
                w.writerow(["only_in_backup", rel, "", b, ""])
            for side, rel, msg in r["errors"]:
                w.writerow(["error", rel, "", "", f"{side}: {msg}"])
    except OSError as e:
        die(f"cannot write report '{path}': {e.strerror or e}")
    print(f"\nReport written to: {path}")


def clean_path(p):
    return os.path.expanduser(p.strip().strip("\"'"))


def unescape_dragged(p):
    """macOS Terminal escapes a dragged folder: My\\ Photos -> My Photos."""
    if os.name != "nt" and "\\" in p and not os.path.exists(p):
        return re.sub(r"\\(.)", r"\1", p)
    return p


def check_paths(source, backup):
    for side, p in (("source", source), ("backup", backup)):
        if not os.path.isdir(p):
            die(f"{side} folder '{p}' does not exist or is not a folder.")
    s, b = os.path.realpath(source), os.path.realpath(backup)
    if os.path.normcase(s) == os.path.normcase(b):
        die("source and backup are the same folder.")
    s_, b_ = os.path.join(os.path.normcase(s), ""), os.path.join(os.path.normcase(b), "")
    if b_.startswith(s_) or s_.startswith(b_):
        die("one folder is inside the other.")


def parse_args():
    p = argparse.ArgumentParser(
        prog="check_backup.py",
        description="Compare a source folder with its backup and list what must be "
                    "copied or updated. Read-only: nothing is ever modified.")
    p.add_argument("source", nargs="?", help="folder to back up (asked if omitted)")
    p.add_argument("backup", nargs="?", help="backup folder (asked if omitted)")
    p.add_argument("--content", action="store_true",
                   help="compare the contents of files with the same size, byte by byte "
                        "(slower, ignores modification times)")
    p.add_argument("--tolerance", type=int, default=DEFAULT_TOLERANCE, metavar="SEC",
                   help="maximum difference between modification times, in seconds (default: 2)")
    case = p.add_mutually_exclusive_group()
    case.add_argument("--ignore-case", dest="ignore_case", action="store_true", default=None,
                      help="treat 'Photo.jpg' and 'photo.jpg' as the same file "
                           "(default on Windows and macOS)")
    case.add_argument("--case-sensitive", dest="ignore_case", action="store_false",
                      help="treat 'Photo.jpg' and 'photo.jpg' as different files (default on Linux)")
    p.add_argument("--exclude", action="append", default=[], metavar="PATTERN",
                   help="skip files and folders whose name matches PATTERN, e.g. '*.tmp' (repeatable)")
    p.add_argument("--no-default-excludes", action="store_true",
                   help="do not skip Thumbs.db, desktop.ini, .DS_Store, $RECYCLE.BIN, ...")
    p.add_argument("--report", metavar="FILE", help="write the full list to a CSV file")
    p.add_argument("--max-lines", type=int, default=50, metavar="N",
                   help="maximum lines shown per section (default: 50)")
    p.add_argument("--version", action="version", version=f"%(prog)s {VERSION}")
    a = p.parse_args()
    if a.tolerance < 0:
        p.error("--tolerance must be 0 or more")
    if a.max_lines < 0:
        p.error("--max-lines must be 0 or more")
    return a


def main():
    if hasattr(sys.stdout, "reconfigure"):
        # never crash on file names the console cannot display
        sys.stdout.reconfigure(errors="replace")
        sys.stderr.reconfigure(errors="replace")
    a = parse_args()

    print(f"{LINE}\nBACKUP CHECK\n{LINE}")
    try:
        source = a.source if a.source is not None else unescape_dragged(clean_path(input("Source folder: ")))
        backup = a.backup if a.backup is not None else unescape_dragged(clean_path(input("Backup folder: ")))
    except (EOFError, KeyboardInterrupt):
        print()
        die("no folder given.")
    source, backup = clean_path(source), clean_path(backup)
    if not source or not backup:
        die("both folders are required.")
    check_paths(source, backup)

    ignore_case = default_ignore_case() if a.ignore_case is None else a.ignore_case
    excludes = ([] if a.no_default_excludes else DEFAULT_EXCLUDES) + a.exclude

    print(f"\n  Source: {source}\n  Backup: {backup}\n")
    r = compare(source, backup, excludes, ignore_case, a.tolerance, a.content)
    print_report(r, a.max_lines)
    if a.report:
        write_report(r, a.report)
    sys.exit(1 if (r["new"] or r["modified"] or r["errors"]) else 0)


if __name__ == "__main__":
    try:
        main()
    except KeyboardInterrupt:
        print("\nInterrupted.", file=sys.stderr)
        sys.exit(130)
