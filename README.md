# Moneta

## Deploy staging

```
cd backend
bun run typecheck && bun run test
bunx wrangler deploy --env staging
```

Set each secret once with `bunx wrangler secret put <name> --env staging`.

- ROUTING_KEY: any random string.
- VAULT_KEY: base64 of 32 random bytes.
- APNS_KEY: PKCS8 PEM of a P-256 key.
