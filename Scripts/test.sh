#!/usr/bin/env bash
# Run the unit tests. They need no root, no fans and no certificate.
set -euo pipefail
cd "$(dirname "$0")/.."
# A project of its own, so this can run alongside build.sh.
mkdir -p build/test-project
xcodegen generate --quiet --project build/test-project
LOG="build/test.log"
if ! xcodebuild test -project build/test-project/Sirocco.xcodeproj -scheme SiroccoTests -destination "platform=macOS,arch=arm64" \
    -derivedDataPath build/tests CODE_SIGN_IDENTITY="-" > "$LOG" 2>&1; then
    grep -E "error:|failed" "$LOG" | sort -u | head -40 >&2
    echo "(full log in $LOG)" >&2
    exit 1
fi
grep -E "Executed [0-9]+ tests" "$LOG" | tail -1
