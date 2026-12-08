#!/bin/bash
# Build the daily Scatter app (Install config → com.kakabaev.scatter).
# Product lands at build/stable/Build/Products/Install/Scatter.app.
# Xcode Debug / Release / Profile stay Scatter Dev (com.kakabaev.scatter.dev).

set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$root"

bundle_id="com.kakabaev.scatter"
product_name="Scatter"
derived="$root/build/stable"
app_src="$derived/Build/Products/Install/${product_name}.app"

if ! command -v xcodegen >/dev/null 2>&1; then
  echo "xcodegen is not on PATH" >&2
  exit 1
fi

project_yml="$root/project.yml"
current="$(sed -n 's/.*CURRENT_PROJECT_VERSION: *"\([0-9][0-9]*\)".*/\1/p' "$project_yml" | head -n 1)"
if [[ -z "$current" ]]; then
  echo "Could not read CURRENT_PROJECT_VERSION from $project_yml" >&2
  exit 1
fi
next=$((current + 1))
# Portable in-place edit (macOS BSD sed needs the empty -i '' arg).
sed -i '' "s/CURRENT_PROJECT_VERSION: *\"${current}\"/CURRENT_PROJECT_VERSION: \"${next}\"/" "$project_yml"
echo "Bumped CURRENT_PROJECT_VERSION ${current} → ${next}"

xcodegen generate

echo "Building ${product_name} (${bundle_id})…"
xcodebuild \
  -scheme Scatter \
  -configuration Install \
  -derivedDataPath "$derived" \
  -allowProvisioningUpdates \
  build

if [[ ! -d "$app_src" ]]; then
  echo "Build product not found: $app_src" >&2
  exit 1
fi

echo "Built $app_src"
