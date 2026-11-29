#!/bin/sh
# Builds LuaJIT v2.1 from the official repository into .tools/luajit (not committed).
# Prints the path to the binary. Does nothing if it is already there.
set -eu
here=$(cd "$(dirname "$0")/.." && pwd)
prefix="$here/.tools/luajit"
bin="$prefix/bin/luajit"
if [ ! -x "$bin" ]; then
    src=${LUAJIT_SRC:-/tmp/luajit-src}
    [ -d "$src" ] || git clone -q --depth 1 --branch v2.1 https://github.com/LuaJIT/LuaJIT.git "$src"
    make -C "$src" -j4 PREFIX="$prefix" >/dev/null
    make -C "$src" install PREFIX="$prefix" >/dev/null
fi
echo "$bin"
