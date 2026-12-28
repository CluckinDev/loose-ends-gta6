#!/bin/sh
# Compiles the native module and puts the release archives in dist/.
set -eu
cd "$(dirname "$0")"
${CC:-cc} -shared -fPIC -O2 -s -Wall -Wextra -fvisibility=hidden loose_ends/src/loose_ends.c -o loose_ends/libloose_ends.so -lpthread
rm -rf dist
mkdir -p dist/pengvin
cp -r loose_ends dist/pengvin/
cp README.md LICENSE dist/pengvin/loose_ends/
if [ -d licenses ]; then cp -r licenses dist/pengvin/loose_ends/; fi
(cd dist/pengvin && zip -qrX ../loose-ends-0.4.3-pengvin.zip loose_ends)
rm -rf dist/pengvin dist/vise
