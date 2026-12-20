# Backup Checker

Compare a folder with its backup and find out **exactly what to copy** to bring
the backup up to date: new files, files changed since the last backup, and
files that only exist in the backup. No more copying everything every time,
and no more wondering whether the backup is complete.

The script **only reads**: it never copies, moves or deletes anything. It
tells you what to do, and you decide how to do it.

Two equivalent implementations are provided:

| File | Language | Notes |
|---|---|---|
| `check_backup.py` | Python ≥ 3.8 | standard library only |
| `check_backup.sh` | Bash ≥ 3.2 | standard tools only (GNU or BSD); `perl` optional |

They take the same options and print the same output, byte for byte.

---

## The problem

You keep a copy of a folder on an external drive, a second disk or a NAS.
After a while you want to update it. Doing this by hand is harder than it
looks:

### 1. Copying everything again is slow

Copying a whole photo library every time takes hours and wears the drive. You
only want to copy what changed.

### 2. "Skip existing files" only looks at names

When you copy and choose *skip* for the files that already exist, the file
manager only compares **names**. A document you edited after the last backup
has the same name, so it is skipped and the backup keeps the old version.

### 3. The size is not enough either

A file can change without changing size: an edited text, a photo whose
metadata was updated, a document saved again with the same length. Comparing
sizes alone reports it as identical.

### 4. File systems disagree with each other

- **Upper and lower case.** Windows and macOS treat `Photo.jpg` and
  `photo.jpg` as the same file, Linux does not. Rename a folder from `photos`
  to `Photos` and a naive comparison reports every file in it as both
  missing and new.
- **Accented letters.** macOS can store `é` as `e` + accent (Unicode NFD),
  while Windows and Linux store it as a single character (NFC). The names
  look identical but are different strings.
- **Modification times.** External drives formatted as FAT32 or exFAT store
  modification times with a 2-second resolution, so a perfect copy can look
  "1 second older".
- **System files.** `Thumbs.db`, `desktop.ini`, `.DS_Store`, `$RECYCLE.BIN`
  and `System Volume Information` appear on their own and are not worth
  comparing.

---

## What the script does

It scans both folders, including all subfolders, and sorts every file into
one of four groups:

| Group | Meaning | What to do |
|---|---|---|
| **`[+] TO COPY`** | Only in the source | copy it to the backup |
| **`[~] TO UPDATE`** | In both, but changed | copy it again, overwriting the backup |
| **`[-] ONLY IN BACKUP`** | Only in the backup | it was deleted, renamed or moved in the source: decide whether to keep it |
| identical | Same file in both | nothing (only counted) |

### How two files are compared

Files are matched by their **path relative to the two folders**: `Work/notes.txt`
in the source is compared with `Work/notes.txt` in the backup.

| # | Check | Result |
|---|---|---|
| 1 | Different size | **to update** (`size differs`) |
| 2 | Same size, modification times more than 2 seconds apart | **to update** (`same size, source newer` or `same size, backup newer (!)`) |
| 3 | Same size, same modification time (± 2 s) | **identical** |

With `--content`, rules 2 and 3 are replaced by a **byte-by-byte comparison** of
the two files: slower, because every file with the same size is read in full,
but it does not depend on modification times at all (`content differs`).

`backup newer (!)` is unusual: the copy in the backup was modified after the
original. Check it before overwriting it.

### Example

```
$ python3 check_backup.py Documents BackupDrive/Documents
======================================================================
BACKUP CHECK
======================================================================

  Source: Documents
  Backup: BackupDrive/Documents

Scanning source folder...
  7 files
Scanning backup folder...
  5 files

[+] TO COPY (only in source): 3
----------------------------------------------------------------------
  + Photos/2026/IMG_0501.jpg (2.81 MB)
  + Photos/2026/VID_0502.mp4 (45.97 MB)
  + Taxes/receipt.pdf (179.69 KB)

[~] TO UPDATE: 2
----------------------------------------------------------------------
  ~ Work/notes.txt  [same size, source newer]  source 1.17 KB | backup 1.17 KB
  ~ Work/report.docx  [size differs]  source 50.78 KB | backup 46.88 KB

[-] ONLY IN BACKUP (deleted or moved in source?): 1
----------------------------------------------------------------------
  - Old/quote_2022.pdf (781.25 KB)

======================================================================
SUMMARY
======================================================================
  Identical:          2
  To copy (new):      3
  To update:          2
  Only in backup:     1
  Errors/warnings:    0
  Total in source:    7
  Total in backup:    5
  Data to copy:       49.01 MB
======================================================================
```

`Work/notes.txt` has the same size in both folders, but it was edited after
the last backup: a comparison by name or by size would have missed it.

When everything is already copied, the summary ends with
`Backup is up to date.`

### Cross-platform details

- **Case:** on Windows and macOS, `Photo.jpg` and `photo.jpg` are the same
  file; on Linux they are different. Use `--ignore-case` or `--case-sensitive`
  to override this, for example with a Windows drive mounted on Linux.
- **Unicode:** names are normalised (NFC) before being compared, so `é` matches
  `é` however it is stored.
- **Long paths:** on Windows the Python version reads paths longer than 260
  characters.
- **Paths in the output** always use `/`, on every system.

### Errors and warnings

Files or folders that cannot be read (for example because of permissions) are
not silently skipped: they are listed under **`[!] ERRORS / WARNINGS`**,
because they may be missing from the comparison. With `--ignore-case`, two
files in the same folder whose names differ only in case (`Photo.jpg` and
`photo.jpg`, possible on Linux) are also reported there, and only the first
one is compared.

### Safety

- **Read-only.** The script never writes to the two folders. The only file it
  can create is the CSV report, and only if you ask for it with `--report`.
- **Wrong paths are caught.** It stops if a folder does not exist, if the two
  paths are the same folder, or if one is inside the other. A typo in the path
  never turns into "everything is missing".

---

## Requirements

| Tool | Needed for |
|---|---|
| Python ≥ 3.8 | Python version (no extra packages) |
| bash ≥ 3.2, `find`, `stat`, `sort`, `awk`, `sed`, `cmp`, `xargs` | Bash version (preinstalled on Linux and macOS, included in Git Bash) |
| `perl` *(optional)* | Bash version: Unicode normalisation and case-insensitive comparison of non-ASCII names. Preinstalled on Linux, macOS and Git Bash. Without it the script still works and prints a warning |

### Operating systems

| System | Python version | Bash version |
|---|---|---|
| **Linux** | ✅ tested on Ubuntu 24.04 | ✅ tested on Ubuntu 24.04 (also with BSD awk, as on macOS) |
| **macOS** | ⚠️ should work, untested | ⚠️ written for the preinstalled bash 3.2 and BSD tools, untested |
| **Windows** | ⚠️ should work natively, untested | ⚠️ via Git Bash or WSL, untested |

**Windows, Python version.** Install Python from
[python.org](https://www.python.org/downloads/) and run the script from a
Command Prompt or PowerShell:

```
py check_backup.py "C:\Users\<you>\Documents" "E:\Backup\Documents"
```

**Windows, Bash version.** Use Git Bash (installed with
[Git for Windows](https://gitforwindows.org/)) or WSL. In Git Bash drives are
under `/c`, `/d`, …; in WSL under `/mnt/c`, `/mnt/d`, …:

```bash
./check_backup.sh /c/Users/<you>/Documents /e/Backup/Documents      # Git Bash
./check_backup.sh /mnt/c/Users/<you>/Documents /mnt/e/Backup/Documents --ignore-case   # WSL
```

In WSL the script sees a Linux system and compares names case-sensitively:
add `--ignore-case` when comparing Windows drives.

**macOS.** Both versions run in Terminal: `python3 check_backup.py …` or
`./check_backup.sh …`. External drives are under `/Volumes`.

---

## Usage

### 1. Interactive

Run the script without arguments and it asks for the two folders. You can
drag a folder from the file manager into the terminal window to paste its
path: surrounding quotes, the backslashes that the macOS Terminal adds before
spaces (`My\ Photos`) and `~` are all handled.

```
$ python3 check_backup.py
======================================================================
BACKUP CHECK
======================================================================
Source folder: ~/Pictures
Backup folder: /media/backup/Pictures
```

### 2. Command line

```bash
python3 check_backup.py SOURCE BACKUP [options]
./check_backup.sh       SOURCE BACKUP [options]
```

Examples:

```bash
# basic comparison
python3 check_backup.py ~/Pictures /media/backup/Pictures

# compare the contents too, and save the full list in a CSV file
python3 check_backup.py ~/Pictures /media/backup/Pictures --content --report diff.csv

# skip temporary files and a cache folder
./check_backup.sh ~/Projects /Volumes/Backup/Projects --exclude "*.tmp" --exclude node_modules
```

To make the Bash script executable once: `chmod +x check_backup.sh`.

### 3. Update the backup

Copy the files listed under `TO COPY` and `TO UPDATE` with the tool you
prefer. For large lists, `--report` gives you the full list in a file.

For the files under `ONLY IN BACKUP`, check whether you deleted them on
purpose, renamed them or moved them. Often you will want to keep them: that is
what a backup is for.

Then run the script again: it should end with `Backup is up to date.`

> **Tip.** If you only need to synchronise and not to review, dedicated tools
> compare size and date in the same way and also copy the files:
> `rsync -av --dry-run SOURCE/ BACKUP/` on Linux and macOS (remove `--dry-run`
> to copy), `robocopy SOURCE BACKUP /E /L` on Windows (remove `/L` to copy).
> Both copy without deleting anything with these options; avoid
> `rsync --delete` and `robocopy /MIR` unless you really want files removed
> from the backup. This script is useful when you want a clear report first,
> or to verify the backup afterwards with `--content`.

### Options

| Option | Meaning |
|---|---|
| `SOURCE` | Folder to back up. Asked if omitted |
| `BACKUP` | Backup folder. Asked if omitted |
| `--content` | Compare the contents of files with the same size, byte by byte (slower, ignores modification times) |
| `--tolerance SEC` | Maximum difference between modification times, in seconds (default: `2`) |
| `--ignore-case` | Treat `Photo.jpg` and `photo.jpg` as the same file (default on Windows and macOS) |
| `--case-sensitive` | Treat `Photo.jpg` and `photo.jpg` as different files (default on Linux) |
| `--exclude PATTERN` | Skip files and folders whose name matches `PATTERN` (wildcards `*`, `?`, `[abc]`). Repeatable. A matching folder is skipped with everything inside it |
| `--no-default-excludes` | Do not skip the system files listed below |
| `--report FILE` | Write the full list to a CSV file |
| `--max-lines N` | Maximum lines shown per section on screen (default: `50`); the report always has everything |
| `--version` | Show the version |
| `-h`, `--help` | Help |

Skipped by default: `Thumbs.db`, `desktop.ini`, `.DS_Store`, `._*`,
`$RECYCLE.BIN`, `System Volume Information`, `.Spotlight-V100`, `.Trashes`,
`.fseventsd`.

### CSV report

`--report FILE` writes a CSV file (comma-separated, UTF-8 with BOM so that
Excel shows accented letters correctly) with the columns `status`, `path`,
`source_size`, `backup_size` (in bytes) and `note`:

| `status` | Meaning |
|---|---|
| `new` | Only in the source: to copy |
| `modified` | Changed: to update. `note` says why |
| `only_in_backup` | Only in the backup |
| `error` | Could not be read. `note` says where and why |

If Excel puts everything in one column (some regional settings expect `;`),
open the file with *Data → From Text/CSV* and choose the comma as delimiter.

### Exit status

| Code | Meaning |
|---|---|
| `0` | Backup up to date: nothing to copy or update, no read errors |
| `1` | Files to copy or update, or read errors |
| `2` | Invalid arguments or folders |

Files that are only in the backup do not change the exit status. This makes
the script usable in other scripts, e.g.
`python3 check_backup.py SRC BAK > /dev/null && echo "all good"`.

---

## Limitations

- **Moved or renamed files** are not recognised as such: they appear once as
  `TO COPY` (new path) and once as `ONLY IN BACKUP` (old path).
- **Modification times are trusted** unless you use `--content`. A copy tool
  that does not preserve them makes identical files look `TO UPDATE`; use
  `--content` in that case. A file changed without changing its size *and*
  its modification time (rare, done on purpose by some programs) is only
  found with `--content`.
- **Daylight saving time on FAT32.** FAT32 stores local time, so after a
  daylight saving change identical files can appear exactly one hour apart.
  Use `--content`, or `--tolerance 3600` if you accept that tolerance. exFAT and
  NTFS are not affected.
- **Empty folders** are not compared, only files.
- **Symbolic links** are not followed and not compared.
- **Bash version:** file names containing a line break are not supported.
  Without `perl`, Unicode names are not normalised and `--ignore-case` only
  folds the letters A–Z.

---

## Tests

`tests/run_tests.sh` builds test folders with every case described above (new,
changed, same size but newer, backup newer, FAT rounding, upper/lower case,
NFC/NFD names, excluded files, names with commas and quotes, very large
files, unreadable folders, invalid arguments, interactive mode). It runs
**both** implementations on each scenario, checks the expected results, and
checks that Python and Bash produce identical output and identical CSV
reports.

```bash
tests/run_tests.sh
PYTHON=python3.12 tests/run_tests.sh      # with a specific Python
```

The unreadable-folder test is skipped when run as root.

---

## Contributing

Contributions are welcome! If you find a bug, have an idea or want to improve
the code or the documentation, open an
[issue](https://github.com/mtvz42/backup-checker/issues) or a
[pull request](https://github.com/mtvz42/backup-checker/pulls).

Reports from macOS and Windows are especially useful. If you change the
scripts, please keep the Python and Bash versions in sync and run
`tests/run_tests.sh` before submitting.

---

## Disclaimer

The scripts are provided "as is", without warranty of any kind (see the
[license](LICENSE)). They only read your files, but always check the result
before deleting anything from your source or your backup.

---

## License

[MIT](LICENSE)

---

*Developed with the help of [Claude](https://claude.ai) (Anthropic).*
