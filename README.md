# galaxy_singularity_depot

`search_singularity.sh` is a small bash program that searches the Galaxy Project
Singularity container depot, <https://depot.galaxyproject.org/singularity/>, and
downloads the container you choose as a `.sif` file.

- Keyword search that ignores upper/lower case
- Numbered list of matches, with date and size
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

## Example session

```text
$ ./search_singularity.sh 2PG_Cartesian

  No. Container                                                    Date               Size
    1 2pg_cartesian:1.0.1--0                                       07-Sep-2019    247.7 MB
    2 2pg_cartesian:1.0.1--h1b792b2_4                              25-Mar-2021     93.4 MB
    ...

Number to download, Enter/n=next, p=previous, a word to narrow, s=new search, q=quit: 2

Container : 2pg_cartesian:1.0.1--h1b792b2_4
Size      : 93.4 MB
Save as   : ./2pg_cartesian_1.0.1--h1b792b2_4.sif
Download? [y/N] y
```

| At the prompt, type | Result |
|---|---|
| a number | download that container (after you confirm) |
| Enter or `n` | next page |
| `p` | previous page |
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

The part after `--` is the build identifier. The list is sorted by name, so the
last row is not necessarily the newest; check the date column.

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
| No matches | Try a shorter keyword; the search matches the container name only, not descriptions |
