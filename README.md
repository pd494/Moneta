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
- APNS_TEAM_ID: the Apple developer team id.
- APNS_KEY_ID: the id of the APNs auth key.
- APNS_KEY: PKCS8 PEM of that APNs auth key.
