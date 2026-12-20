#!/bin/bash
# Open docs/architecture/workspace.dsl in the local c4studio Studio (http://127.0.0.1:8090)
# and open the browser once the server answers. Ctrl-C stops the server.
# Installs c4studio with pipx (or uv) when `c4` is missing. Extra args go to `c4 webapp`,
# e.g. `scripts/c4studio.sh --viewer` or `--port 9000 --no-browser`.

set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
workspace="$root/docs/architecture/workspace.dsl"

c4_bin() {
  if command -v c4 >/dev/null 2>&1 && c4 webapp --help >/dev/null 2>&1; then
    command -v c4
    return
  fi
  local candidate="$HOME/.local/bin/c4"
  if [[ -x "$candidate" ]] && "$candidate" webapp --help >/dev/null 2>&1; then
    echo "$candidate"
  fi
}

c4="$(c4_bin)"
if [[ -z "$c4" ]]; then
  echo "c4studio not found; installing (needs Python 3.13+)…" >&2
  if command -v pipx >/dev/null 2>&1; then
    pipx install c4studio >&2
  elif command -v uv >/dev/null 2>&1; then
    uv tool install c4studio >&2
  else
    echo "Install pipx or uv first (brew install pipx)." >&2
    exit 1
  fi
  c4="$(c4_bin)"
  if [[ -z "$c4" ]]; then
    echo "c4studio installed but \`c4\` is not on PATH; run \`pipx ensurepath\` and retry." >&2
    exit 1
  fi
fi

host="127.0.0.1"
port="8090"
open_browser=1
args=("$@")
for ((i = 0; i < ${#args[@]}; i++)); do
  case "${args[i]}" in
    --port) port="${args[i + 1]:-$port}" ;;
    --port=*) port="${args[i]#--port=}" ;;
    --host) host="${args[i + 1]:-$host}" ;;
    --host=*) host="${args[i]#--host=}" ;;
    --no-browser) open_browser=0 ;;
  esac
done
url="http://$host:$port"

"$c4" webapp "$workspace" --no-browser "$@" &
server=$!
trap 'kill "$server" 2>/dev/null' EXIT INT TERM

if ((open_browser)); then
  for _ in $(seq 1 50); do
    if curl -fsS -o /dev/null "$url"; then
      open "$url"
      break
    fi
    if ! kill -0 "$server" 2>/dev/null; then
      break
    fi
    sleep 0.2
  done
fi

wait "$server"
