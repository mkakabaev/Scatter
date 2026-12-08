#!/bin/bash
# Build the daily Scatter app, replace ~/bin/Scatter.app, and launch it.
# Xcode builds stay Scatter Dev (com.kakabaev.scatter.dev). This script is the
# only path that installs com.kakabaev.scatter into ~/bin.

set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$root"

bundle_id="com.kakabaev.scatter"
product_name="Scatter"
derived="$root/build/stable"
app_src="$derived/Build/Products/Install/${product_name}.app"
app_dst="$HOME/bin/${product_name}.app"
lsregister="/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"

"$root/scripts/build.sh"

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
