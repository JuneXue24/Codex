#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
OUT="${IDEABOX_BUILD_DIR:-$PWD/build}"
DEST="${IDEABOX_OUTPUT_DIR:-$PWD/dist}"
mkdir -p "$DEST"
"$PWD/Scripts/build.sh"
stage="$(mktemp -d)"
trap 'rm -rf "$stage"' EXIT
mkdir "$stage/volume"
ditto "$OUT/IdeaBox.app" "$stage/volume/IdeaBox.app"
ln -s /Applications "$stage/volume/Applications"
hdiutil makehybrid -quiet -hfs -hfs-volume-name "拾念 IdeaBox" -o "$stage/volume.dmg" "$stage/volume"
hdiutil convert "$stage/volume.dmg" -format UDZO -o "$stage/IdeaBox.dmg"
hdiutil verify "$stage/IdeaBox.dmg"
ditto "$stage/IdeaBox.dmg" "$DEST/IdeaBox-1.0.dmg"
ditto -c -k --keepParent --norsrc "$OUT/IdeaBox.app" "$DEST/IdeaBox-1.0-App.zip"
echo "$DEST"

