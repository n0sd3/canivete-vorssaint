#!/bin/zsh
# SPDX-License-Identifier: GPL-3.0-or-later
# Writes the metadata Shortcuts reads, as an Xcode build would (the two steps
# follow Crisp's scripts/appintents.sh). Needs Xcode; without it the app is
# built the same, only with no Shortcuts actions.
set -e
module="$1" bundle="$2" binary="$3" resources="$4" target="$5"
developer="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
if [[ ! -d "$developer/Toolchains/XcodeDefault.xctoolchain" ]] || ! DEVELOPER_DIR="$developer" xcrun --find appintentsmetadataprocessor >/dev/null 2>&1; then
    echo "  Shortcuts actions skipped: Xcode not found"
    exit 0
fi
export DEVELOPER_DIR="$developer"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
sources=(Sources/Vorssaint/Services/Display/{DisplayIntents,ControlSocket}.swift)
print -r -- '["AppEntity","AppEnum","AppExtension","AppIntent","AppIntentsPackage","AppShortcutsProvider","DynamicOptionsProvider","EntityQuery","TransientEntity"]' > "$work/protocols.json"
sdk="$(xcrun --sdk macosx --show-sdk-path)"
xcrun swiftc -typecheck -wmo -parse-as-library -module-name "$module" -sdk "$sdk" -target "$target" \
    -emit-const-values-path "$work/values.swiftconstvalues" \
    -Xfrontend -const-gather-protocols-file -Xfrontend "$work/protocols.json" "${sources[@]}"
print -r -- "$work/values.swiftconstvalues" > "$work/values.list"
printf '%s\n' "${sources[@]/#/$PWD/}" > "$work/sources.list"
: > "$work/empty.list"
xcrun appintentsmetadataprocessor \
    --toolchain-dir "$developer/Toolchains/XcodeDefault.xctoolchain" --module-name "$module" \
    --sdk-root "$sdk" --xcode-version "$(xcodebuild -version | awk '/Build version/ {print $3}')" \
    --platform-family macOS --deployment-target 14.0 --bundle-identifier "$bundle" \
    --target-triple "$target" --swift-const-vals-list "$work/values.list" \
    --output "$resources" --binary-file "$binary" --source-file-list "$work/sources.list" \
    --metadata-file-list "$work/empty.list" --static-metadata-file-list "$work/empty.list" \
    --compile-time-extraction --deployment-aware-processing --no-app-shortcuts-localization >/dev/null 2>&1
[[ -f "$resources/Metadata.appintents/extract.actionsdata" ]] || { echo "  Shortcuts actions failed"; exit 1; }
