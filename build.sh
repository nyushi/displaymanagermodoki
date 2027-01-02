#!/bin/zsh
# Build into an isolated staging directory, sign, and verify before distributing.
set -euo pipefail
cd "${0:A:h}"
release=false
case "${1:-}" in
    --release) release=true ;;
    '') ;;
    *) echo "Usage: ./build.sh [--release]" >&2; exit 1 ;;
esac
if (( $# > 1 )); then exit 1; fi
identity_file=.local/signing-identity
if [[ ! -f "$identity_file" ]]; then
    echo "Set the owner's signing certificate fingerprint in .local/signing-identity." >&2
    exit 1
fi
identity=$(tr '[:lower:]' '[:upper:]' < "$identity_file")
if [[ ${#identity} -ne 40 || "$identity" == *[^0-9A-F]* ]]; then
    echo "Invalid signing certificate fingerprint." >&2; exit 1
fi
if ! security find-identity -v -p codesigning | awk -v key="$identity" '$2 == key && /"(Apple Development|Developer ID Application):/ { n++ } END { exit(n != 1) }'; then
    echo "Pinned owner signing certificate is invalid or unavailable." >&2; exit 1
fi
name=$(plutil -extract CFBundleName raw Info.plist)
version=$(plutil -extract CFBundleShortVersionString raw Info.plist)
exe=$(plutil -extract CFBundleExecutable raw Info.plist)
out=${DISPLAYMANAGER_OUT:-dist}
archive="$out/displaymanagermodoki-$version-macOS-arm64.zip"
app="$out/$name.app"
if [[ -L "$out" || -L "$app" || -L "$archive" ]]; then
    echo "Refusing symlink output path." >&2; exit 1
fi
if [[ "$release" == true && ( -e "$archive" || -e "$app" ) ]]; then
    echo "Release needs a new output directory (set DISPLAYMANAGER_OUT)." >&2; exit 1
fi
stage=$(mktemp -d)
trap 'rm -rf -- "$stage"' EXIT
bundle="$stage/$name.app"
mkdir -p "$bundle/Contents/MacOS" "$bundle/Contents/Resources"
install -m 644 Resources/AppIcon.icns "$bundle/Contents/Resources/AppIcon.icns"
swift build -c release --arch arm64
bin=$(swift build -c release --arch arm64 --show-bin-path)
install -m 755 "$bin/$exe" "$bundle/Contents/MacOS/$exe"
install -m 644 Info.plist "$bundle/Contents/"
plutil -lint "$bundle/Contents/Info.plist"
[[ "$(lipo -archs "$bundle/Contents/MacOS/$exe")" == arm64 ]]
xattr -cr "$bundle"
codesign --force --sign "$identity" --timestamp=none "$bundle"
requirement="certificate leaf = H\"$identity\""
verify() {
    [[ "$(plutil -extract CFBundleIconFile raw "$1/Contents/Info.plist")" == AppIcon ]] || return 1
    cmp -s Resources/AppIcon.icns "$1/Contents/Resources/AppIcon.icns" || return 1
    codesign --verify --strict --deep -R="$requirement" "$1"
}
verify "$bundle"
mkdir -p "$out"
if [[ "$release" == true ]]; then
    # Avoid Finder metadata or AppleDouble files in the distribution archive.
    (cd "$stage" && /usr/bin/zip -qr "$stage/release.zip" "$name.app")
    mkdir "$stage/recheck"
    /usr/bin/unzip -q "$stage/release.zip" -d "$stage/recheck"
    verify "$stage/recheck/$name.app"
    mv "$stage/release.zip" "$archive"
fi
if [[ -d "$app" ]]; then mv "$app" "$stage/previous.app"; fi
if ! mv "$bundle" "$app"; then
    if [[ -d "$stage/previous.app" ]]; then mv "$stage/previous.app" "$app"; fi
    exit 1
fi
verify "$app"
if [[ "$release" == true ]]; then shasum -a 256 "$archive"; fi
