#!/usr/bin/env bash
set -euo pipefail

# Usage: BACKEND_DIR=<checkout of the backend branch> [PORT=8787] scripts/e2e/timeblock.sh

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
fail() { echo "FAIL: $*" >&2; exit 1; }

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

expect() {
  local output="$1" pattern="$2"
  grep -q -- "$pattern" <<<"$output" || { echo "expected: $pattern" >&2; echo "$output" >&2; exit 1; }
}

echo "== laptop and phone sign in to one account"
sign_in "$laptop"
sign_in "$phone"
laptop sync

account="$(laptop accounts list | awk '$2 == "google" { print $1 }')"
token="$(curl -sf -X POST -H "Authorization: Bearer $(cat "$work/$laptop")" "$MONETA_BACKEND/v1/accounts/$account/token" | jq -r .accessToken)"
api="$(curl -sf "$MONETA_BACKEND/v1/config" | jq -r .providers.google.calendarApi)"
google() { curl -sf -H "Authorization: Bearer $token" "$@"; }

echo "== laptop adds a todo with an estimate"
todo="$(laptop todos add "Write report" --for 50m --due "tomorrow 5pm" --json | jq -r .todo.id)"
echo "$todo"

echo "== laptop blocks it tomorrow at 2pm"
block="$(laptop todos block "$todo" --at "tomorrow 2pm" --json)"
event="$(jq -r .event.id <<<"$block")"
jq -c '.event | {id, title, start, end}' <<<"$block"

echo "== laptop agenda tomorrow"
agenda="$(laptop agenda tomorrow)"
echo "$agenda"
expect "$agenda" "block of $todo"

echo "== the event in the fake Google API"
stored="$(google "$api/calendars/primary/events/$event")"
jq -c '{id, summary, start: .start.dateTime, end: .end.dateTime, private: .extendedProperties.private}' <<<"$stored"
[ "$(jq -r '.extendedProperties.private.monetaTodoId' <<<"$stored")" = "$todo" ] || fail "Google has no todo id on the block"
[ "$(jq -r .summary <<<"$stored")" = "Write report" ] || fail "the block has the wrong title"

echo "== phone syncs"
phone sync
shown="$(phone todos show "$todo")"
echo "$shown"
expect "$shown" "block  $event"
expect "$shown" "next block"
agenda="$(phone agenda tomorrow)"
echo "$agenda"
expect "$agenda" "$event.*block of $todo"
[ "$(phone events show "$event" --json | jq -r .title)" = "Write report" ] || fail "the phone does not see the block"

echo "== completing the todo leaves the block"
laptop todos done "$todo" >/dev/null
laptop sync
[ "$(google "$api/calendars/primary/events/$event" | jq -r .status)" = "confirmed" ] || fail "done changed the block"
expect "$(laptop todos show "$todo")" "block  $event"

echo "== undo deletes the block"
receipt="$(laptop todos block "$todo" --at "tomorrow 4pm" --for 20m --json | jq -r .receipt)"
[ "$(laptop todos show "$todo" --json | jq '.blocks | length')" = "2" ] || fail "expected two blocks"
laptop todos undo "$receipt"
[ "$(laptop todos show "$todo" --json | jq '.blocks | length')" = "1" ] || fail "undo did not remove the second block"

echo "PASS"
