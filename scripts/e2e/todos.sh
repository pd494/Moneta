#!/usr/bin/env bash
set -euo pipefail

root="$(cd "$(dirname "$0")/../.." && pwd)"
backend_dir="${BACKEND_DIR:?Set BACKEND_DIR to a checkout of the backend branch}"
port="${PORT:-8787}"
work="$(mktemp -d)"
laptop="e2e-laptop-$$"
phone="e2e-phone-$$"
pids=()

cleanup() {
  for pid in ${pids[@]+"${pids[@]}"}; do
    kill "$pid" 2>/dev/null || true
    wait "$pid" 2>/dev/null || true
  done
  rm -rf "$work" "$HOME/Library/Application Support/Moneta/$laptop" "$HOME/Library/Application Support/Moneta/$phone"
}
trap cleanup EXIT

if lsof -nP -iTCP:$port -sTCP:LISTEN >/dev/null 2>&1; then
  echo "Port $port is already in use." >&2
  exit 1
fi

swift build --package-path "$root/swift" >&2
moneta="$(swift build --package-path "$root/swift" --show-bin-path)/moneta"

export MONETA_BACKEND="http://localhost:$port"
unset MONETA_FAKE
laptop() { MONETA_SESSION_FILE="$work/$laptop" "$moneta" "$@" --profile "$laptop"; }
phone() { MONETA_SESSION_FILE="$work/$phone" "$moneta" "$@" --profile "$phone"; }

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

sign_in() {
  local profile="$1" url=""
  MONETA_SESSION_FILE="$work/$profile" "$moneta" auth login --with google --no-browser --profile "$profile" >"$work/login.out" 2>"$work/login.err" &
  local login=$!
  for _ in $(seq 1 100); do
    url="$(grep -m1 '^http' "$work/login.err" || true)"
    [ -n "$url" ] && break
    sleep 0.1
  done
  [ -n "$url" ] || { cat "$work/login.err" >&2; exit 1; }
  curl -sL -o /dev/null "$url"
  wait "$login"
  cat "$work/login.out"
}

backend_todos() {
  curl -sf -H "Authorization: Bearer $(cat "$work/$laptop")" "$MONETA_BACKEND/v1/records?since=0" |
    jq -r '.records[] | select(.kind == "todo" and .deletedAt == null) | [.id, .seq, .body.title, .body.listId, (.body.estimateMinutes // "-"), (.body.completedAt // "open")] | @tsv'
}

expect() {
  local output="$1" pattern="$2"
  grep -q -- "$pattern" <<<"$output" || { echo "expected: $pattern" >&2; exit 1; }
}

echo "== todos before sign-in"
if laptop todos list 2>&1; then echo "expected a failure" >&2; exit 1; fi

echo "== laptop signs in"
sign_in "$laptop"

echo "== laptop adds and edits todos"
laptop todos add "Buy milk"
laptop todos add "Write report" --due 2026-12-10 --for 45m
laptop todos edit "write report" --notes "Q4 numbers"
laptop lists create Errands
laptop todos move "buy milk" --top --list errands

echo "== laptop sync"
laptop sync
laptop outbox

echo "== backend records"
records="$(backend_todos)"
echo "$records"
expect "$records" "Buy milk"
expect "$records" "Write report"

echo "== phone signs in to the same account and syncs"
sign_in "$phone"
phone sync
phone lists
phone todos list
expect "$(phone todos list)" "Buy milk.*\[Errands\]"

echo "== laptop edits the title and estimate, then the phone edits the title"
laptop todos edit "write report" --title "Write report (laptop)" --for 30m
phone todos edit "write report" --title "Write report (phone)"
phone todos done "buy milk"

echo "== both sync"
laptop sync
phone sync

echo "== laptop"
laptop todos list --done
both="$(laptop todos list)"
echo "$both"
expect "$both" "Write report (phone).*30m"
echo "== phone"
both="$(phone todos list)"
echo "$both"
expect "$both" "Write report (phone).*30m"
expect "$(laptop todos list --done)" "\[x\]  Buy milk"

echo "== backend records"
records="$(backend_todos)"
echo "$records"
expect "$records" "Write report (phone).*30"

echo "PASS"
