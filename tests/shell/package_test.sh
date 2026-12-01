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

YANDEX_CLIENT_ID=abc sh "$REPO/scripts/package.sh" 1.2.3 "$d/koreader.zip" v2026.07.1 "https://github.com/me/lacet/releases/latest/download" "$d/out" > "$d/log" 2>&1
[ $? -eq 0 ] && pass "package.sh succeeds" || { fail "package.sh failed: $(cat "$d/log")"; }

P="$d/out/package"
E="$P/extensions/lacet"
PL="$E/koreader/plugins/lacet.koplugin"
for f in config.xml menu.json run.sh apply-update.sh seed.lua settings.seed.lua koreader/koreader.sh; do
    [ -f "$E/$f" ] && pass "extension has $f" || fail "extension lacks $f"
done
[ ! -d "$P/extensions/koreader" ] && pass "KOReader's own KUAL entry is left out" || fail "KOReader's KUAL entry shipped"
[ -f "$P/documents/lacet.sh" ] && pass "shortcut in documents" || fail "no shortcut"
[ "$(cat "$PL/lacet/VERSION")" = 1.2.3 ] && pass "VERSION" || fail "VERSION"
[ "$(cat "$PL/lacet/KOREADER")" = v2026.07.1 ] && pass "KOREADER" || fail "KOREADER"
[ "$(cat "$PL/lacet/RELEASES")" = "https://github.com/me/lacet/releases/latest/download" ] && pass "RELEASES" || fail "RELEASES"
for f in run.sh apply-update.sh seed.lua settings.seed.lua config.xml menu.json; do
    cmp -s "$PL/launcher/$f" "$REPO/kual/lacet/$f" && pass "plugin carries launcher/$f" || fail "launcher/$f"
done
cmp -s "$PL/launcher/lacet.sh" "$REPO/scriptlet/lacet.sh" && pass "plugin carries the shortcut" || fail "launcher/lacet.sh"
cmp -s "$PL/launcher/lacet-books.sh" "$REPO/scriptlet/lacet-books.sh" && pass "plugin carries the «Книги» shortcut" || fail "launcher/lacet-books.sh"
[ "$(cat "$PL/lacet/providers/yandex/CLIENT_ID" 2>/dev/null)" = abc ] && pass "Yandex client id from the environment" || fail "CLIENT_ID: $(cat "$PL/lacet/providers/yandex/CLIENT_ID" 2>&1)"
[ -f "$PL/main.lua" ] && [ -f "$PL/lacet/core/book.lua" ] && pass "plugin code in place" || fail "plugin code missing"

M="$d/out/lacet-manifest.json"
# The stub under the old name: copies before 0.9.0 read it and are told to reinstall.
S="$d/out/manifest.json"
[ "$(jq -r .version "$S")" = 1.2.3 ] && [ "$(jq -r .koreader "$S")" = reinstall ] && pass "stub: version and koreader reinstall" || fail "stub: $(cat "$S" 2>&1)"
[ "$(jq -r .sha256 "$S")" = "$(printf '%064d' 0)" ] && [ "$(jq -c .files "$S")" = '["main.lua"]' ] && pass "stub: no digest, one file" || fail "stub digest/files: $(cat "$S" 2>&1)"
[ "$(jq -r .archive "$S")" = "https://github.com/me/lacet/releases/download/v1.2.3/reinstall-required" ] && pass "stub: archive of its release that does not exist" || fail "stub archive: $(jq -r .archive "$S" 2>&1)"
[ "$(jq -r .version "$M")" = 1.2.3 ] && [ "$(jq -r .koreader "$M")" = v2026.07.1 ] && pass "manifest version and koreader" || fail "manifest fields"
[ "$(jq -r .archive "$M")" = "https://github.com/me/lacet/releases/download/v1.2.3/lacet-update.tar" ] && pass "manifest names the archive of its own release" || fail "archive: $(jq -r .archive "$M")"
[ "$(jq -r .sha256 "$M")" = "$(sha256sum "$d/out/lacet-update.tar" | cut -d' ' -f1)" ] && pass "manifest digest matches the archive" || fail "digest"
mkdir "$d/unpacked" && tar -xf "$d/out/lacet-update.tar" -C "$d/unpacked"
missing=0
for f in $(jq -r '.files[]' "$M"); do [ -f "$d/unpacked/$f" ] || missing=$((missing + 1)); done
[ $missing -eq 0 ] && [ "$(jq '.files | length' "$M")" -gt 10 ] && pass "every listed file is in the archive" || fail "$missing listed files missing"
[ "$(cat "$d/unpacked/lacet/VERSION")" = 1.2.3 ] && pass "update archive is the plugin itself" || fail "update archive layout"
# The zip's listing, once: a listing that failed must not read as one without the old name.
Z="$d/zip-list"
if python3 -m zipfile -l "$d/out/lacet-kindlehf.zip" > "$Z" && [ -s "$Z" ]; then pass "install zip lists"; else fail "install zip does not list"; : > "$Z"; fi
for f in extensions/lacet/run.sh extensions/lacet/koreader/plugins/lacet.koplugin/main.lua documents/lacet.sh; do
    grep -q "$f" "$Z" && pass "install zip has $f" || fail "install zip lacks $f"
done
[ ! -e "$PL/.superpowers" ] && ! find "$PL" -name '*.tmp' | grep -q . && pass "no stray files" || fail "stray files"

# Every way in leads to the new folder.
[ "$(jq -r '.items[0].params' "$E/menu.json")" = /mnt/us/extensions/lacet/run.sh ] && pass "KUAL starts extensions/lacet/run.sh" || fail "menu.json: $(jq -r '.items[0].params' "$E/menu.json")"
grep -q '<id>lacet</id>' "$E/config.xml" && pass "KUAL id lacet" || fail "config.xml id"
for s in "$P/documents/lacet.sh" "$PL/launcher/lacet.sh" "$PL/launcher/lacet-books.sh"; do
    grep -qxF 'exec /bin/sh /mnt/us/extensions/lacet/run.sh --asap' "$s" && pass "${s##*/} starts extensions/lacet" || fail "${s##*/}: no exec of extensions/lacet/run.sh"
done
# Nothing of the old name, in the package or in the archive's paths.
sh "$REPO/scripts/check-name.sh" "$P" > "$d/name" 2>&1 && pass "the package is free of the old name" || fail "old name in the package: $(head -5 "$d/name")"
old=pere
old=${old}plet
[ -s "$Z" ] && ! grep -qi "$old" "$Z" && pass "zip paths free of the old name" || fail "old name in the zip's paths (or no listing)"

# CI passes a relative output directory.
(cd "$d" && LACET_ALLOW_NO_CLIENT_ID=1 sh "$REPO/scripts/package.sh" 1.2.3 koreader.zip v2026.07.1 "https://x.test/r" rel-out > "$d/log2" 2>&1)
[ -f "$d/rel-out/lacet-update.tar" ] && [ -f "$d/rel-out/lacet-kindlehf.zip" ] && pass "a relative output directory works" || fail "relative output: $(tail -2 "$d/log2")"
[ "$(jq -r .archive "$d/rel-out/manifest.json" 2>/dev/null)" = "https://x.test/r/reinstall-required" ] && pass "stub archive for another releases address" || fail "stub archive (x.test): $(cat "$d/rel-out/manifest.json" 2>&1)"

# No client id: the build stops and says why, unless told a package without one is fine.
(unset YANDEX_CLIENT_ID; sh "$REPO/scripts/package.sh" 1.2.3 "$d/koreader.zip" v2026.07.1 "https://x.test/r" "$d/no-id" > "$d/log3" 2>&1)
st=$?
[ $st -ne 0 ] && grep -q YANDEX_CLIENT_ID "$d/log3" && pass "no client id: the build fails and names the variable" || fail "no client id: status $st, $(tail -2 "$d/log3")"
(unset YANDEX_CLIENT_ID; LACET_ALLOW_NO_CLIENT_ID=1 sh "$REPO/scripts/package.sh" 1.2.3 "$d/koreader.zip" v2026.07.1 "https://x.test/r" "$d/no-id2" > "$d/log4" 2>&1)
[ $? -eq 0 ] && [ ! -e "$d/no-id2/package/extensions/lacet/koreader/plugins/lacet.koplugin/lacet/providers/yandex/CLIENT_ID" ] && pass "allowed without a client id: built, no file" || fail "allowed without id: $(tail -2 "$d/log4")"

rm -rf "$d"
[ $fails -eq 0 ] && echo "package_test: all passed" || echo "package_test: $fails failed"
exit $fails
