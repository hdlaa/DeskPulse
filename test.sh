#!/bin/zsh
set -euo pipefail
cd "$(dirname "$0")"

case "${1:-}" in
    --ui) export DESKPULSE_UI_TESTS=1 ;;
    "") ;;
    *) echo "Usage: ./test.sh [--ui]" >&2; exit 2 ;;
esac

flags=(--disable-xctest -Xswiftc -warnings-as-errors)
# Standalone Command Line Tools ship Swift Testing outside the SDK search paths.
runtime="$(xcode-select -p)/Library/Developer"
if [[ -d "$runtime/Frameworks/Testing.framework" ]]; then
    flags+=(-Xswiftc "-F$runtime/Frameworks" -Xlinker "-F$runtime/Frameworks"
            -Xlinker -rpath -Xlinker "$runtime/Frameworks"
            -Xlinker -rpath -Xlinker "$runtime/usr/lib")
fi
swift test "${flags[@]}"
