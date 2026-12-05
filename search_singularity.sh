#!/usr/bin/env bash
#
# search_singularity.sh - search the Galaxy Project Singularity depot by
# keyword (case insensitive), pick a container and download it as a .sif file.
#
# Usage: ./search_singularity.sh [-r] [-o DIR] [keyword ...]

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

Search $BASE_URL
and download a container as a .sif file.

Options:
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

# search "word1 word2" - fill the MATCHES array with rows containing every word.
search() {
    MATCHES=()
    local row
    while IFS= read -r row; do
        MATCHES+=("$row")
    done < <(QUERY="$1" awk -F '\t' '
        BEGIN { n = split(tolower(ENVIRON["QUERY"]), words, " ") }
        {
            name = tolower($1)
            for (i = 1; i <= n; i++) if (!index(name, words[i])) next
            print
        }' "$CACHE_FILE")
}

show_page() {
    local start=$1 total=${#MATCHES[@]} i name href date bytes
    printf '\n%5s  %-60s %-12s %10s\n' "No." "Container" "Date" "Size"
    for ((i = start; i < start + PAGE_SIZE && i < total; i++)); do
        IFS=$'\t' read -r name href date bytes <<< "${MATCHES[i]}"
        printf '%5d  %-60s %-12s %10s\n' $((i + 1)) "$name" "$date" "$(human_size "$bytes")"
    done
    printf '\nShowing %d-%d of %d matches.\n' $((start + 1)) "$i" "$total"
}

download() {
    local name href date bytes target part have
    IFS=$'\t' read -r name href date bytes <<< "$1"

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

    have=$(($(wc -c < "$part")))
    if [ "$have" -ne "$bytes" ]; then
        echo "Size mismatch: got $have bytes, expected $bytes." >&2
        echo "Run again with -r to refresh the list; delete $part to start afresh." >&2
        return 1
    fi
    mv -f "$part" "$target" || return 1
    echo "Done: $target"
}

main() {
    local opt query start total
    while getopts ":o:rh" opt; do
        case "$opt" in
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

    while true; do
        while [ -z "${query// /}" ]; do
            echo
            ask "Search keyword(s), or q to quit: "
            query="$REPLY"
        done
        case "$query" in q|Q) exit 0 ;; esac

        search "$query"
        total=${#MATCHES[@]}
        if [ "$total" -eq 0 ]; then
            echo "No containers match '$query'."
            query=""
            continue
        fi

        start=0
        show_page "$start"
        while true; do
            ask "Number to download, Enter/n=next, p=previous, a word to narrow, s=new search, q=quit: "
            case "$REPLY" in
                q|Q) exit 0 ;;
                s|S) query=""; break ;;
                ""|n|N)
                    [ $((start + PAGE_SIZE)) -lt "$total" ] && start=$((start + PAGE_SIZE))
                    show_page "$start" ;;
                p|P)
                    start=$((start - PAGE_SIZE))
                    [ "$start" -lt 0 ] && start=0
                    show_page "$start" ;;
                *[!0-9]*)
                    query="$query $REPLY"; break ;;
                *)
                    if [ "${#REPLY}" -le 7 ] && [ $((10#$REPLY)) -ge 1 ] && [ $((10#$REPLY)) -le "$total" ]; then
                        download "${MATCHES[$((10#$REPLY - 1))]}"
                    else
                        echo "Choose a number from 1 to $total."
                    fi ;;
            esac
        done
    done
}

main "$@"
