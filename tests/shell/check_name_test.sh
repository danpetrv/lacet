#!/bin/sh
# scripts/check-name.sh over a directory: the old name in contents and in paths, any case;
# what it lets through (marked lines of Markdown, tests/legacy, binary files).
set -u
REPO=$(CDPATH='' cd "$(dirname "$0")/../.." && pwd)
CHECK="$REPO/scripts/check-name.sh"
fails=0
pass() { echo "ok   $1"; }
fail() { echo "FAIL $1"; fails=$((fails + 1)); }
# The word itself, put together so this file does not carry it.
w=pere
w=${w}plet
W=$(printf '%s' "$w" | tr '[:lower:]' '[:upper:]')

# check NAME EXPECTED_STATUS [GREP]: runs the check on $d, compares the status and the output.
check() {
    out=$(sh "$CHECK" "$d" 2>&1)
    st=$?
    if [ "$st" -ne "$2" ]; then
        fail "$1: status $st, output: $out"
    elif [ -n "${3:-}" ] && ! printf '%s\n' "$out" | grep -qF -- "$3"; then
        fail "$1: no '$3' in: $out"
    else
        pass "$1"
    fi
}

d=$(mktemp -d)
echo 'return {}' > "$d/clean.lua"
check "a clean tree passes" 0 "name ok"
rm -rf "$d"

d=$(mktemp -d)
printf 'local x = 1\nrequire("%s.core")\n' "$w" > "$d/a.lua"
check "the name in a file" 1 "a.lua:2:"
rm -rf "$d"

d=$(mktemp -d)
echo "${W}_DIR=1" > "$d/run.sh"
check "upper case found" 1 "run.sh:1:"
echo 'local Pere''plet = {}' > "$d/b.lua"
rm "$d/run.sh"
check "capitalised found" 1 "b.lua:1:"
rm -rf "$d"

d=$(mktemp -d)
mkdir "$d/x"
echo 'echo hi' > "$d/x/$w.sh"
check "the name in a path" 1 "x/$w.sh"
rm -rf "$d"

d=$(mktemp -d)
printf '# Title\n<!-- old-name -->\nOnce it was %s.\n<!-- /old-name -->\nNow it is not.\n' "$w" > "$d/README.md"
check "marked lines of Markdown pass" 0 "name ok"
printf '%s here\n' "$w" >> "$d/README.md"
check "a line after the marked block is checked" 1 "README.md:6:"
rm -rf "$d"

d=$(mktemp -d)
printf 'a <!-- old-name -->%s<!-- /old-name -->\nInstall into extensions/%s\n' "$w" "$w" > "$d/README.md"
check "markers inside a line exempt nothing" 1 "README.md:1:"
check "markers inside a line do not exempt the lines after" 1 "README.md:2:"
rm -rf "$d"

d=$(mktemp -d)
printf '<!-- old-name -->\nOnce %s.\nInstall into extensions/%s\n' "$w" "$w" > "$d/README.md"
check "an unclosed marker is a finding" 1 "README.md: <!-- old-name --> never closed"
rm -rf "$d"

d=$(mktemp -d)
printf -- '-- <!-- old-name -->\nlocal a = "%s"\n-- <!-- /old-name -->\n' "$w" > "$d/c.lua"
check "markers count only in Markdown" 1 "c.lua:2:"
rm -rf "$d"

d=$(mktemp -d)
mkdir -p "$d/tests/legacy"
echo "require(\"$w.core.err\")" > "$d/tests/legacy/old.lua"
check "tests/legacy is left alone" 0 "name ok"
rm -rf "$d"

d=$(mktemp -d)
printf '\211PNG\r\n\032\n\000%s\000' "$w" > "$d/i.png"
check "binary files are not read" 0 "name ok"
rm -rf "$d"

# Nothing checked is no proof: an empty tree, a repository git cannot list, an unreadable file.
d=$(mktemp -d)
check "an empty tree is a failure, not a pass" 2 "no files to check"
rm -rf "$d"

d=$(mktemp -d)
mkdir "$d/scripts"
cp "$CHECK" "$d/scripts/"
out=$(cd / && sh "$d/scripts/check-name.sh" 2>&1)
st=$?
if [ $st -ne 0 ] && printf '%s\n' "$out" | grep -qF "no files to check"; then
    pass "outside a git repository: a failure"
else
    fail "outside a git repository: status $st, output: $out"
fi
rm -rf "$d"

if [ "$(id -u)" -ne 0 ]; then
    d=$(mktemp -d)
    echo 'return {}' > "$d/locked.lua"
    chmod 000 "$d/locked.lua"
    check "an unreadable file is a finding" 1 "locked.lua: cannot read"
    chmod 600 "$d/locked.lua"
    rm -rf "$d"
fi

[ $fails -eq 0 ] && echo "check_name_test: all passed" || echo "check_name_test: $fails failed"
exit $fails
