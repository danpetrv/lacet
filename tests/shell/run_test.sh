#!/bin/sh
# kual/pereplet/run.sh in a fake extension directory: environment, tmd, seed, arguments.
set -u
REPO=$(CDPATH='' cd "$(dirname "$0")/../.." && pwd)
LUAJIT=${LUAJIT:-$REPO/.tools/luajit/bin/luajit}
fails=0
pass() { echo "ok   $1"; }
fail() { echo "FAIL $1"; fails=$((fails + 1)); }

# make_ext SERVICES -> prints a new extension dir whose koreader.sh reports what it got.
make_ext() {
    d=$(mktemp -d)
    mkdir -p "$d/koreader"
    cp "$REPO/kual/pereplet/run.sh" "$REPO/kual/pereplet/seed.lua" "$REPO/kual/pereplet/settings.seed.lua" "$d/"
    printf '#!/bin/sh\necho applied >> "$PEREPLET_DIR/applied"\n' > "$d/apply-update.sh"
    ln -s "$LUAJIT" "$d/koreader/luajit"
    {
        echo '#!/bin/sh'
        echo "TOGGLED_SERVICES=\"$1\""
        echo 'echo "services=$TOGGLED_SERVICES"'
        echo 'echo "args=$*"'
        echo 'echo "home=$KO_HOME app=$PEREPLET_APP dir=$PEREPLET_DIR"'
    } > "$d/koreader/koreader.sh"
    chmod +x "$d/koreader/koreader.sh"
    echo "$d"
}

run() { PEREPLET_DIR=$1 sh "$1/run.sh" "$@" 2>&1; }

for case in "tmd stored webreader|stored webreader" "stored tmd webreader|stored webreader" \
    "stored webreader tmd|stored webreader" "stored tmdx webreader|stored tmdx webreader" "tmd|"; do
    before=${case%%|*}
    after=${case#*|}
    d=$(make_ext "$before")
    out=$(PEREPLET_DIR=$d sh "$d/run.sh")
    if printf '%s\n' "$out" | grep -qx "services=$after"; then pass "tmd: '$before' -> '$after'"; else fail "tmd: '$before' gave: $out"; fi
    # A second start changes nothing more.
    cp "$d/koreader/koreader.sh" "$d/before"
    PEREPLET_DIR=$d sh "$d/run.sh" > /dev/null
    if cmp -s "$d/before" "$d/koreader/koreader.sh"; then pass "tmd: second start is a no-op"; else fail "tmd: second start changed the launcher"; fi
    rm -rf "$d"
done

d=$(make_ext "stored")
sed -i '/^TOGGLED_SERVICES=/d' "$d/koreader/koreader.sh"
cp "$d/koreader/koreader.sh" "$d/before"
PEREPLET_DIR=$d sh "$d/run.sh" > /dev/null
if cmp -s "$d/before" "$d/koreader/koreader.sh"; then pass "no TOGGLED_SERVICES line: untouched"; else fail "launcher without the line was changed"; fi
rm -rf "$d"

d=$(make_ext "stored")
out=$(PEREPLET_DIR=$d sh "$d/run.sh")
printf '%s\n' "$out" | grep -qx "args=--kual" && pass "default argument --kual" || fail "default args: $out"
printf '%s\n' "$out" | grep -qx "home=$d/home app=1 dir=$d" && pass "environment" || fail "environment: $out"
[ -f "$d/applied" ] && pass "updates applied before start" || fail "apply-update.sh not run"
[ -f "$d/home/settings.reader.lua" ] && pass "first start writes settings from the seed" || fail "no settings written"
out=$(PEREPLET_DIR=$d sh "$d/run.sh" --asap)
printf '%s\n' "$out" | grep -qx "args=--asap" && pass "passes its arguments on" || fail "args: $out"
rm -rf "$d"

[ $fails -eq 0 ] && echo "run_test: all passed" || echo "run_test: $fails failed"
exit $fails
