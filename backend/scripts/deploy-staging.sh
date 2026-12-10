#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/.."

SECRETS=(ROUTING_KEY VAULT_KEY APNS_KEY)

WHOAMI=$(bunx wrangler whoami 2>&1 || true)
if ! grep -q "You are logged in" <<<"$WHOAMI"; then
  echo "wrangler is not logged in. Run: bunx wrangler login" >&2
  exit 1
fi
if grep -q "Token Permissions" <<<"$WHOAMI" && ! grep -q "workers_scripts (write)" <<<"$WHOAMI"; then
  echo "wrangler login lacks workers_scripts (write). Run: bunx wrangler login" >&2
  exit 1
fi

bun run typecheck
bun run test
bunx wrangler deploy --env staging

echo
echo "Set each secret once. Wrangler prompts for the value."
for name in "${SECRETS[@]}"; do
  echo "  bunx wrangler secret put $name --env staging"
done
echo "Value formats:"
echo "  ROUTING_KEY: any random string. Example: openssl rand -base64 32"
echo "  VAULT_KEY: base64 of 32 random bytes. Example: openssl rand -base64 32"
echo "  APNS_KEY: PKCS8 PEM of a P-256 key. Example: openssl ecparam -genkey -name prime256v1 | openssl pkcs8 -topk8 -nocrypt"
