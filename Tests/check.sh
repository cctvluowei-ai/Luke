#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
mkdir -p .build
case "$(uname -s)" in
  Darwin) set -- ;;
  Linux) set -- -DRTLD_FIRST=0 -ldl ;;
  *) exit 2 ;;
esac
cc -std=gnu17 -Wall -Wextra -Werror Tests/bridge.c "$@" -o .build/test-bridge
.build/test-bridge
echo "Playback bridge tests passed"
