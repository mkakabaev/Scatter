#!/bin/bash
# Build the daily Scatter app, replace ~/bin/Scatter.app, and launch it.
# Xcode builds stay Scatter Dev (com.kakabaev.scatter.dev). This script is the
# only path that produces com.kakabaev.scatter.

set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$root"

bundle_id="com.kakabaev.scatter"
product_name="Scatter"
derived="$root/build/stable"
app_src="$derived/Build/Products/Install/${product_name}.app"
app_dst="$HOME/bin/${product_name}.app"
lsregister="/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"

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

quit_if_running() {
  osascript - "$bundle_id" <<'EOF'
on run argv
  set bundleID to item 1 of argv
  if application id bundleID is running then
    tell application id bundleID to quit
  end if
end run
EOF
}

is_running() {
  local answer
  answer="$(osascript - "$bundle_id" <<'EOF' || true
on run argv
  set bundleID to item 1 of argv
  if application id bundleID is running then
    return "yes"
  end if
  return "no"
end run
EOF
)"
  [[ "$answer" == "yes" ]] && echo yes || echo no
}

echo "Quitting ${bundle_id} if it is running…"
quit_if_running || true
for _ in $(seq 1 40); do
  [[ "$(is_running)" == "yes" ]] || break
  sleep 0.25
done

if [[ "$(is_running)" == "yes" ]]; then
  echo "Still running; forcing ${product_name} to exit." >&2
  pkill -x "$product_name" || true
  sleep 0.5
fi

mkdir -p "$HOME/bin"
rm -rf "$app_dst"
ditto "$app_src" "$app_dst"

if [[ -x "$lsregister" ]]; then
  "$lsregister" -f "$app_dst"
fi

echo "Launching $app_dst"
open "$app_dst" --args --register-login-item
