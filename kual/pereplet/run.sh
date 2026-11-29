#!/bin/sh
# Starts «Переплёт»: KOReader with its own home directory and the app in charge of the screen.
# Run by KUAL (no arguments) and by the shortcut among the books (--asap).
DIR=${PEREPLET_DIR:-/mnt/us/extensions/pereplet}
export PEREPLET_DIR="$DIR"
export PEREPLET_APP=1
export KO_HOME="$DIR/home"
mkdir -p "$KO_HOME"

# A downloaded update takes its place before KOReader loads the plugin.
sh "$DIR/apply-update.sh"

# Our KOReader settings: the seed shipped with this version, merged into the user's settings
# only where the seed itself changed since the last start.
SEED="$DIR/settings.seed.lua"
LAST="$KO_HOME/settings.seed.lua"
CURRENT="$KO_HOME/settings.reader.lua"
if [ -f "$SEED" ] && ! cmp -s "$SEED" "$LAST"; then
    if [ -f "$CURRENT" ]; then
        (cd "$DIR/koreader" && ./luajit "$DIR/seed.lua" "$SEED" "$LAST" "$CURRENT") && cp "$SEED" "$LAST"
    else
        cp "$SEED" "$CURRENT" && cp "$SEED" "$LAST"
    fi
fi

# KOReader stops the Kindle's services on start. Stopped while busy, the transfer daemon (tmd)
# crashes on a Kindle Basic 2024 and leaves a crash report among the books, so it keeps running.
KO_SH="$DIR/koreader/koreader.sh"
if grep -q '^TOGGLED_SERVICES="' "$KO_SH" 2>/dev/null; then
    awk '
        /^TOGGLED_SERVICES="/ {
            rest = substr($0, length("TOGGLED_SERVICES=\"") + 1)
            q = index(rest, "\"")
            list = substr(rest, 1, q - 1)
            tail = substr(rest, q)
            n = split(list, words, " ")
            out = ""
            for (i = 1; i <= n; i++) if (words[i] != "tmd") out = out (out == "" ? "" : " ") words[i]
            print "TOGGLED_SERVICES=\"" out tail
            next
        }
        { print }
    ' "$KO_SH" > "$KO_SH.new"
    if cmp -s "$KO_SH" "$KO_SH.new"; then
        rm -f "$KO_SH.new"
    else
        # Replaced by a rename, never rewritten in place: a power cut here must not leave
        # KOReader's start script cut short.
        chmod +x "$KO_SH.new"
        sync
        mv -f "$KO_SH.new" "$KO_SH"
        sync
    fi
fi

[ $# -eq 0 ] && set -- --kual
exec "$DIR/koreader/koreader.sh" "$@"
