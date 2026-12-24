#!/bin/bash
# Bundles ungive/mediaremote-adapter (BSD 3-Clause), which reads the system "Now Playing" info of any player.
# Usage: add-media-adapter.sh /path/to/NotchStudio.app [work-dir]
set -euo pipefail
APP="$1"
WORK="${2:-$(mktemp -d)}/mediaremote-adapter"
COMMIT=9e9dcbe4f05e322a35e818c256b3e960c3a74f28
git init -q "$WORK"
git -C "$WORK" fetch -q --depth 1 https://github.com/ungive/mediaremote-adapter.git "$COMMIT"
git -C "$WORK" checkout -q FETCH_HEAD
cmake -S "$WORK" -B "$WORK/build" -DCMAKE_BUILD_TYPE=Release -DCMAKE_OSX_DEPLOYMENT_TARGET=14.0 >/dev/null
cmake --build "$WORK/build"
mkdir -p "$APP/Contents/Frameworks" "$APP/Contents/Resources"
ditto "$WORK/build/MediaRemoteAdapter.framework" "$APP/Contents/Frameworks/MediaRemoteAdapter.framework"
cp "$WORK/bin/mediaremote-adapter.pl" "$APP/Contents/Resources/"
cp "$WORK/LICENSE" "$APP/Contents/Resources/mediaremote-adapter-LICENSE.txt"
