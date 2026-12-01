#!/bin/sh
# The app's old inner name must be gone: from the repository's files (no argument) or from
# every file under DIR (a built package). Looks at paths and at the contents of text files,
# in any case. Let through: tests/legacy/ (code of old releases, kept verbatim for tests) and,
# in Markdown, the lines between <!-- old-name --> and <!-- /old-name -->, each alone on its line
# (the name's history); a marker left open is a finding.
# Usage: sh scripts/check-name.sh [DIR]
set -u
# The word, put together so this file does not carry it.
w=pere
w=${w}plet

if [ $# -gt 0 ]; then
    cd "$1" || exit 2
    mode=dir
else
    cd "$(dirname "$0")/.." || exit 2
    mode=repo
fi

files() {
    if [ $mode = repo ]; then git ls-files; else find . -type f | sed 's|^\./||'; fi
}

# text FILE: worth reading. In the repository git knows; in a directory, by the extension.
text() {
    if [ $mode = repo ]; then
        printf '%s\n' "$texts" | grep -qxF -- "$1"
        return
    fi
    case ${1##*/} in
        *.lua | *.sh | *.json | *.xml | *.md | *.css | *.svg | *.txt) return 0 ;;
        *.*) return 1 ;;
        *) return 0 ;;
    esac
}

texts=""
[ $mode = repo ] && texts=$(git grep -I -il -e "$w")

found=$(files | while read -r f; do
    case $f in tests/legacy/*) continue ;; esac
    if printf '%s\n' "$f" | grep -qi -- "$w"; then
        echo "$f: name in the path"
    fi
    text "$f" || continue
    case $f in *.md) md=1 ;; *) md=0 ;; esac
    LC_ALL=C awk -v w="$w" -v md=$md -v f="$f" '
        md && /^[ \t]*<!-- old-name -->[ \t]*$/ { skip = 1; next }
        md && /^[ \t]*<!-- \/old-name -->[ \t]*$/ { skip = 0; next }
        !skip && index(tolower($0), w) { print f ":" NR ": " $0 }
        END { if (skip) print f ": <!-- old-name --> never closed" }
    ' "$f"
done)

if [ -n "$found" ]; then
    printf '%s\n' "$found"
    echo "the old name is still here: $(printf '%s\n' "$found" | wc -l | tr -d ' ') places" >&2
    exit 1
fi
echo "name ok"
