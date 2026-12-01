#!/bin/sh
# Builds the release files of «Ляссе».
# Usage: scripts/package.sh VERSION KOREADER_ZIP KOREADER_VERSION RELEASES_URL OUT_DIR
#   OUT_DIR/lacet-kindlehf.zip   full install: extensions/lacet (with KOReader), documents/
#   OUT_DIR/lacet-update.tar     the plugin alone, for updates over the air
#   OUT_DIR/lacet-manifest.json  { version, koreader, sha256, files, archive } of the update archive
#   OUT_DIR/manifest.json        a stub for copies before 0.9.0: they must be reinstalled
# Environment: YANDEX_CLIENT_ID — the app's OAuth client at Yandex (a CI secret, not in git).
#   Without it the build stops, unless LACET_ALLOW_NO_CLIENT_ID=1 (tests, pull requests).
set -eu
CLIENT_ID=$(printf '%s' "${YANDEX_CLIENT_ID:-}" | tr -d ' \t\r\n')
if [ -z "$CLIENT_ID" ] && [ "${LACET_ALLOW_NO_CLIENT_ID:-}" != 1 ]; then
    echo "YANDEX_CLIENT_ID is not set: the package could not sign in to Yandex Books." >&2
    echo "Set it, or LACET_ALLOW_NO_CLIENT_ID=1 for a package without it." >&2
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
EXT="$PKG/extensions/lacet"
PLUGIN="$EXT/koreader/plugins/lacet.koplugin"
mkdir -p "$EXT" "$PKG/documents"

# KOReader itself; its own KUAL entry stays out, the app has one of its own.
unzip -q "$KO_ZIP" 'koreader/*' -d "$EXT"

for f in config.xml menu.json run.sh apply-update.sh seed.lua settings.seed.lua; do
    cp "$REPO/kual/lacet/$f" "$EXT/"
done
cp "$REPO/scriptlet/lacet.sh" "$PKG/documents/"

cp -R "$REPO/lacet.koplugin" "$PLUGIN"
echo "$VERSION" > "$PLUGIN/lacet/VERSION"
echo "$KO_VERSION" > "$PLUGIN/lacet/KOREADER"
echo "$RELEASES" > "$PLUGIN/lacet/RELEASES"
if [ -n "$CLIENT_ID" ]; then
    mkdir -p "$PLUGIN/lacet/providers/yandex"
    printf '%s\n' "$CLIENT_ID" > "$PLUGIN/lacet/providers/yandex/CLIENT_ID"
fi
# The start-up files ride along with each update; the app puts changed ones in place.
mkdir -p "$PLUGIN/launcher"
for f in run.sh apply-update.sh seed.lua settings.seed.lua config.xml menu.json; do
    cp "$REPO/kual/lacet/$f" "$PLUGIN/launcher/"
done
cp "$REPO/scriptlet/lacet.sh" "$REPO/scriptlet/lacet-books.sh" "$PLUGIN/launcher/"

(cd "$PLUGIN" && tar -cf "$OUT/lacet-update.tar" .)
DIGEST=$(sha256sum "$OUT/lacet-update.tar" | cut -d' ' -f1)
FILES=$(cd "$PLUGIN" && find . -type f | sed 's|^\./||' | sort | jq -R . | jq -s -c .)
# The archive of this very release, so a release published meanwhile cannot get in between.
case "$RELEASES" in
    */releases/latest/download) ARCHIVE="${RELEASES%/latest/download}/download/v$VERSION/lacet-update.tar" ;;
    *) ARCHIVE="$RELEASES/lacet-update.tar" ;;
esac
jq -n --arg v "$VERSION" --arg k "$KO_VERSION" --arg s "$DIGEST" --argjson f "$FILES" --arg a "$ARCHIVE" \
    '{version: $v, koreader: $k, sha256: $s, files: $f, archive: $a}' > "$OUT/lacet-manifest.json"

# Copies before 0.9.0 live in other folders and read manifest.json; this version cannot go
# there by an update. A KOReader that is not theirs makes them say «установите вручную»; no
# digest and no archive make sure nothing would ever be installed even so.
STUB_ARCHIVE="${ARCHIVE%/*}/reinstall-required"
jq -n --arg v "$VERSION" --arg s "$(printf '%064d' 0)" --arg a "$STUB_ARCHIVE" \
    '{version: $v, koreader: "reinstall", sha256: $s, files: ["main.lua"], archive: $a}' > "$OUT/manifest.json"

if command -v zip > /dev/null; then
    (cd "$PKG" && zip -qr "$OUT/lacet-kindlehf.zip" extensions documents)
else
    (cd "$PKG" && python3 -m zipfile -c "$OUT/lacet-kindlehf.zip" extensions documents)
fi
echo "packaged $VERSION into $OUT"
