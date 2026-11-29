#!/bin/sh
# Puts a downloaded version of the plugin in place before KOReader starts, and takes it back
# if it never proved itself. Every move is a rename, and the step about to happen is written
# down first, so a power cut at any point is finished on the next start.
#
# In $KO_HOME/pereplet/update:
#   pending/   the new version, complete once pending/ready (its version) exists
#   previous/  the version before the last swap
#   trial      a swapped-in version that has not yet shown it works (the app removes it)
#   trial.retry  that version already had one unconfirmed start; the next one rolls it back
#   bad        a version that failed here; it is not installed again
#   step       old-out | new-in | back: the move in progress
DIR=${PEREPLET_DIR:-/mnt/us/extensions/pereplet}
KO_HOME=${KO_HOME:-$DIR/home}
P="$DIR/koreader/plugins/pereplet.koplugin"
U="$KO_HOME/pereplet/update"
[ -d "$U" ] || exit 0

# newer A B: A is a release version greater than B (B may be anything, such as "dev").
newer() {
    awk -v a="$1" -v b="$2" 'BEGIN {
        if (a !~ /^[0-9]+\.[0-9]+\.[0-9]+$/) exit 1
        if (b !~ /^[0-9]+\.[0-9]+\.[0-9]+$/) exit 0
        split(a, x, "."); split(b, y, ".")
        for (i = 1; i <= 3; i++) {
            if (x[i] + 0 > y[i] + 0) exit 0
            if (x[i] + 0 < y[i] + 0) exit 1
        }
        exit 1
    }'
}

# note FILE TEXT: writes FILE whole or not at all, and makes it reach the disk. A Kindle can
# lose its page cache to a hard reset; FAT32 has no journal of its own.
note() {
    printf '%s\n' "$2" > "$1.tmp"
    sync
    mv "$1.tmp" "$1"
    sync
}

# The new version goes in; the old one is already in previous/.
move_new_in() {
    if [ ! -d "$U/pending" ]; then
        # Nothing to put in: bring the old one back.
        [ -d "$P" ] || mv "$U/previous" "$P"
        rm -f "$U/trial" "$U/step"
        return
    fi
    rm -f "$U/trial.retry"
    note "$U/trial" "$(cat "$U/pending/ready" 2>/dev/null)"
    note "$U/step" new-in
    if ! mv "$U/pending" "$P"; then
        # The new version cannot go in: the old one comes back, and is not on trial.
        rm -f "$U/trial"
        mv "$U/previous" "$P"
    fi
    sync
    rm -f "$P/ready" "$U/step"
    sync
}

# The version on trial failed: the previous one comes back.
roll_back() {
    note "$U/step" back
    if [ -d "$P" ]; then
        rm -rf "$U/failed"
        mv "$P" "$U/failed"
    fi
    mv "$U/previous" "$P"
    [ -f "$U/trial" ] && mv "$U/trial" "$U/bad"
    rm -f "$U/trial.retry"
    sync
    rm -rf "$U/failed"
    rm -f "$U/step"
    sync
}

# 1. Finish a move a power cut interrupted. A swap finished here has not run yet, so it is
# not taken for one that failed.
step=$(cat "$U/step" 2>/dev/null)
case $step in
    old-out)
        if [ -d "$P" ]; then
            rm -rf "$U/previous"
            mv "$P" "$U/previous"
        fi
        move_new_in
        ;;
    new-in)
        if [ ! -d "$P" ]; then
            if [ -d "$U/pending" ]; then mv "$U/pending" "$P"; else mv "$U/previous" "$P"; fi
        fi
        rm -f "$P/ready" "$U/step"
        ;;
    back)
        if [ -d "$U/previous" ]; then
            roll_back
        else
            [ -f "$U/trial" ] && mv "$U/trial" "$U/bad"
            rm -rf "$U/failed"
            rm -f "$U/step"
        fi
        ;;
    *)
        # A step we cannot read (an empty file, say): put a version in place if there is
        # none, and roll nothing back on a guess.
        if [ -f "$U/step" ]; then
            if [ ! -d "$P" ]; then
                if [ -d "$U/pending" ]; then mv "$U/pending" "$P"; else mv "$U/previous" "$P"; fi
            fi
            rm -f "$P/ready" "$U/step"
            sync
            step=unknown
        fi
        ;;
esac

# 2. The version on trial never confirmed it works: take it back.
if [ -f "$U/trial" ] && [ "$step" != old-out ] && [ "$step" != new-in ] && [ "$step" != unknown ]; then
    if [ -d "$U/previous" ] && [ ! -f "$U/trial.retry" ]; then
        # One more try first: a dead battery or a hard reset on the first start is no proof
        # the version is broken, and a version marked bad is never offered again.
        note "$U/trial.retry" 1
    elif [ -d "$U/previous" ]; then
        roll_back
    else
        rm -f "$U/trial"
    fi
fi

# 3. A complete, newer, not-known-bad download goes in.
[ -d "$U/pending" ] || exit 0
version=$(cat "$U/pending/ready" 2>/dev/null)
installed=$(cat "$P/pereplet/VERSION" 2>/dev/null)
if [ -z "$version" ] || [ ! -f "$U/pending/pereplet/VERSION" ] ||
    [ "$version" = "$(cat "$U/bad" 2>/dev/null)" ] || ! newer "$version" "${installed:-none}"; then
    rm -rf "$U/pending"
    exit 0
fi
rm -rf "$U/previous"
note "$U/step" old-out
if ! mv "$P" "$U/previous"; then
    # The old version cannot be moved aside: leave everything as it was, try next start.
    rm -f "$U/step"
    sync
    exit 0
fi
sync
move_new_in
