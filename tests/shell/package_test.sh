#!/bin/sh
# scripts/package.sh against a small fake KOReader archive: layout, version files, manifest.
set -u
REPO=$(CDPATH='' cd "$(dirname "$0")/../.." && pwd)
fails=0
pass() { echo "ok   $1"; }
fail() { echo "FAIL $1"; fails=$((fails + 1)); }
d=$(mktemp -d)

# The real archive has koreader/ and KOReader's own KUAL entry under extensions/koreader.
mkdir -p "$d/ko/koreader/plugins/hello.koplugin" "$d/ko/extensions/koreader"
echo '#!/bin/sh' > "$d/ko/koreader/koreader.sh"
echo 'return {}' > "$d/ko/koreader/plugins/hello.koplugin/main.lua"
echo 'menu' > "$d/ko/extensions/koreader/menu.json"
(cd "$d/ko" && python3 -m zipfile -c "$d/koreader.zip" koreader extensions)

YANDEX_CLIENT_ID=abc sh "$REPO/scripts/package.sh" 1.2.3 "$d/koreader.zip" v2026.07.1 "https://github.com/me/pereplet/releases/latest/download" "$d/out" > "$d/log" 2>&1
[ $? -eq 0 ] && pass "package.sh succeeds" || { fail "package.sh failed: $(cat "$d/log")"; }

P="$d/out/package"
E="$P/extensions/pereplet"
PL="$E/koreader/plugins/pereplet.koplugin"
for f in config.xml menu.json run.sh apply-update.sh seed.lua settings.seed.lua koreader/koreader.sh; do
    [ -f "$E/$f" ] && pass "extension has $f" || fail "extension lacks $f"
done
[ ! -d "$P/extensions/koreader" ] && pass "KOReader's own KUAL entry is left out" || fail "KOReader's KUAL entry shipped"
[ -f "$P/documents/pereplet.sh" ] && pass "shortcut in documents" || fail "no shortcut"
[ "$(cat "$PL/pereplet/VERSION")" = 1.2.3 ] && pass "VERSION" || fail "VERSION"
[ "$(cat "$PL/pereplet/KOREADER")" = v2026.07.1 ] && pass "KOREADER" || fail "KOREADER"
[ "$(cat "$PL/pereplet/RELEASES")" = "https://github.com/me/pereplet/releases/latest/download" ] && pass "RELEASES" || fail "RELEASES"
for f in run.sh apply-update.sh seed.lua settings.seed.lua config.xml menu.json; do
    cmp -s "$PL/launcher/$f" "$REPO/kual/pereplet/$f" && pass "plugin carries launcher/$f" || fail "launcher/$f"
done
cmp -s "$PL/launcher/pereplet.sh" "$REPO/scriptlet/pereplet.sh" && pass "plugin carries the shortcut" || fail "launcher/pereplet.sh"
cmp -s "$PL/launcher/pereplet-books.sh" "$REPO/scriptlet/pereplet-books.sh" && pass "plugin carries the «Книги» shortcut" || fail "launcher/pereplet-books.sh"
[ "$(cat "$PL/pereplet/providers/yandex/CLIENT_ID" 2>/dev/null)" = abc ] && pass "Yandex client id from the environment" || fail "CLIENT_ID: $(cat "$PL/pereplet/providers/yandex/CLIENT_ID" 2>&1)"
[ -f "$PL/main.lua" ] && [ -f "$PL/pereplet/core/book.lua" ] && pass "plugin code in place" || fail "plugin code missing"

M="$d/out/manifest.json"
[ "$(jq -r .version "$M")" = 1.2.3 ] && [ "$(jq -r .koreader "$M")" = v2026.07.1 ] && pass "manifest version and koreader" || fail "manifest fields"
[ "$(jq -r .archive "$M")" = "https://github.com/me/pereplet/releases/download/v1.2.3/pereplet-update.tar" ] && pass "manifest names the archive of its own release" || fail "archive: $(jq -r .archive "$M")"
[ "$(jq -r .sha256 "$M")" = "$(sha256sum "$d/out/pereplet-update.tar" | cut -d' ' -f1)" ] && pass "manifest digest matches the archive" || fail "digest"
mkdir "$d/unpacked" && tar -xf "$d/out/pereplet-update.tar" -C "$d/unpacked"
missing=0
for f in $(jq -r '.files[]' "$M"); do [ -f "$d/unpacked/$f" ] || missing=$((missing + 1)); done
[ $missing -eq 0 ] && [ "$(jq '.files | length' "$M")" -gt 10 ] && pass "every listed file is in the archive" || fail "$missing listed files missing"
[ "$(cat "$d/unpacked/pereplet/VERSION")" = 1.2.3 ] && pass "update archive is the plugin itself" || fail "update archive layout"
python3 -m zipfile -l "$d/out/lacet-kindlehf.zip" | grep -q "extensions/pereplet/run.sh" && pass "install zip has the extension" || fail "install zip"
python3 -m zipfile -l "$d/out/lacet-kindlehf.zip" | grep -q "documents/pereplet.sh" && pass "install zip has the shortcut" || fail "install zip shortcut"
[ ! -e "$PL/.superpowers" ] && ! find "$PL" -name '*.tmp' | grep -q . && pass "no stray files" || fail "stray files"

# CI passes a relative output directory.
(cd "$d" && PEREPLET_ALLOW_NO_CLIENT_ID=1 sh "$REPO/scripts/package.sh" 1.2.3 koreader.zip v2026.07.1 "https://x.test/r" rel-out > "$d/log2" 2>&1)
[ -f "$d/rel-out/pereplet-update.tar" ] && [ -f "$d/rel-out/lacet-kindlehf.zip" ] && pass "a relative output directory works" || fail "relative output: $(tail -2 "$d/log2")"

# No client id: the build stops and says why, unless told a package without one is fine.
(unset YANDEX_CLIENT_ID; sh "$REPO/scripts/package.sh" 1.2.3 "$d/koreader.zip" v2026.07.1 "https://x.test/r" "$d/no-id" > "$d/log3" 2>&1)
st=$?
[ $st -ne 0 ] && grep -q YANDEX_CLIENT_ID "$d/log3" && pass "no client id: the build fails and names the variable" || fail "no client id: status $st, $(tail -2 "$d/log3")"
(unset YANDEX_CLIENT_ID; PEREPLET_ALLOW_NO_CLIENT_ID=1 sh "$REPO/scripts/package.sh" 1.2.3 "$d/koreader.zip" v2026.07.1 "https://x.test/r" "$d/no-id2" > "$d/log4" 2>&1)
[ $? -eq 0 ] && [ ! -e "$d/no-id2/package/extensions/pereplet/koreader/plugins/pereplet.koplugin/pereplet/providers/yandex/CLIENT_ID" ] && pass "allowed without a client id: built, no file" || fail "allowed without id: $(tail -2 "$d/log4")"

rm -rf "$d"
[ $fails -eq 0 ] && echo "package_test: all passed" || echo "package_test: $fails failed"
exit $fails
