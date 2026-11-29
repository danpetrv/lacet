#!/bin/sh
# Runs KOReader for Linux under xvfb with the app and the scenario driver.
# Usage: tests/ui/run.sh KOREADER_DIR OUT_DIR
#   KOREADER_DIR — an unpacked koreader-linux-x86_64 release (its lib/koreader directory).
set -u
KO=$1
OUT=$2
REPO=$(CDPATH='' cd "$(dirname "$0")/../.." && pwd)
rm -rf "$OUT"
mkdir -p "$OUT/empty" "$OUT/home"

rm -rf "$KO/plugins/pereplet.koplugin" "$KO/plugins/pereplet_test.koplugin"
cp -R "$REPO/pereplet.koplugin" "$KO/plugins/"
cp -R "$REPO/tests/ui/pereplet_test.koplugin" "$KO/plugins/"
# The emulated screen is colour, which KOReader asks about once; a Kindle's is not.
cat > "$OUT/home/settings.reader.lua" <<'EOF'
return {
    ["color_rendering"] = false,
    ["language"] = "ru",
    ["start_with"] = "filemanager",
    ["plugins_disabled"] = { ["coverbrowser"] = true },
}
EOF

cd "$KO" || exit 2
{
    env PEREPLET_APP=1 PEREPLET_TEST_OUT="$OUT" KO_HOME="$OUT/home" \
        ${PEREPLET_UPDATE_URL:+PEREPLET_UPDATE_URL=$PEREPLET_UPDATE_URL} \
        EMULATE_READER_W=1072 EMULATE_READER_H=1448 EMULATE_READER_DPI=300 \
        SDL_AUDIODRIVER=dummy \
        timeout 180 xvfb-run -a -s "-screen 0 1072x1448x24" ./luajit reader.lua -d "$OUT/empty" 2>&1
    echo $? > "$OUT/status"
} > "$OUT/koreader.log"
grep -E '\[driver\]|Traceback|attempt to|stack traceback' "$OUT/koreader.log" | head -40
if [ "$(cat "$OUT/status")" = 124 ]; then
    echo "KOReader did not end within the time limit" >&2
    exit 1
fi
test -f "$OUT/PASS"
