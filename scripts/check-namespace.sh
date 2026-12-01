#!/bin/sh
# KOReader puts every plugin directory on one shared package.path, so a module named
# "api" or "settings" can load another plugin's file. Ours live under lacet/ and are
# required as "lacet.<layer>.<name>"; anything else must be a KOReader module.
set -eu
root=${1:-lacet.koplugin}
status=0

# Lua files outside lacet/ other than the two KOReader looks for.
for f in $(find "$root" -name '*.lua'); do
    rel=${f#"$root"/}
    case "$rel" in
        _meta.lua | main.lua | lacet/*) ;;
        launcher/*) ;;
        *) echo "outside lacet/: $rel"; status=1 ;;
    esac
done

# Every require of a name that is neither ours nor a known KOReader module.
allowed='^(lacet\.|ui/|apps/|frontend/|device$|datastorage$|luasettings$|docsettings$|ffi/|socket|ssl|ltn12$|mime$|rapidjson$|logger$|gettext$|util$|socketutil$|dispatcher$|libs/|lua-ljsqlite3/|document/|optmath$|sort$|persist$|pluginshare$|readhistory$|version$|ffi$|bit$|jit$|string\.buffer$)'
names=$(grep -rhoE 'require[ (]*"[^"]+"' "$root" --include='*.lua' | sed -E 's/.*"([^"]+)"/\1/' | sort -u)
for n in $names; do
    if ! printf '%s\n' "$n" | grep -Eq "$allowed"; then
        echo "require of a name outside the namespace: $n"
        status=1
    fi
done

[ $status -eq 0 ] && echo "namespace ok"
exit $status
