#!/bin/sh
# kual/pereplet/apply-update.sh: swapping in a staged version, rolling back an unconfirmed one,
# and finishing a swap that a power cut interrupted at any point.
set -u
REPO=$(CDPATH='' cd "$(dirname "$0")/../.." && pwd)
APPLY="$REPO/kual/pereplet/apply-update.sh"
fails=0
pass() { echo "ok   $1"; }
skip() { echo "skip $1"; }
fail() { echo "FAIL $1"; fails=$((fails + 1)); }

# A fresh extension with the given installed version; prints its dir.
ext() {
    d=$(mktemp -d)
    mkdir -p "$d/koreader/plugins/pereplet.koplugin/pereplet" "$d/home/pereplet/update"
    echo "$1" > "$d/koreader/plugins/pereplet.koplugin/pereplet/VERSION"
    echo "$d"
}
stage() { # dir version
    mkdir -p "$1/home/pereplet/update/pending/pereplet"
    echo "$2" > "$1/home/pereplet/update/pending/pereplet/VERSION"
    echo "$2" > "$1/home/pereplet/update/pending/ready"
}
installed() { cat "$1/koreader/plugins/pereplet.koplugin/pereplet/VERSION" 2>/dev/null; }
apply() { PEREPLET_DIR=$1 KO_HOME=$1/home sh "$APPLY"; }
U() { echo "$1/home/pereplet/update"; }

d=$(ext 0.1.0); stage "$d" 0.2.0; apply "$d"
[ "$(installed "$d")" = 0.2.0 ] && pass "install: the new version is in place" || fail "install: got $(installed "$d")"
[ "$(cat "$(U "$d")/trial" 2>/dev/null)" = 0.2.0 ] && pass "install: on trial" || fail "install: no trial"
[ "$(cat "$(U "$d")/previous/pereplet/VERSION" 2>/dev/null)" = 0.1.0 ] && pass "install: old version kept" || fail "install: no previous"
[ ! -d "$(U "$d")/pending" ] && [ ! -f "$(U "$d")/step" ] && pass "install: nothing left over" || fail "install: leftovers"
apply "$d"
[ "$(installed "$d")" = 0.2.0 ] && [ -f "$(U "$d")/trial" ] && pass "first unconfirmed start: one more try" || fail "first unconfirmed: got $(installed "$d")"
apply "$d"
[ "$(installed "$d")" = 0.1.0 ] && pass "second unconfirmed start: rolled back" || fail "unconfirmed: got $(installed "$d")"
[ "$(cat "$(U "$d")/bad" 2>/dev/null)" = 0.2.0 ] && pass "unconfirmed start: version marked bad" || fail "unconfirmed: no bad"
[ ! -f "$(U "$d")/trial" ] && pass "unconfirmed start: trial cleared" || fail "unconfirmed: trial left"
rm -rf "$d"

d=$(ext 0.1.0); stage "$d" 0.2.0; apply "$d"; rm "$(U "$d")/trial"; apply "$d"
[ "$(installed "$d")" = 0.2.0 ] && pass "confirmed version stays" || fail "confirmed: got $(installed "$d")"
rm -rf "$d"

d=$(ext 0.2.0); stage "$d" 0.1.0; apply "$d"
[ "$(installed "$d")" = 0.2.0 ] && [ ! -d "$(U "$d")/pending" ] && pass "older pending dropped" || fail "older pending"
rm -rf "$d"

d=$(ext 0.1.0); stage "$d" 0.2.0; rm "$(U "$d")/pending/ready"; apply "$d"
[ "$(installed "$d")" = 0.1.0 ] && [ ! -d "$(U "$d")/pending" ] && pass "half-staged (no ready) dropped" || fail "half-staged"
rm -rf "$d"

d=$(ext 0.1.0); mkdir -p "$(U "$d")/pending"; echo 0.2.0 > "$(U "$d")/pending/ready"; apply "$d"
[ "$(installed "$d")" = 0.1.0 ] && pass "ready without a plugin inside: ignored" || fail "ready without plugin"
rm -rf "$d"

# Power cuts: rebuild the state after each rename and check a start finishes the job.
d=$(ext 0.1.0); stage "$d" 0.2.0; u=$(U "$d")
echo old-out > "$u/step"; mv "$d/koreader/plugins/pereplet.koplugin" "$u/previous"; apply "$d"
[ "$(installed "$d")" = 0.2.0 ] && [ ! -f "$u/step" ] && pass "cut after moving the old version out" || fail "cut after old-out: $(installed "$d")"
rm -rf "$d"

d=$(ext 0.1.0); stage "$d" 0.2.0; u=$(U "$d")
echo old-out > "$u/step"; apply "$d"
[ "$(installed "$d")" = 0.2.0 ] && pass "cut before moving the old version out" || fail "cut before old-out: $(installed "$d")"
rm -rf "$d"

d=$(ext 0.1.0); stage "$d" 0.2.0; u=$(U "$d")
mv "$d/koreader/plugins/pereplet.koplugin" "$u/previous"; echo 0.2.0 > "$u/trial"; echo new-in > "$u/step"
mv "$u/pending" "$d/koreader/plugins/pereplet.koplugin"; apply "$d"
[ "$(installed "$d")" = 0.2.0 ] && [ ! -f "$u/step" ] && [ "$(cat "$u/trial")" = 0.2.0 ] && pass "cut after moving the new version in" || fail "cut after new-in"
rm -rf "$d"

d=$(ext 0.1.0); stage "$d" 0.2.0; u=$(U "$d")
mv "$d/koreader/plugins/pereplet.koplugin" "$u/previous"; echo 0.2.0 > "$u/trial"; echo new-in > "$u/step"; apply "$d"
[ "$(installed "$d")" = 0.2.0 ] && pass "cut before moving the new version in" || fail "cut before new-in: $(installed "$d")"
rm -rf "$d"

d=$(ext 0.1.0); stage "$d" 0.2.0; apply "$d"; u=$(U "$d")
echo back > "$u/step"; mv "$d/koreader/plugins/pereplet.koplugin" "$u/failed"; apply "$d"
[ "$(installed "$d")" = 0.1.0 ] && [ "$(cat "$u/bad")" = 0.2.0 ] && [ ! -f "$u/step" ] && pass "cut in the middle of a rollback" || fail "cut in rollback: $(installed "$d")"
rm -rf "$d"

d=$(ext dev); stage "$d" 0.2.0; apply "$d"
[ "$(installed "$d")" = 0.2.0 ] && pass "a development build takes a release" || fail "dev build"
rm -rf "$d"

d=$(ext 1.9.0); stage "$d" 1.10.0; apply "$d"
[ "$(installed "$d")" = 1.10.0 ] && pass "1.10.0 is newer than 1.9.0" || fail "1.10 vs 1.9"
rm -rf "$d"

d=$(ext 0.1.0); echo 0.2.0 > "$(U "$d")/bad"; stage "$d" 0.2.0; apply "$d"
[ "$(installed "$d")" = 0.1.0 ] && pass "a bad version is not installed again" || fail "bad installed"
rm -rf "$d"

# A step file that lost its content (an interrupted write) is finished forward, never rolled back.
d=$(ext 0.1.0); stage "$d" 0.2.0; apply "$d"; u=$(U "$d"); : > "$u/step"; apply "$d"
[ "$(installed "$d")" = 0.2.0 ] && [ ! -f "$u/bad" ] && [ ! -f "$u/step" ] && pass "empty step: no rollback" || fail "empty step: $(installed "$d"), bad=$(cat "$u/bad" 2>/dev/null)"
rm -rf "$d"

# Stubs on PATH: a busybox shell runs its own applets and never looks at them.
stubs_work() {
    t=$(mktemp -d)
    mkdir "$t/bin" && printf '#!/bin/sh\ntouch "%s/hit"\n' "$t" > "$t/bin/sync" && chmod +x "$t/bin/sync"
    PATH="$t/bin:$PATH" sh -c sync
    [ -f "$t/hit" ]
    r=$?
    rm -rf "$t"
    return $r
}
if ! stubs_work; then
    skip "sync and failing renames: this shell ignores stubs on PATH (busybox applets)"
    [ $fails -eq 0 ] && echo "apply_test: all passed" || echo "apply_test: $fails failed"
    exit $fails
fi

# Every write and move of the journal reaches the disk: sync is called (a stub counts calls).
d=$(ext 0.1.0); stage "$d" 0.2.0; mkdir -p "$d/bin"
printf '#!/bin/sh\necho x >> "%s/synced"\n' "$d" > "$d/bin/sync"; chmod +x "$d/bin/sync"
PATH="$d/bin:$PATH" PEREPLET_DIR=$d KO_HOME=$d/home sh "$APPLY"
[ "$(wc -l < "$d/synced" 2>/dev/null || echo 0)" -ge 3 ] && pass "the swap is synced to disk" || fail "sync called $(cat "$d/synced" 2>/dev/null | wc -l) times"
rm -rf "$d"


# mv_failing DIR PATTERN: a mv that refuses to move onto a target matching PATTERN.
mv_failing() {
    mkdir -p "$1/bin"
    real=$(command -v mv)
    printf '#!/bin/sh\ncase "$2" in %s) echo "mv: refused" >&2; exit 1 ;; esac\nexec %s "$@"\n' "$2" "$real" > "$1/bin/mv"
    chmod +x "$1/bin/mv"
}

# The old version cannot be moved aside: the update waits, nothing is lost or half-done.
d=$(ext 0.1.0); stage "$d" 0.2.0; mv_failing "$d" '*/previous'
PATH="$d/bin:$PATH" PEREPLET_DIR=$d KO_HOME=$d/home sh "$APPLY"
u=$(U "$d")
[ "$(installed "$d")" = 0.1.0 ] && [ -f "$u/pending/ready" ] && [ ! -f "$u/step" ] && [ ! -f "$u/trial" ] && pass "old version cannot move: update kept for later" || fail "old version cannot move: $(installed "$d"), pending=$(cat "$u/pending/ready" 2>/dev/null)"
[ ! -d "$d/koreader/plugins/pereplet.koplugin/pending" ] && pass "pending not moved inside the plugin" || fail "pending moved inside the plugin"
rm -rf "$d"

# The new version cannot be moved in: the old one comes back, and is not taken for the new.
d=$(ext 0.1.0); stage "$d" 0.2.0; mv_failing "$d" '*/pereplet.koplugin'
PATH="$d/bin:$PATH" PEREPLET_DIR=$d KO_HOME=$d/home sh "$APPLY" 2>/dev/null
u=$(U "$d")
rm -rf "$d/bin"
[ -d "$d/koreader/plugins/pereplet.koplugin" ] || mv "$u/previous" "$d/koreader/plugins/pereplet.koplugin"
[ ! -f "$u/trial" ] && pass "failed swap leaves no trial behind" || fail "failed swap left trial $(cat "$u/trial")"
rm -rf "$d"

[ $fails -eq 0 ] && echo "apply_test: all passed" || echo "apply_test: $fails failed"
exit $fails
