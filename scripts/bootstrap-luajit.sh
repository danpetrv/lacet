#!/bin/sh
# Builds LuaJIT (v2.1 branch, pinned commit) from the official repository into .tools/luajit
# (not committed).
# Prints the path to the binary. Does nothing if it is already there.
set -eu
here=$(cd "$(dirname "$0")/.." && pwd)
prefix="$here/.tools/luajit"
bin="$prefix/bin/luajit"
if [ ! -x "$bin" ]; then
    ref=b82d612fe6d4d9901e63cb9fb9d7ddd201b03180
    src=${LUAJIT_SRC:-/tmp/luajit-src}
    if [ ! -d "$src" ]; then
        git init -q "$src"
        git -C "$src" fetch -q --depth 1 https://github.com/LuaJIT/LuaJIT.git "$ref"
        git -C "$src" checkout -q FETCH_HEAD
    fi
    make -C "$src" -j4 PREFIX="$prefix" >/dev/null
    make -C "$src" install PREFIX="$prefix" >/dev/null
fi
echo "$bin"
