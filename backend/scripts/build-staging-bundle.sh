#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/.."

OUT=dist/staging
rm -rf "$OUT"
bunx wrangler deploy --dry-run --env staging --outdir "$OUT"
bun scripts/staging-metadata.ts > "$OUT/metadata.json"

echo
echo "Modules to upload with metadata.json:"
(cd "$OUT" && ls worker.js)
echo
echo "Bundle directory: $(pwd)/$OUT"
echo "Metadata: $(pwd)/$OUT/metadata.json"
echo "Set these secrets after the first upload: ROUTING_KEY VAULT_KEY APNS_KEY"
