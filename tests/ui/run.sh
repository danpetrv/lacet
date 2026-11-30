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
# Our seed, plus: the emulated screen is colour, which KOReader asks about once; a Kindle's is not.
sed 's/^}$/    ["color_rendering"] = false,\n}/' "$REPO/kual/pereplet/settings.seed.lua" > "$OUT/home/settings.reader.lua"

# The installed app is 0.1.0; the mock release offers 0.2.0 (and a copy with a wrong digest).
KOREADER_VERSION=v2026.07.1
echo 0.1.0 > "$KO/plugins/pereplet.koplugin/pereplet/VERSION"
echo $KOREADER_VERSION > "$KO/plugins/pereplet.koplugin/pereplet/KOREADER"
echo mock-client > "$KO/plugins/pereplet.koplugin/pereplet/providers/yandex/CLIENT_ID"
MOCK="$OUT/mock"
mkdir -p "$MOCK/release-src" "$MOCK/releases" "$MOCK/releases-bad"
cp -R "$REPO/pereplet.koplugin/." "$MOCK/release-src/"
echo 0.2.0 > "$MOCK/release-src/pereplet/VERSION"
echo $KOREADER_VERSION > "$MOCK/release-src/pereplet/KOREADER"
tar -cf "$MOCK/releases/pereplet-update.tar" -C "$MOCK/release-src" .
cp "$MOCK/releases/pereplet-update.tar" "$MOCK/releases-bad/"
DIGEST=$(sha256sum "$MOCK/releases/pereplet-update.tar" | cut -d' ' -f1)
FILES=$(cd "$MOCK/release-src" && find . -type f | sed 's|^\./||' | sort | sed 's/.*/"&"/' | paste -sd, -)
printf '{"version":"0.2.0","koreader":"%s","sha256":"%s","files":[%s]}\n' $KOREADER_VERSION "$DIGEST" "$FILES" > "$MOCK/releases/manifest.json"
printf '{"version":"0.2.0","koreader":"%s","sha256":"%s","files":[%s]}\n' $KOREADER_VERSION "$(printf '%064d' 0)" "$FILES" > "$MOCK/releases-bad/manifest.json"
PORT=18766
MOCK_DIR="$MOCK" bun "$REPO/tests/mock/server.ts" $PORT > "$OUT/mock.log" 2>&1 &
SERVER=$!
trap 'kill $SERVER 2>/dev/null' EXIT
sleep 1

cd "$KO" || exit 2
{
    env PEREPLET_APP=1 PEREPLET_TEST_OUT="$OUT" KO_HOME="$OUT/home" \
        PEREPLET_UPDATE_URL="http://127.0.0.1:$PORT/releases" \
        PEREPLET_YANDEX_URL="http://127.0.0.1:$PORT/yandex" PEREPLET_SYNC_DELAY=2 \
        PEREPLET_LITRES_URL="http://127.0.0.1:$PORT/litres" \
        EMULATE_READER_W=1072 EMULATE_READER_H=1448 EMULATE_READER_DPI=300 \
        SDL_AUDIODRIVER=dummy \
        timeout 300 xvfb-run -a -s "-screen 0 1072x1448x24" ./luajit reader.lua -d "$OUT/empty" 2>&1
    echo $? > "$OUT/status"
} > "$OUT/koreader.log"
grep -E '\[driver\]|Traceback|attempt to|stack traceback' "$OUT/koreader.log" | head -40
if [ "$(cat "$OUT/status")" = 124 ]; then
    echo "KOReader did not end within the time limit" >&2
    exit 1
fi
test -f "$OUT/PASS"
