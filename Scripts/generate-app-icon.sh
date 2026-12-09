#!/bin/bash
# Generates the app icon PNG from embedded base64 data (split across
# icon-b64-1.txt / icon-b64-2.txt next to this script because of upload
# size limits). The PNG is not committed to the repository (the GitHub
# connector used to push this project cannot upload binary files), so
# this pre-build script materializes it into the asset catalog before
# actool runs.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
ICON_DIR="${SRCROOT:-$(cd "$SCRIPT_DIR/.." && pwd)}/LCSourcesPlugin/Assets.xcassets/AppIcon.appiconset"
mkdir -p "$ICON_DIR"

cat "$SCRIPT_DIR/icon-b64-1.txt" "$SCRIPT_DIR/icon-b64-2.txt" | python3 -c '
import base64
import sys

data = base64.b64decode(sys.stdin.read())
with open(sys.argv[1], "wb") as f:
    f.write(data)
' "$ICON_DIR/icon-1024.png"
