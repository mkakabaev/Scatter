#!/bin/bash
# Run Scatter unit tests (ScatterTests) against the Debug / Scatter Dev host.
# Usage: scripts/test.sh

set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$root"

derived="$root/build"

if ! command -v xcodegen >/dev/null 2>&1; then
  echo "xcodegen is not on PATH" >&2
  exit 1
fi

xcodegen generate

echo "Running ScatterTests…"
xcodebuild \
  -scheme Scatter \
  -configuration Debug \
  -derivedDataPath "$derived" \
  -destination 'platform=macOS,arch=arm64' \
  test \
  -only-testing:ScatterTests

echo "ScatterTests passed."
