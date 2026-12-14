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

## CLI

The `moneta` command is a separate Swift package in `cli/`. It uses the library in `swift/`.

```
swift build --package-path cli
swift test --package-path cli
swift run --package-path cli moneta --help
```

Set `MONETA_BACKEND` to choose the backend. The default is `http://localhost:8787`.
