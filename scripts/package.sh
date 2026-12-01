#!/bin/sh
# Builds the release files of «Ляссе».
# Usage: scripts/package.sh VERSION KOREADER_ZIP KOREADER_VERSION RELEASES_URL OUT_DIR
#   OUT_DIR/lacet-kindlehf.zip   full install: extensions/pereplet (with KOReader), documents/
#   OUT_DIR/pereplet-update.tar     the plugin alone, for updates over the air
#   OUT_DIR/manifest.json           { version, koreader, sha256, files } of the update archive
# Environment: YANDEX_CLIENT_ID — the app's OAuth client at Yandex (a CI secret, not in git).
#   Without it the build stops, unless PEREPLET_ALLOW_NO_CLIENT_ID=1 (tests, pull requests).
set -eu
CLIENT_ID=$(printf '%s' "${YANDEX_CLIENT_ID:-}" | tr -d ' \t\r\n')
if [ -z "$CLIENT_ID" ] && [ "${PEREPLET_ALLOW_NO_CLIENT_ID:-}" != 1 ]; then
    echo "YANDEX_CLIENT_ID is not set: the package could not sign in to Yandex Books." >&2
    echo "Set it, or PEREPLET_ALLOW_NO_CLIENT_ID=1 for a package without it." >&2
    exit 1
fi
VERSION=$1
KO_ZIP=$2
KO_VERSION=$3
RELEASES=$4
OUT=$5
REPO=$(CDPATH='' cd "$(dirname "$0")/.." && pwd)

rm -rf "$OUT"
mkdir -p "$OUT"
OUT=$(cd "$OUT" && pwd) # absolute: later steps run from other directories
KO_ZIP=$(cd "$(dirname "$KO_ZIP")" && pwd)/$(basename "$KO_ZIP")
PKG="$OUT/package"
EXT="$PKG/extensions/pereplet"
PLUGIN="$EXT/koreader/plugins/pereplet.koplugin"
mkdir -p "$EXT" "$PKG/documents"

# KOReader itself; its own KUAL entry stays out, the app has one of its own.
unzip -q "$KO_ZIP" 'koreader/*' -d "$EXT"

for f in config.xml menu.json run.sh apply-update.sh seed.lua settings.seed.lua; do
    cp "$REPO/kual/pereplet/$f" "$EXT/"
done
cp "$REPO/scriptlet/pereplet.sh" "$PKG/documents/"

cp -R "$REPO/pereplet.koplugin" "$PLUGIN"
echo "$VERSION" > "$PLUGIN/pereplet/VERSION"
echo "$KO_VERSION" > "$PLUGIN/pereplet/KOREADER"
echo "$RELEASES" > "$PLUGIN/pereplet/RELEASES"
if [ -n "$CLIENT_ID" ]; then
    mkdir -p "$PLUGIN/pereplet/providers/yandex"
    printf '%s\n' "$CLIENT_ID" > "$PLUGIN/pereplet/providers/yandex/CLIENT_ID"
fi
# The start-up files ride along with each update; the app puts changed ones in place.
mkdir -p "$PLUGIN/launcher"
for f in run.sh apply-update.sh seed.lua settings.seed.lua config.xml menu.json; do
    cp "$REPO/kual/pereplet/$f" "$PLUGIN/launcher/"
done
cp "$REPO/scriptlet/pereplet.sh" "$REPO/scriptlet/pereplet-books.sh" "$PLUGIN/launcher/"

(cd "$PLUGIN" && tar -cf "$OUT/pereplet-update.tar" .)
DIGEST=$(sha256sum "$OUT/pereplet-update.tar" | cut -d' ' -f1)
FILES=$(cd "$PLUGIN" && find . -type f | sed 's|^\./||' | sort | jq -R . | jq -s -c .)
# The archive of this very release, so a release published meanwhile cannot get in between.
case "$RELEASES" in
    */releases/latest/download) ARCHIVE="${RELEASES%/latest/download}/download/v$VERSION/pereplet-update.tar" ;;
    *) ARCHIVE="$RELEASES/pereplet-update.tar" ;;
esac
jq -n --arg v "$VERSION" --arg k "$KO_VERSION" --arg s "$DIGEST" --argjson f "$FILES" --arg a "$ARCHIVE" \
    '{version: $v, koreader: $k, sha256: $s, files: $f, archive: $a}' > "$OUT/manifest.json"

if command -v zip > /dev/null; then
    (cd "$PKG" && zip -qr "$OUT/lacet-kindlehf.zip" extensions documents)
else
    (cd "$PKG" && python3 -m zipfile -c "$OUT/lacet-kindlehf.zip" extensions documents)
fi
echo "packaged $VERSION into $OUT"
