#!/bin/zsh
set -eu

project_dir="$(cd "$(dirname "$0")" && pwd)"
bundle_path="${1:-$project_dir/.build/LumaPlayer.app}"
intermediate_dir="$project_dir/.build"
resources="$bundle_path/Contents/Resources"
architecture="$(uname -m)"
sdk="$(xcrun --show-sdk-path)"
target="$architecture-apple-macos14.0"

mkdir -p "$bundle_path/Contents/MacOS" "$resources" "$intermediate_dir/swift-cache"
xcrun clang -std=c17 -O2 -Wall -Wextra -target "$target" -isysroot "$sdk" \
  -c "$project_dir/Sources/Playback.c" -o "$intermediate_dir/Playback.o"
xcrun swiftc -O -target "$target" -sdk "$sdk" \
  -module-cache-path "$intermediate_dir/swift-cache" \
  -import-objc-header "$project_dir/Sources/Playback.h" \
  "$project_dir/Sources/main.swift" "$project_dir/Sources/VideoSurface.swift" "$intermediate_dir/Playback.o" \
  -framework AppKit -framework QuartzCore -framework OpenGL \
  -Xlinker -rpath -Xlinker @loader_path/../Frameworks \
  -Xlinker -rpath -Xlinker /Applications/IINA.app/Contents/Frameworks \
  -Xlinker -rpath -Xlinker "$HOME/Applications/IINA.app/Contents/Frameworks" \
  -o "$bundle_path/Contents/MacOS/LumaPlayer"
cp "$project_dir/Info.plist" "$bundle_path/Contents/Info.plist"
if [[ -f "$project_dir/Player.icns" ]]; then
  cp "$project_dir/Player.icns" "$resources/Player.icns"
fi
codesign --force --sign - "$bundle_path"
codesign --verify --strict "$bundle_path"
