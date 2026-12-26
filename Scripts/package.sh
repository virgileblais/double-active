#!/bin/bash
set -euo pipefail

app=${1:?Expected the path to the Release app}
xcrun python3 -B Scripts/release.py verify "$app"
stage=$(mktemp -d .build/Installer.XXXXXX)
version=$(plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist")
build=$(plutil -extract CFBundleVersion raw "$app/Contents/Info.plist")
image="build/Double Active $version Build $build.dmg"
mounted=false

cleanup() {
    if $mounted; then
        hdiutil detach "$stage/check" || return
    fi
    # Only remove the scratch directory created above.
    rm -rf -- "$stage"
}
trap cleanup EXIT

verify_app() {
    local bundle="$1"
    local extension="$bundle/Contents/PlugIns/MaskingControl.appex"
    codesign --verify --deep --strict "$bundle"
    codesign --verify --strict "$extension"
    local helper="$bundle/Contents/MacOS/OutputProbe"
    test -x "$helper"
    codesign --verify --strict "$helper"
    for binary in "$bundle/Contents/MacOS/Double Active" "$extension/Contents/MacOS/MaskingControl" "$helper"; do
        xcrun lipo "$binary" -verify_arch arm64
        xcrun lipo "$binary" -verify_arch x86_64
    done
    plutil -lint "$bundle/Contents/Resources/PrivacyInfo.xcprivacy"
    test "$(plutil -extract LSUIElement raw "$bundle/Contents/Info.plist")" = true
    plutil -extract NSAudioCaptureUsageDescription raw "$bundle/Contents/Info.plist" >/dev/null
    plutil -extract NSMicrophoneUsageDescription raw "$bundle/Contents/Info.plist" >/dev/null
    test "$(plutil -extract NSExtension.NSExtensionPointIdentifier raw "$extension/Contents/Info.plist")" = com.apple.widgetkit-extension
    for target in "$bundle" "$extension"; do
        test "$(plutil -extract CFBundleShortVersionString raw "$target/Contents/Info.plist")" = "$version"
        test "$(plutil -extract CFBundleVersion raw "$target/Contents/Info.plist")" = "$build"
        plutil -extract actions.ToggleMaskingIntent.identifier raw \
            "$target/Contents/Resources/Metadata.appintents/extract.actionsdata" | grep -qx ToggleMaskingIntent
    done
}

verify_app "$app"
mkdir -p "$stage/check" build
candidate="$image"
if ! test -f "$image"; then
    candidate="$stage/Double Active.dmg"
    mkdir "$stage/volume"
    ditto "$app" "$stage/volume/Double Active.app"
    ln -s /Applications "$stage/volume/Applications"
    if diskutil image create from --help >/dev/null 2>&1; then
        diskutil image create from --volumeName "Double Active" --format UDZO "$stage/volume" "$candidate"
    else
        hdiutil create -volname "Double Active" -srcfolder "$stage/volume" -fs HFS+ -format UDZO "$candidate"
    fi
fi
hdiutil verify -quiet "$candidate"
if diskutil image create from --help >/dev/null 2>&1; then
    diskutil image attach --readOnly --nobrowse --mountPoint "$stage/check" "$candidate"
else
    hdiutil attach -readonly -nobrowse -mountpoint "$stage/check" "$candidate"
fi
mounted=true
verify_app "$stage/check/Double Active.app"
test "$(readlink "$stage/check/Applications")" = /Applications
hdiutil detach -quiet "$stage/check"
mounted=false
cp "$candidate" "$stage/latest.dmg"
# Never replace a versioned image. On a repeat build, reuse the verified copy.
if test "$candidate" != "$image"; then ln "$candidate" "$image"; fi
mv "$stage/latest.dmg" "build/Double Active.dmg"
echo "Verified $image"
