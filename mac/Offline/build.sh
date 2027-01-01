#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Meltype Contributors
set -euo pipefail
cd "$(dirname "$0")"
: "${MOZC_DATA:?set MOZC_DATA to the pinned Mozc src/data directory}"
export DOTNET_CLI_TELEMETRY_OPTOUT=1 DOTNET_GENERATE_ASPNET_CERTIFICATE=false
opts=(-p:NuGetAudit=false)
if [[ -n "${FEED:-}" ]]; then opts+=(-p:RestoreSources="$FEED"); fi
out=$(mktemp -d "$PWD/build.XXXXXXXX")
app="$out/MeltypeOffline.app"
c="$app/Contents"
r="$c/Resources"
mkdir -p "$c/MacOS" "$c/Frameworks" "$r"
dotnet build Dictionary -c Release "${opts[@]}"
dotnet Dictionary/bin/Release/net11.0/Dictionary.dll "$MOZC_DATA" ../../dictionaries "$r/meltype.dic"
dotnet publish Offline.csproj -c Release -r osx-arm64 "${opts[@]}" -o "$out/lib"
cp "$out/lib/libOffline.dylib" "$c/Frameworks/"
install_name_tool -id @executable_path/../Frameworks/libOffline.dylib "$c/Frameworks/libOffline.dylib"
swiftc -O -import-objc-header Engine.h main.swift Selection.swift Composition.swift -L "$c/Frameworks" -lOffline -o "$c/MacOS/Meltype"
sed 's/io.github.yksr-melt.inputmethod.Meltype/io.github.riii111.inputmethod.MeltypeOffline/g' ../Resources/Info.plist > "$c/Info.plist"
plutil -remove NSServices "$c/Info.plist"
for key in CFBundleDisplayName CFBundleName; do
    plutil -replace "$key" -string MeltypeOffline "$c/Info.plist"
done
for lang in en ja; do
    mkdir "$r/$lang.lproj"
    sed 's/io.github.yksr-melt.inputmethod.Meltype/io.github.riii111.inputmethod.MeltypeOffline/g;s/= "Meltype";/= "MeltypeOffline";/' "../Resources/$lang.lproj/InfoPlist.strings" > "$r/$lang.lproj/InfoPlist.strings"
done
cp ../Resources/icon.tiff propernouns.txt "$r/"
codesign --force -s - "$c/Frameworks/libOffline.dylib"
codesign --force -s - "$app"
codesign --verify --deep --strict "$app"
"$c/MacOS/Meltype" --check | tee "$out/results"
grep -Fx '今日はharnexus' "$out/results"
echo "$app"
