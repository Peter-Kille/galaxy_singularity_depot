#!/usr/bin/env bash
#
# search_singularity.sh - search the Galaxy Project Singularity depot by
# keyword (case insensitive), pick a container and download it as a .sif file.
#
# Usage: ./search_singularity.sh [-r] [-o DIR] [keyword ...]
#        ./search_singularity.sh -c FILE.sif

BASE_URL="https://depot.galaxyproject.org/singularity/"
CACHE_DIR="${XDG_CACHE_HOME:-$HOME/.cache}/galaxy_singularity_depot"
CACHE_FILE="$CACHE_DIR/index.tsv"
CACHE_MINUTES=1440   # re-download the container list after 24 hours
PAGE_SIZE=20
OUT_DIR="."
REFRESH=0

usage() {
    cat <<EOF
Usage: $(basename "$0") [-r] [-o DIR] [keyword ...]
       $(basename "$0") -c FILE.sif

Search $BASE_URL
and download a container as a .sif file.

Options:
  -c FILE  validate a container downloaded earlier
  -o DIR   save downloads in DIR (default: current directory)
  -r       refresh the cached container list now
  -h       show this help

If several keywords are given, a container name must contain all of them.
EOF
}

die() { echo "Error: $*" >&2; exit 1; }

# Read one line from the user; leave the program on end-of-input (Ctrl-D).
ask() {
    read -r -p "$1" REPLY || { echo; exit 0; }
    REPLY="${REPLY%$'\r'}"
}

# fetch URL FILE - download URL to FILE, resuming if FILE is partly there.
fetch() {
    if command -v curl >/dev/null 2>&1; then
        curl -fL --retry 3 -C - --progress-bar -o "$2" "$1"
    else
        wget -c -O "$2" "$1"
    fi
}

# The listing is sent without a total size, so a progress bar would be meaningless.
fetch_quietly() {
    if command -v curl >/dev/null 2>&1; then
        curl -fsSL --retry 3 --compressed -o "$2" "$1"
    else
        wget -q -O "$2" "$1"
    fi
}

human_size() {
    awk -v b="$1" 'BEGIN {
        split("B KB MB GB TB", u, " "); i = 1
        while (b >= 1024 && i < 5) { b /= 1024; i++ }
        printf (i == 1 ? "%d %s" : "%.1f %s"), b, u[i]
    }'
}

sha256_of() {
    if command -v sha256sum >/dev/null 2>&1; then
        sha256sum < "$1" | awk '{ print $1 }'
    elif command -v shasum >/dev/null 2>&1; then
        shasum -a 256 < "$1" | awk '{ print $1 }'
    else
        return 1
    fi
}

# Does the file start like a container image (SIF, or an older SquashFS image)?
is_image() {
    head -c 64 "$1" | LC_ALL=C grep -a -q 'SIF_MAGIC' ||
        [ "$(head -c 4 "$1" | tr -d '\0')" = "hsqs" ]
}

# If Apptainer or Singularity is installed, check that it can read the image.
runtime_check() {
    local tool
    for tool in apptainer singularity; do
        command -v "$tool" >/dev/null 2>&1 || continue
        if "$tool" inspect "$1" >/dev/null; then
            echo "  OK      $tool can read the image"
            return 0
        fi
        echo "  FAILED  $tool could not read the image" >&2
        return 1
    done
    echo "  skipped runtime check (apptainer/singularity not found)"
}

# check_file FILE - re-validate an earlier download (the -c option).
check_file() {
    local file=$1 saved now result=0
    [ -f "$file" ] || die "no such file: $file"
    echo "Checking $file"

    if is_image "$file"; then
        echo "  OK      file starts like a container image"
    else
        echo "  FAILED  not a SIF or SquashFS image" >&2
        result=1
    fi

    if [ -f "$file.sha256" ]; then
        saved=$(awk 'NR == 1 { print $1 }' "$file.sha256")
        if ! now=$(sha256_of "$file"); then
            echo "  FAILED  no sha256sum or shasum program to compare checksums" >&2
            result=1
        elif [ "$now" = "$saved" ]; then
            echo "  OK      SHA-256 matches the one recorded at download"
        else
            echo "  FAILED  SHA-256 differs: the file has changed since download" >&2
            result=1
        fi
    else
        echo "  skipped checksum (no $file.sha256)"
    fi

    runtime_check "$file" || result=1
    return "$result"
}

# Turn the depot's HTML directory listing into: name <TAB> href <TAB> date <TAB> bytes
# The name is decoded from the link itself, because long display names are cut short.
parse_index() {
    awk '
    function hexval(c) { return index("0123456789abcdef", tolower(c)) - 1 }
    function urldecode(s,    out) {
        out = ""
        while (match(s, /%[0-9A-Fa-f][0-9A-Fa-f]/)) {
            out = out substr(s, 1, RSTART - 1) \
                  sprintf("%c", 16 * hexval(substr(s, RSTART+1, 1)) + hexval(substr(s, RSTART+2, 1)))
            s = substr(s, RSTART + 3)
        }
        return out s
    }
    { sub(/\r$/, "") }                         # the listing may use Windows line endings
    /^<a href="/ {
        href = $0
        sub(/^<a href="/, "", href)
        sub(/".*/, "", href)
        if (href ~ /\/$/) next                 # skip folders such as ../ and bin/
        rest = $0
        sub(/.*<\/a>/, "", rest)
        n = split(rest, f, " ")
        if (n < 3) next
        printf "%s\t%s\t%s\t%s\n", urldecode(href), href, f[1], f[3]
    }'
}

update_index() {
    mkdir -p "$CACHE_DIR" || die "cannot create $CACHE_DIR"

    if [ "$REFRESH" -eq 0 ] && [ -s "$CACHE_FILE" ] &&
       [ -n "$(find "$CACHE_FILE" -mmin -"$CACHE_MINUTES" 2>/dev/null)" ]; then
        return
    fi

    echo "Fetching the container list (it is large, so this can take a minute)..."
    rm -f "$CACHE_DIR/index.html"
    if fetch_quietly "$BASE_URL" "$CACHE_DIR/index.html" &&
       parse_index < "$CACHE_DIR/index.html" > "$CACHE_FILE.tmp" &&
       [ -s "$CACHE_FILE.tmp" ] &&
       grep -qi '</html>' "$CACHE_DIR/index.html"; then
        mv "$CACHE_FILE.tmp" "$CACHE_FILE"
    elif [ -s "$CACHE_FILE" ]; then
        echo "Warning: could not refresh the list; using the older cached copy." >&2
    else
        die "could not download the container list from $BASE_URL"
    fi
    rm -f "$CACHE_DIR/index.html" "$CACHE_FILE.tmp"
}

# search "word1 word2" - find containers whose name contains every word, and
# write two files:
#   $WORK/rows   rank, sortable date, tool, name, href, date, bytes
#   $WORK/tools  tool, number of matching versions, rank, newest date
# The "tool" is the part of the name before ':'. Both files list the best
# matches first: 0 exact tool name, 1 tool name starts with a word, 2 a later
# part of the tool name starts with it, 3 it is inside the tool name,
# 4 it matches only when - and _ are ignored, 5 matches the version/build only.
search() {
    QUERY="$1" awk -F '\t' '
    function squash(s) { gsub(/[-_]/, "", s); return s }
    function wordrank(tool, w,    p, rest) {
        if (tool == w) return 0
        if (index(tool, w) == 1) return 1
        rest = tool
        while ((p = index(rest, w)) > 0) {
            if (p > 1 && index("-_.", substr(rest, p - 1, 1))) return 2
            rest = substr(rest, p + 1)
        }
        if (index(tool, w)) return 3
        if (w ~ /[a-z]/ && squash(w) != "" && index(squash(tool), squash(w))) return 4
        return 5
    }
    { sub(/\r$/, "") }                         # also repairs a list cached by an older version
    BEGIN {
        n = split(tolower(ENVIRON["QUERY"]), words, " ")
        split("jan feb mar apr may jun jul aug sep oct nov dec", m, " ")
        for (i = 1; i <= 12; i++) month[m[i]] = sprintf("%02d", i)
    }
    {
        name = tolower($1)
        tool = name; sub(/:.*/, "", tool)
        best = 5
        for (i = 1; i <= n; i++) {
            r = wordrank(tool, words[i])
            if (r == 5 && !index(name, words[i])) next
            if (r < best) best = r
        }
        split($3, d, "-")
        shown = $1; sub(/:.*/, "", shown)
        printf "%d\t%s%s%s\t%s\t%s\n", best, d[3], month[tolower(d[2])], d[1], shown, $0
    }' "$CACHE_FILE" |
        LC_ALL=C sort -t $'\t' -k1,1n -k3,3f -k3,3 -k2,2r -k4,4r > "$WORK/rows"

    awk -F '\t' -v OFS='\t' '
    !($3 in count) { order[++n] = $3; rank[$3] = $1 }
    { count[$3]++; if ($2 > key[$3]) { key[$3] = $2; newest[$3] = $6 } }
    END { for (i = 1; i <= n; i++) { t = order[i]; print t, count[t], rank[t], newest[t] } }
    ' "$WORK/rows" > "$WORK/tools"
}

# versions TOOL - write that tool's matching containers, newest first.
versions() {
    TOOL="$1" awk -F '\t' -v OFS='\t' '$3 == ENVIRON["TOOL"] { print $4, $5, $6, $7 }' \
        "$WORK/rows" > "$WORK/versions"
}

# load FILE - read the lines of FILE into the LIST array.
load() {
    LIST=()
    local line
    while IFS= read -r line; do
        LIST+=("$line")
    done < "$1"
}

# show_page tools|versions FIRST COUNT - print COUNT rows of LIST from FIRST.
show_page() {
    local view=$1 start=$2 count=$3 total=${#LIST[@]} i name a b c
    local labels=("exact name" "starts with" "word in name" "inside name"
                  "ignoring - _" "version/build")
    if [ "$view" = tools ]; then
        printf '\n%5s  %-50s %8s  %-12s %s\n' "No." "Tool" "Versions" "Newest" "Match"
    else
        printf '\n%5s  %-60s %-12s %10s\n' "No." "Container" "Date" "Size"
    fi
    for ((i = start; i < start + count && i < total; i++)); do
        if [ "$view" = tools ]; then
            IFS=$'\t' read -r name a b c <<< "${LIST[i]}"
            printf '%5d  %-50s %8d  %-12s %s\n' $((i + 1)) "$name" "$a" "$c" "${labels[b]}"
        else
            IFS=$'\t' read -r name a b c <<< "${LIST[i]}"
            printf '%5d  %-60s %-12s %10s\n' $((i + 1)) "$name" "$b" "$(human_size "$c")"
        fi
    done
    printf '\nShowing %d-%d of %d %s.\n' $((start + 1)) "$i" "$total" "$view"
}

download() {
    local name href date bytes target part have sum
    IFS=$'\t' read -r name href date bytes <<< "$1"
    bytes=${bytes//[!0-9]/}
    case "$bytes" in
        ""|0*) echo "Error: the depot listing has no valid size for $name; run with -r to refresh it." >&2
               return 1 ;;
    esac

    # ':' is not allowed in Windows file names, so replace it with '_'.
    target="$OUT_DIR/${name//:/_}"
    case "$target" in
        *.sif) ;;
        *) target="$target.sif" ;;
    esac
    part="$target.part"

    echo
    echo "Container : $name"
    echo "Size      : $(human_size "$bytes")"
    echo "Save as   : $target"
    if [ -e "$target" ]; then
        ask "That file already exists. Overwrite it? [y/N] "
    else
        ask "Download? [y/N] "
    fi
    case "$REPLY" in
        [Yy]*) ;;
        *) echo "Not downloaded."; return 1 ;;
    esac

    mkdir -p "$OUT_DIR" || die "cannot create $OUT_DIR"

    have=0
    [ -f "$part" ] && have=$(($(wc -c < "$part")))
    if [ "$have" -gt "$bytes" ]; then
        rm -f "$part"
        have=0
    fi
    if [ "$have" -lt "$bytes" ]; then
        fetch "$BASE_URL$href" "$part" || {
            echo "Download failed. Select the same container again to resume." >&2
            return 1
        }
    fi

    if [ ! -f "$part" ]; then
        echo "Download failed: $part was not created. Check that $OUT_DIR is writable." >&2
        return 1
    fi
    have=$(($(wc -c < "$part")))
    if [ "$have" -ne "$bytes" ]; then
        echo "Size mismatch: got $have bytes, expected $bytes." >&2
        echo "Run again with -r to refresh the list; delete $part to start afresh." >&2
        return 1
    fi

    echo "Validating..."
    echo "  OK      size matches the depot listing ($bytes bytes)"
    if ! is_image "$part"; then
        rm -f "$part"
        echo "  FAILED  not a SIF or SquashFS image; the download was removed." >&2
        return 1
    fi
    echo "  OK      file starts like a container image"

    mv -f "$part" "$target" || return 1
    rm -f "$target.sha256"                     # never keep a stale checksum
    if sum=$(sha256_of "$target"); then
        printf '%s  %s\n' "$sum" "${target##*/}" > "$target.sha256"
        echo "  saved   SHA-256 to $target.sha256"
    fi
    if ! runtime_check "$target"; then
        echo "Saved, but check it before use: $target" >&2
        return 1
    fi
    echo "Done: $target"
}

main() {
    local opt query view tool start total number prompt tool_start
    while getopts ":c:o:rh" opt; do
        case "$opt" in
            c) check_file "$OPTARG"; exit ;;
            o) OUT_DIR="$OPTARG" ;;
            r) REFRESH=1 ;;
            h) usage; exit 0 ;;
            :) die "option -$OPTARG needs a value" ;;
            *) usage >&2; exit 1 ;;
        esac
    done
    shift $((OPTIND - 1))
    query="$*"

    command -v curl >/dev/null 2>&1 || command -v wget >/dev/null 2>&1 ||
        die "please install curl or wget"

    update_index

    WORK=$(mktemp -d) || die "cannot create a temporary folder"
    trap 'rm -rf "$WORK"' EXIT

    while true; do
        while [ -z "${query// /}" ]; do
            echo
            ask "Search keyword(s), or q to quit: "
            query="$REPLY"
        done
        case "$query" in q|Q) exit 0 ;; esac

        search "$query"
        if [ ! -s "$WORK/rows" ]; then
            echo "No containers match '$query'."
            query=""
            continue
        fi

        # Start with the list of tools; skip it if only one tool matches.
        view=tools
        tool_start=0
        load "$WORK/tools"
        if [ "${#LIST[@]}" -eq 1 ]; then
            view=versions
            tool="${LIST[0]%%$'\t'*}"
            versions "$tool"
            load "$WORK/versions"
        fi
        start=0
        total=${#LIST[@]}
        show_page "$view" "$start" "$PAGE_SIZE"

        while true; do
            if [ "$view" = tools ]; then
                prompt="Number to see versions"
            else
                prompt="Number to download, b=back to tools"
            fi
            ask "$prompt, Enter/n=next, p=previous, a=all, a word to narrow, s=new search, q=quit: "
            case "$REPLY" in
                q|Q) exit 0 ;;
                s|S) query=""; break ;;
                ""|n|N)
                    [ $((start + PAGE_SIZE)) -lt "$total" ] && start=$((start + PAGE_SIZE))
                    show_page "$view" "$start" "$PAGE_SIZE" ;;
                p|P)
                    start=$((start - PAGE_SIZE))
                    [ "$start" -lt 0 ] && start=0
                    show_page "$view" "$start" "$PAGE_SIZE" ;;
                a|A)
                    show_page "$view" 0 "$total" ;;
                b|B)
                    view=tools
                    start=$tool_start
                    load "$WORK/tools"
                    total=${#LIST[@]}
                    show_page "$view" "$start" "$PAGE_SIZE" ;;
                *[!0-9]*)
                    query="$query $REPLY"; break ;;
                *)
                    number=0
                    [ "${#REPLY}" -le 7 ] && number=$((10#$REPLY))
                    if [ "$number" -lt 1 ] || [ "$number" -gt "$total" ]; then
                        echo "Choose a number from 1 to $total."
                    elif [ "$view" = tools ]; then
                        view=versions
                        tool_start=$start
                        tool="${LIST[number - 1]%%$'\t'*}"
                        versions "$tool"
                        load "$WORK/versions"
                        start=0
                        total=${#LIST[@]}
                        show_page "$view" "$start" "$PAGE_SIZE"
                    else
                        download "${LIST[number - 1]}"
                    fi ;;
            esac
        done
    done
}

main "$@"
