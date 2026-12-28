#!/bin/bash
# Packs build/KeyGlow.app into build/KeyGlow.dmg, next to an Applications shortcut to drag it onto.
set -euo pipefail
cd "$(dirname "$0")/.."

staging=$(mktemp -d)
trap 'rm -rf "$staging"' EXIT
cp -R build/KeyGlow.app "$staging/"
ln -s /Applications "$staging/Applications"
hdiutil create -quiet -ov -volname KeyGlow -srcfolder "$staging" -format UDZO build/KeyGlow.dmg
echo "Built $PWD/build/KeyGlow.dmg"
