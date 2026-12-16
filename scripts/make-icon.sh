#!/bin/bash
# Rebuilds TopShelf's app icon after an edit to scripts/make-icon.swift.
#
#   ./scripts/make-icon.sh
#
# Draws the layers, writes them into an Icon Composer bundle
# (Resources/AppIcon.icon, which Icon Composer can also open and tweak), then
# compiles it with Xcode's actool into Resources/Assets.car (the Liquid Glass
# icon macOS 26+ uses) and Resources/AppIcon.icns (the flat fallback for older
# macOS). build-app.sh copies both into the app, so a normal build needs no Xcode.
# This script does need the full Xcode (not just the Command Line Tools).
# Commit the changed files under Resources/ afterwards.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
ICON="$ROOT/Resources/AppIcon.icon"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

rm -rf "$ICON"
mkdir -p "$ICON/Assets"
swift "$ROOT/scripts/make-icon.swift" "$ICON/Assets"

# Front to back. The island stays solid black (no glass) so it reads as the
# notch; the panel and tiles get the glass treatment. The fill is the background.
cat > "$ICON/icon.json" <<'JSON'
{
  "fill" : {
    "automatic-gradient" : "extended-srgb:0.10000,0.13000,0.27000,1.00000"
  },
  "groups" : [
    {
      "layers" : [
        { "glass" : false, "image-name" : "island.png", "name" : "island" }
      ],
      "shadow" : { "kind" : "neutral", "opacity" : 0.5 }
    },
    {
      "layers" : [
        { "image-name" : "tiles.png", "name" : "tiles" }
      ],
      "shadow" : { "kind" : "layer-color", "opacity" : 0.5 },
      "translucency" : { "enabled" : true, "value" : 0.2 }
    },
    {
      "layers" : [
        { "image-name" : "panel.png", "name" : "panel" }
      ],
      "translucency" : { "enabled" : true, "value" : 0.5 }
    },
    {
      "layers" : [
        { "glass" : false, "image-name" : "glow.png", "name" : "glow" }
      ]
    }
  ],
  "supported-platforms" : {
    "squares" : [
      "macOS"
    ]
  }
}
JSON

xcrun actool "$ICON" \
    --compile "$WORK" \
    --platform macosx \
    --target-device mac \
    --minimum-deployment-target 14.0 \
    --app-icon AppIcon \
    --output-partial-info-plist "$WORK/partial.plist" \
    --errors --warnings --notices --output-format human-readable-text

cp "$WORK/Assets.car" "$ROOT/Resources/Assets.car"
cp "$WORK/AppIcon.icns" "$ROOT/Resources/AppIcon.icns"
echo "wrote Resources/Assets.car and Resources/AppIcon.icns"
