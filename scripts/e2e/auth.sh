#!/usr/bin/env bash
set -euo pipefail

# Usage: BACKEND_DIR=<backend checkout containing backend/package.json> [PORT=8787] scripts/e2e/auth.sh

root="$(cd "$(dirname "$0")/../.." && pwd)"
backend_dir="${BACKEND_DIR:?Set BACKEND_DIR to a checkout of the backend branch}"
port="${PORT:-8787}"
work="$(mktemp -d)"
profile="e2e-$$"
pids=()

cleanup() {
  for pid in ${pids[@]+"${pids[@]}"}; do
    kill "$pid" 2>/dev/null || true
    wait "$pid" 2>/dev/null || true
  done
  rm -rf "$work" "$HOME/Library/Application Support/Moneta/$profile"
}
trap cleanup EXIT

if lsof -nP -iTCP:$port -sTCP:LISTEN >/dev/null 2>&1; then
  echo "Port $port is already in use." >&2
  exit 1
fi

swift build --package-path "$root/swift" >&2
moneta="$(swift build --package-path "$root/swift" --show-bin-path)/moneta"

export MONETA_BACKEND="http://localhost:$port"
export MONETA_SESSION_FILE="$work/session"
moneta() { "$moneta" "$@" --profile "$profile"; }

vars=()
while IFS= read -r var; do vars+=(--var "$var"); done < <(
  sed -n "s|^ *\"\([A-Z_]*\)\": \"http://localhost:8787\([^\"]*\)\".*|\1:http://localhost:$port\2|p" "$backend_dir/backend/wrangler.jsonc" | sort -u
)
(cd "$backend_dir/backend" && exec bunx wrangler dev --env dev --port "$port" --persist-to "$work/state" "${vars[@]}") >"$work/wrangler.log" 2>&1 &
pids+=($!)

for _ in $(seq 1 120); do
  curl -sf "$MONETA_BACKEND/v1/config" >/dev/null 2>&1 && break
  sleep 0.5
done
curl -sf "$MONETA_BACKEND/v1/config" >/dev/null || { cat "$work/wrangler.log" >&2; exit 1; }

complete_in_browser() {
  local log="$1" pid="$2" url=""
  for _ in $(seq 1 100); do
    url="$(grep -m1 '^http' "$log" || true)"
    [ -n "$url" ] && break
    sleep 0.1
  done
  [ -n "$url" ] || { cat "$log" >&2; exit 1; }
  curl -sL -o /dev/null "$url"
  wait "$pid"
}

echo "== event commands before sign-in"
if moneta events list 2>&1; then echo "expected a failure" >&2; exit 1; fi

echo "== auth status (signed out)"
moneta auth status

echo "== auth login"
"$moneta" auth login --with google --no-browser --profile "$profile" >"$work/login.out" 2>"$work/login.err" &
login=$!
complete_in_browser "$work/login.err" "$login"
cat "$work/login.out"

echo "== auth status"
moneta auth status

echo "== accounts link github"
"$moneta" accounts link github --no-browser --profile "$profile" >"$work/link.out" 2>"$work/link.err" &
link=$!
complete_in_browser "$work/link.err" "$link"
cat "$work/link.out"

echo "== accounts list"
moneta accounts list
github_id="$(moneta accounts list | awk '$2 == "github" { print $1 }')"
[ -n "$github_id" ] || { echo "github account missing" >&2; exit 1; }

echo "== accounts unlink"
moneta accounts unlink "$github_id"
if moneta accounts list | grep -q github; then echo "github account still linked" >&2; exit 1; fi

echo "== event commands after sign-in"
moneta events list

echo "== auth logout"
moneta auth logout
moneta auth status
[ ! -e "$work/session" ] || { echo "session file remains" >&2; exit 1; }
echo "PASS"
