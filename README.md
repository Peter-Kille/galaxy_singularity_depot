# galaxy_singularity_depot

`search_singularity.sh` is a small bash program that searches the Galaxy Project
Singularity container depot, <https://depot.galaxyproject.org/singularity/>, and
downloads the container you choose as a `.sif` file.

- Keyword search that ignores upper/lower case
- Partial names work, with the closest matches listed first
- Matches are grouped by tool; pick a tool, then a version (newest first)
- Narrow the list by typing more words
- Interrupted downloads can be resumed

## Requirements

- `bash` with the usual tools (`awk`, `grep`, `find`)
- `curl` or `wget`
- Linux, macOS, an HPC login node, WSL or Git Bash on Windows
- Singularity or Apptainer is only needed to *run* a container, not to download it

## Installation

```bash
git clone <URL of this repository>
cd galaxy_singularity_depot
chmod +x search_singularity.sh
```

## Usage

```bash
./search_singularity.sh                      # asks for a keyword
./search_singularity.sh samtools             # search straight away
./search_singularity.sh samtools 1.19        # names must contain both words
./search_singularity.sh -o ~/containers blast  # choose where to save
./search_singularity.sh -r fastqc            # refresh the container list first
./search_singularity.sh -c FILE.sif          # validate an earlier download
./search_singularity.sh -h                   # help
```

If you see "permission denied", run it with `bash search_singularity.sh`.

## How searching works

1. **Tools.** The search first lists matching tool names, with the number of
   matching versions, the date of the newest one and how the name matched.
2. **Versions.** Pick a tool to see its containers, newest first. This step is
   shown straight away if only one tool matches.
3. **Download.** Pick a version and confirm.

Any part of a name matches: `tools` finds `samtools`, `bedtools` and
`r-sartools`. Results are ordered by how well the tool name matches:

| Match | Meaning (searching for `sar`) |
|---|---|
| exact name | the tool is called `sar` |
| starts with | the tool name begins with `sar` |
| word in name | a later part begins with it, as in `r-sartools` |
| inside name | it appears in the middle of a word |
| ignoring - _ | it matches once `-` and `_` are ignored (`rsar` finds `r-sartools`) |
| version/build | only the version or build text matches |

A short keyword can match hundreds of tools. Add a second word to narrow them:
`tools sar` finds names containing both.

| At the prompt, type | Result |
|---|---|
| a number | choose a tool, or download a version (after you confirm) |
| Enter or `n` | next page |
| `p` | previous page |
| `a` | show the whole list |
| `b` | go back from versions to the tool list |
| any other word | add it to the search to narrow the list |
| `s` | start a new search |
| `q` | quit |

To narrow by a version made only of digits (for example `119`), start a new
search with `s` and include it with the name, because a number on its own at
this prompt selects a row.

## File names

The depot names containers like `samtools:1.19--h50ea8bc_0`. A colon is not
allowed in Windows file names, so it is replaced with `_` and `.sif` is added:

    samtools_1.19--h50ea8bc_0.sif

The part after `--` is the build identifier. Versions are listed by the date they
were added to the depot, so the top row is the newest build, which is not always
the highest version number.

## Validating downloads

Every download is checked automatically:

| Check | What it catches |
|---|---|
| Size equals the size in the depot listing | incomplete or truncated downloads |
| File starts like a SIF (or older SquashFS) image | an error page or other wrong content saved as `.sif` |
| `apptainer inspect` / `singularity inspect`, if installed | an image your runtime cannot read |

A SHA-256 checksum is then saved next to the image (`NAME.sif.sha256`). To check
the file again later, for example after copying both files to a cluster:

```bash
./search_singularity.sh -c ~/containers/samtools_1.19--h50ea8bc_0.sif
```

**Limitation:** no checksum files were found in the depot listing (December
2026), so the program cannot prove that a download is byte-for-byte identical to
the publisher's copy, or that the container is safe. The saved SHA-256 only shows
whether the file has changed *since you downloaded it*. The transfer itself is
over HTTPS.

## Running a downloaded container

```bash
singularity exec samtools_1.19--h50ea8bc_0.sif samtools --version
```

(`apptainer exec ...` works the same way.)

## The cached list

The depot's index page is large, so the program saves the list in
`~/.cache/galaxy_singularity_depot/` (or under `$XDG_CACHE_HOME`) and reuses it
for 24 hours. Use `-r` to refresh it sooner.

## Troubleshooting

| Problem | What to do |
|---|---|
| `$'\r': command not found` | The script has Windows line endings. Run `sed -i 's/\r$//' search_singularity.sh` |
| Download failed or was interrupted | Select the same container again, saving to the same folder; it resumes from the `.part` file |
| Size mismatch | Run with `-r`; if it persists, delete the `.part` file and retry |
| No matches | Try a shorter keyword; the search matches the container name only, not descriptions, and does not correct spelling |
