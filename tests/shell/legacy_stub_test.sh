#!/bin/sh
# A copy before 0.9.0 keeps its own updater, which reads manifest.json of the latest release.
# What we publish under that name must make it say «установите вручную» and download nothing.
# Runs the updater of v0.8.5 itself (tests/legacy) on what scripts/package.sh builds.
set -u
REPO=$(CDPATH='' cd "$(dirname "$0")/../.." && pwd)
LUAJIT=${LUAJIT:-$REPO/.tools/luajit/bin/luajit}
fails=0
pass() { echo "ok   $1"; }
fail() { echo "FAIL $1"; fails=$((fails + 1)); }
d=$(mktemp -d)

mkdir -p "$d/ko/koreader/plugins/hello.koplugin"
echo 'return {}' > "$d/ko/koreader/plugins/hello.koplugin/main.lua"
echo '#!/bin/sh' > "$d/ko/koreader/koreader.sh"
(cd "$d/ko" && python3 -m zipfile -c "$d/koreader.zip" koreader)
LACET_ALLOW_NO_CLIENT_ID=1 sh "$REPO/scripts/package.sh" 0.9.0 "$d/koreader.zip" v2026.07.1 \
    "https://github.com/me/lacet/releases/latest/download" "$d/out" > "$d/log" 2>&1 ||
    fail "package.sh: $(tail -3 "$d/log")"

# decide FILE VERSION -> "valid|invalid…" and the decision, one line
decide() { (cd "$REPO" && "$LUAJIT" tests/legacy/decide.lua "$1" "$2" v2026.07.1 2>&1 | paste -sd' ' -); }

got=$(decide "$d/out/manifest.json" 0.8.5)
[ "$got" = "valid manual" ] && pass "0.8.5 on the stub: told to install by hand" || fail "0.8.5 on the stub: $got"
got=$(decide "$d/out/manifest.json" 0.1.0)
[ "$got" = "valid manual" ] && pass "an older copy on the stub: the same" || fail "0.1.0 on the stub: $got"
got=$(decide "$d/out/manifest.json" 0.9.0)
[ "$got" = "valid none" ] && pass "the same version on the stub: nothing" || fail "0.9.0 on the stub: $got"
# The control: the real manifest would be downloaded; the stub is what keeps old copies off it.
got=$(decide "$d/out/lacet-manifest.json" 0.8.5)
[ "$got" = "valid download" ] && pass "0.8.5 on the real manifest would download (the stub matters)" || fail "0.8.5 on the real manifest: $got"

rm -rf "$d"
[ $fails -eq 0 ] && echo "legacy_stub_test: all passed" || echo "legacy_stub_test: $fails failed"
exit $fails
