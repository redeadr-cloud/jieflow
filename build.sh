#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p .build
dest="${OUTPUT:-JieFlow.app}/Contents"
mkdir -p "$dest"/{MacOS,Helpers,Resources}
cp Info.plist "$dest/Info.plist"
swift -module-cache-path .build/cache Tools/Icon.swift
cp .build/JieFlow.icns "$dest/Resources/JieFlow.icns"
swiftc -target arm64-apple-macosx14.0 -module-cache-path .build/cache -O Sources/*.swift -o "$dest/MacOS/JieFlow"
if [[ ! -f .build/mihomo ]]; then python3 Tools/fetch.py; fi
# Verify cached binaries as well as newly downloaded archives before signing.
[[ "$(shasum -a 256 .build/mihomo | cut -d " " -f 1)" == "ab7097e9c93227b6f60db8640b3a5057d87e6120ccaaced8f3a4f2381569618d" ]] || { echo "Cached Mihomo binary failed integrity verification" >&2; exit 1; }
cp .build/mihomo "$dest/Helpers/mihomo"
clang -Wall -O2 -mmacosx-version-min=14.0 Tools/Runner.c -o "$dest/Helpers/JieFlowRunner"
codesign --force --sign - "$dest/Helpers/JieFlowRunner"
node_bin="$(command -v node)"
cp "$node_bin" "$dest/Helpers/node"
cp "$(dirname "$node_bin")/../LICENSE" "$dest/Resources/Node-LICENSE.txt"
ditto EdgePrivacy "$dest/Resources/EdgePrivacy"
cp Resources/Inspector.cjs "$dest/Resources/"
swiftc -target arm64-apple-macosx14.0 -module-cache-path .build/cache Tools/Script.swift -o "$dest/Helpers/Script"
codesign --force --sign - "$dest/Helpers/Script"
codesign --force --sign - "$dest/Helpers/node"
cp NOTICE.md "$dest/Resources/"
codesign --force --sign - "$dest/Helpers/mihomo"
hash="$(shasum -a 256 "$dest/Helpers/mihomo" | cut -d " " -f 1)"
/usr/libexec/PlistBuddy -c "Add :JieFlowCoreSHA256 string $hash" "$dest/Info.plist"
codesign --force --sign - "${dest%/Contents}"
codesign --verify --deep --strict "${dest%/Contents}"
