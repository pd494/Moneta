#!/usr/bin/env bash
set -euo pipefail

# Usage: BACKEND_DIR=<checkout of origin/backend/b10-device-push> [PORT=8787] scripts/e2e/google.sh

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

echo "== auth login"
"$moneta" auth login --with google --no-browser --profile "$profile" >"$work/login.out" 2>"$work/login.err" &
login=$!
url=""
for _ in $(seq 1 100); do
  url="$(grep -m1 '^http' "$work/login.err" || true)"
  [ -n "$url" ] && break
  sleep 0.1
done
[ -n "$url" ] || { cat "$work/login.err" >&2; exit 1; }
curl -sL -o /dev/null "$url"
wait "$login"
cat "$work/login.out"

account="$(moneta accounts list | awk '$2 == "google" { print $1 }')"
token="$(curl -sf -X POST -H "Authorization: Bearer $(cat "$MONETA_SESSION_FILE")" "$MONETA_BACKEND/v1/accounts/$account/token" | jq -r .accessToken)"
api="$(curl -sf "$MONETA_BACKEND/v1/config" | jq -r .providers.google.calendarApi)"
google() { curl -sf -H "Authorization: Bearer $token" "$@"; }

echo "== sync"
moneta sync

echo "== seed an invitation in the fake Google API"
me="$(google "$api/calendars/primary" | jq -r .id)"
google -X POST -H "Content-Type: application/json" "$api/calendars/primary/events" -d @- <<EOF | jq -c '{id, summary}'
{"id": "invite00001", "summary": "Design review",
 "start": {"dateTime": "2026-12-15T13:00:00Z"}, "end": {"dateTime": "2026-12-15T14:00:00Z"},
 "attendees": [{"email": "sam@example.com", "organizer": true, "responseStatus": "accepted"},
               {"email": "$me", "self": true, "responseStatus": "needsAction"}]}
EOF

echo "== sync"
moneta sync

echo "== events create with guests and Meet"
created="$(moneta events create "Planning" --start 2026-12-14T09:00:00Z --for 45m \
  --guest ana@example.com --guest bo@example.com --meet --json)"
id="$(jq -r .event.id <<<"$created")"
jq -c '.event | {id, title}' <<<"$created"

echo "== events create a daily series"
series="$(moneta events create "Standup" --start 2026-12-14T08:00:00Z --for 15m --repeat daily --json | jq -r .event.id)"
echo "$series"

echo "== events list"
moneta events list --from 2026-12-14 --to 2026-12-16

echo "== events edit"
moneta events edit "$id" --title "Planning v2" --location "Room 4B"

echo "== events edit one occurrence"
moneta events edit "$series@2026-12-16T08:00:00Z" --scope this --title "Standup with design"

echo "== events delete one occurrence"
moneta events delete "$series@2026-12-17T08:00:00Z" --scope this

echo "== events respond"
moneta events respond invite00001 yes --note "See you there"

echo "== read the events from the fake Google API"
planning="$(google "$api/calendars/primary/events/$id")"
jq -c '{id, summary, location, status, guests: [.attendees[].email], meet: .conferenceData.entryPoints[0].uri}' <<<"$planning"
[ "$(jq -r .summary <<<"$planning")" = "Planning v2" ] || fail "the edit did not reach Google"
jq -e '.conferenceData.conferenceId' <<<"$planning" >/dev/null || fail "Google created no Meet"
occurrence="$(google "$api/calendars/primary/events/${series}_20261216T080000Z")"
jq -c '{id, summary, recurringEventId, originalStartTime}' <<<"$occurrence"
[ "$(jq -r .summary <<<"$occurrence")" = "Standup with design" ] || fail "the occurrence edit did not reach Google"
google "$api/calendars/primary/events/${series}_20261217T080000Z" | jq -c '{id, status}'
invite="$(google "$api/calendars/primary/events/invite00001")"
jq -c '[.attendees[] | {email, responseStatus, comment}]' <<<"$invite"
[ "$(jq -r '.attendees[] | select(.self) | .responseStatus' <<<"$invite")" = "accepted" ] || fail "the reply did not reach Google"

echo "== events delete"
receipt="$(moneta events delete "$id" --json | jq -r .receipt)"
google "$api/calendars/primary/events/$id" | jq -c '{id, status}'
[ "$(google "$api/calendars/primary/events/$id" | jq -r .status)" = "cancelled" ] || fail "the delete did not reach Google"

echo "== events undo"
moneta events undo "$receipt"
google "$api/calendars/primary/events/$id" | jq -c '{id, summary, status}'
[ "$(google "$api/calendars/primary/events/$id" | jq -r .status)" = "confirmed" ] || fail "the undo did not restore the event"

echo "== sync again"
moneta sync
moneta outbox
moneta events list --from 2026-12-14 --to 2026-12-17 | tee "$work/list.out"
grep -q "Planning v2" "$work/list.out" || fail "the restored event is missing"
grep -q "Standup with design" "$work/list.out" || fail "the edited occurrence is missing"
grep -q "Design review" "$work/list.out" || fail "the invitation is missing"
[ "$(grep -c "Standup" "$work/list.out")" = "3" ] || fail "expected three standups from Dec 14 to Dec 17 without the deleted one"
echo "== calendars create and edit"
created="$(moneta calendars create "Side project" --tz Europe/Zurich --description "Demo" --json)"
cal="$(jq -r .calendar.id <<<"$created")"
jq -c '.calendar | {id, name, timeZone}' <<<"$created"
moneta calendars edit "$cal" --name "Side project 2" --color "#0088aa" --location "Zurich"
shared="$(google "$api/calendars/$cal")"
[ "$(jq -r .summary <<<"$shared")" = "Side project 2" ] || fail "the shared calendar fields did not reach Google"
entry="$(google "$api/users/me/calendarList/$cal")"
jq -c '{summary, backgroundColor, location}' <<<"$entry"
[ "$(jq -r .backgroundColor <<<"$entry")" = "#0088aa" ] || fail "the personal calendar fields did not reach Google"

echo "== calendars share, upgrade, transfer and unshare"
moneta calendars share "$cal" --with sam@example.com --role reader
moneta calendars share "$cal" --with sam@example.com --role writer
moneta calendars transfer "$cal" --to ana@example.com
moneta calendars acl "$cal" | tee "$work/acl.out"
grep -q "user:sam@example.com  writer" "$work/acl.out" || fail "the upgraded share is missing"
grep -q "user:ana@example.com  owner" "$work/acl.out" || fail "the ownership transfer is missing"
moneta calendars unshare "$cal" --with sam@example.com
google "$api/calendars/$cal/acl" | jq -c '[.items[] | {id, role}]'
[ "$(google "$api/calendars/$cal/acl" | jq '[.items[] | select(.id == "user:sam@example.com")] | length')" = "0" ] || fail "the unshare did not reach Google"

echo "== freebusy"
moneta events create "Focus" --cal "$cal" --start 2026-12-14T09:00:00Z --for 1h >/dev/null
moneta freebusy "$cal" nobody@example.com --from 2026-12-14T00:00:00Z --to 2026-12-15T00:00:00Z
busy="$(moneta freebusy "$cal" nobody@example.com --from 2026-12-14T00:00:00Z --to 2026-12-15T00:00:00Z --json)"
[ "$(jq -r '.[0].busy | length' <<<"$busy")" = "1" ] || fail "expected one busy block"
[ "$(jq -r '.[1].error | length > 0' <<<"$busy")" = "true" ] || fail "expected the unknown calendar to report an error"

echo "== colors and settings"
moneta colors | head -6
[ "$(moneta colors --json | jq '.event | length')" -gt 0 ] || fail "no event colors"
moneta settings show
[ "$(moneta settings show --json | jq -r .timeZone)" = "Etc/GMT" ] || fail "unexpected time zone setting"

echo "== calendars delete"
moneta calendars delete "$cal"
if google "$api/calendars/$cal" >/dev/null 2>&1; then fail "the calendar still exists at Google"; fi
echo "PASS"
