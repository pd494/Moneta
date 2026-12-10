#!/usr/bin/env bash
set -uo pipefail

BASE="${1:?usage: smoke.sh <base-url>}"
BASE="${BASE%/}"
HERE="$(cd "$(dirname "$0")" && pwd)"
WORK="$(mktemp -d)"
RETURN="http://127.0.0.1:9/callback"
RUN="$(bun -e 'console.log(crypto.randomUUID().replaceAll("-", ""))')"
SOCKET_PID=""

cleanup() {
  if [ -n "$SOCKET_PID" ]; then
    kill "$SOCKET_PID" 2>/dev/null
    wait "$SOCKET_PID" 2>/dev/null
  fi
  rm -rf "$WORK"
}
trap cleanup EXIT

pass() { echo "ok   $1"; }
fail() { echo "FAIL $1: $2"; exit 1; }

call() {
  local method="$1" path="$2" body="${3:-}"
  local args=(-sS -X "$method" -H "authorization: Bearer ${BEARER:-${TOKEN:-}}" -w '\n%{http_code}')
  [ -n "$body" ] && args+=(-H 'content-type: application/json' -d "$body")
  local out
  out="$(curl "${args[@]}" "$BASE$path" 2>&1)" || { STATUS=000; BODY="$out"; return 0; }
  STATUS="${out##*$'\n'}"
  BODY="${out%$'\n'*}"
}

expect() {
  local step="$1" want="$2"
  [ "$STATUS" = "$want" ] || fail "$step" "status $STATUS, body $BODY"
}

follow_to_return() {
  local url="$1" hop
  for hop in 1 2 3 4 5 6; do
    local reply code location
    reply="$(curl -sS -o /dev/null -w '%{http_code} %{redirect_url}' "$url")" || return 1
    code="${reply%% *}"
    location="${reply#* }"
    [ "$code" = 302 ] || { echo "status $code at $url" >&2; return 1; }
    case "$location" in
      "$RETURN"*) echo "$location"; return 0 ;;
    esac
    url="$location"
  done
  echo "no return redirect after 6 hops" >&2
  return 1
}

query_param() {
  sed -n "s/.*[?&]$2=\([^&]*\).*/\1/p" <<<"$1"
}

wait_for_socket() {
  local pattern="$1" tries=0
  until grep -q "$pattern" "$WORK/socket.log"; do
    tries=$((tries + 1))
    [ "$tries" -le 50 ] || return 1
    sleep 0.2
  done
}

call GET /v1/config
expect config 200
jq -e '.providers.google.calendarApi and .providers.microsoft.graphApi' >/dev/null <<<"$BODY" || fail config "missing provider bases: $BODY"
pass "config"

EMAIL="smoke-$RUN@example.test"
FINAL="$(follow_to_return "$BASE/v1/oauth/google/start?intent=signin&login_hint=$EMAIL&return=$RETURN")" || fail signin "$FINAL"
TOKEN="$(query_param "$FINAL" session)"
[ -n "$TOKEN" ] || fail signin "no session in $FINAL"
pass "google sign-in through fake oauth"

call GET /v1/me
expect me 200
GOOGLE_ACCOUNT="$(jq -r '[.accounts[] | select(.kind == "google")][0].id // empty' <<<"$BODY")"
[ -n "$GOOGLE_ACCOUNT" ] || fail me "no google account in $BODY"
pass "me lists the google account"

bun "$HERE/socket.ts" "${BASE/#http/ws}/v1/socket?token=$TOKEN" >"$WORK/socket.log" 2>&1 &
SOCKET_PID=$!
wait_for_socket '"type":"hello"' || fail socket "no hello: $(cat "$WORK/socket.log")"
pass "socket hello"

call POST "/v1/accounts/$GOOGLE_ACCOUNT/watch" '{"calendars":["primary"]}'
expect watch 200
pass "watch primary calendar"

call POST "/v1/accounts/$GOOGLE_ACCOUNT/token"
expect "mint token" 200
ACCESS="$(jq -r .accessToken <<<"$BODY")"
BEARER="$ACCESS" call POST /fake/google/calendar/v3/calendars/primary/events '{"summary":"smoke","start":{"dateTime":"2030-01-01T10:00:00Z"},"end":{"dateTime":"2030-01-01T11:00:00Z"}}'
expect "insert fake google event" 200
wait_for_socket '"type":"calendarsDirty"' || fail "calendarsDirty" "none on socket: $(cat "$WORK/socket.log")"
pass "calendarsDirty on socket after event insert"

TODO="smoke-todo-$RUN"
call POST /v1/records/patches "{\"patches\":[{\"patchId\":\"p-$RUN\",\"kind\":\"todo\",\"id\":\"$TODO\",\"set\":{\"title\":\"smoke todo\"}}]}"
expect "create todo" 200
call GET "/v1/records?since=0"
expect "read todo" 200
jq -e --arg id "$TODO" '.records[] | select(.id == $id and .body.title == "smoke todo")' >/dev/null <<<"$BODY" || fail "read todo" "todo missing: $BODY"
pass "todo created and read back since=0"

call POST /v1/oauth/github/link-ticket "{\"return\":\"$RETURN\"}"
expect "link ticket" 200
LINK="$(jq -r .url <<<"$BODY")&login_hint=smoke-$RUN@example.test"
FINAL="$(follow_to_return "$LINK")" || fail "link github" "$FINAL"
GITHUB_ACCOUNT="$(query_param "$FINAL" account)"
[ -n "$GITHUB_ACCOUNT" ] || fail "link github" "no account in $FINAL"
pass "github account linked through fake oauth"

call POST /v1/issues/import "{\"account\":\"$GITHUB_ACCOUNT\",\"ref\":\"acme/widgets#1\"}"
expect "import issue" 200
ISSUE_TODO="$(jq -r .id <<<"$BODY")"
call POST /v1/records/patches "{\"patches\":[{\"patchId\":\"d-$RUN\",\"kind\":\"todo\",\"id\":\"$ISSUE_TODO\",\"set\":{\"completedAt\":1893456000000}}]}"
expect "mark issue todo done" 200
call GET "/v1/records?since=0"
jq -e --arg id "$ISSUE_TODO" '.records[] | select(.id == $id and .body.completedAt == 1893456000000)' >/dev/null <<<"$BODY" || fail "mark issue todo done" "completedAt missing: $BODY"
pass "github issue imported and marked done"

DEVICE="$(bun -e 'console.log(crypto.randomUUID().replaceAll("-", "") + crypto.randomUUID().replaceAll("-", ""))')"
call POST /v1/devices "{\"token\":\"$DEVICE\",\"platform\":\"ios\",\"environment\":\"sandbox\",\"bundleId\":\"app.moneta.smoke\"}"
expect "register device" 200
pass "device registered"
