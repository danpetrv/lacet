#!/bin/sh
# kual/pereplet/seed.lua: carries changes of the seed into the user's settings, nothing else.
set -u
REPO=$(CDPATH='' cd "$(dirname "$0")/../.." && pwd)
LUAJIT=${LUAJIT:-$REPO/.tools/luajit/bin/luajit}
fails=0
pass() { echo "ok   $1"; }
fail() { echo "FAIL $1"; fails=$((fails + 1)); }
d=$(mktemp -d)

# get FILE EXPR -> value of the Lua expression over the settings table `s`
get() { "$LUAJIT" -e "local s = dofile('$1'); local v = $2; print(type(v) == 'table' and 'table' or tostring(v))"; }

cat > "$d/old.lua" <<'EOF'
return { ["language"] = "ru", ["kb"] = true, ["gone"] = 1, ["gone_changed"] = 1, ["plugins_disabled"] = { ["a"] = true, ["b"] = true } }
EOF
cat > "$d/new.lua" <<'EOF'
return { ["language"] = "ru", ["kb"] = false, ["fresh"] = "x", ["plugins_disabled"] = { ["a"] = true, ["c"] = true } }
EOF
cat > "$d/cur.lua" <<'EOF'
return { ["language"] = "en", ["kb"] = true, ["gone"] = 1, ["gone_changed"] = 2, ["mine"] = 5, ["plugins_disabled"] = { ["a"] = true, ["b"] = true, ["z"] = true } }
EOF
(cd "$d" && "$LUAJIT" "$REPO/kual/pereplet/seed.lua" new.lua old.lua cur.lua)
[ $? -eq 0 ] && pass "merge exits 0" || fail "merge failed"
[ "$(get "$d/cur.lua" 's.language')" = en ] && pass "an untouched seed key keeps the user's value" || fail "language overwritten"
[ "$(get "$d/cur.lua" 's.kb')" = false ] && pass "a changed seed key reaches the user" || fail "kb not changed"
[ "$(get "$d/cur.lua" 's.fresh')" = x ] && pass "a new seed key is added" || fail "fresh missing"
[ "$(get "$d/cur.lua" 's.gone')" = nil ] && pass "a key dropped from the seed goes if the user kept it" || fail "gone kept"
[ "$(get "$d/cur.lua" 's.gone_changed')" = 2 ] && pass "a dropped key the user changed stays" || fail "gone_changed lost"
[ "$(get "$d/cur.lua" 's.mine')" = 5 ] && pass "the user's own key stays" || fail "mine lost"
[ "$(get "$d/cur.lua" 's.plugins_disabled.c')" = true ] && pass "nested: new key added" || fail "nested c"
[ "$(get "$d/cur.lua" 's.plugins_disabled.b')" = nil ] && pass "nested: dropped key removed" || fail "nested b"
[ "$(get "$d/cur.lua" 's.plugins_disabled.z')" = true ] && pass "nested: user's key kept" || fail "nested z"
[ ! -e "$d/cur.lua.new" ] && pass "no temporary file left" || fail "cur.lua.new left"

printf 'return { broken' > "$d/bad.lua"
cp "$d/bad.lua" "$d/bad.before"
(cd "$d" && "$LUAJIT" "$REPO/kual/pereplet/seed.lua" new.lua old.lua bad.lua 2>/dev/null)
[ $? -eq 2 ] && pass "unreadable settings: exit 2" || fail "unreadable settings: wrong exit"
cmp -s "$d/bad.lua" "$d/bad.before" && pass "unreadable settings are left alone" || fail "unreadable settings overwritten"

(cd "$d" && "$LUAJIT" "$REPO/kual/pereplet/seed.lua" new.lua missing.lua cur2.lua)
[ "$(get "$d/cur2.lua" 's.fresh')" = x ] && pass "no old seed and no settings: the seed becomes the settings" || fail "fresh install"

rm -rf "$d"
[ $fails -eq 0 ] && echo "seed_test: all passed" || echo "seed_test: $fails failed"
exit $fails
