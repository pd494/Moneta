# Moneta

## Deploy staging

```
bun run typecheck && bun run test
bunx wrangler deploy --env staging
```

Set each secret once with `bunx wrangler secret put <name> --env staging`.

- ROUTING_KEY: any random string.
- VAULT_KEY: base64 of 32 random bytes. It encrypts the to-dos and account tokens in the database. Never change it, because nothing stored before can be read without it.
- APNS_TEAM_ID: the Apple developer team id.
- APNS_KEY_ID: the id of the APNs auth key.
- APNS_KEY: PKCS8 PEM of that APNs auth key.

## Publish from a push

`.github/workflows/publish.yml` opens and merges pull requests from a push to a `*/project-thread-*` branch. The branch must contain that workflow file. The request is an empty commit on top of the work. It never reaches the pull request.

To open or update a pull request, write `request.md` outside the repository:

```
open feat/short-name

feat: the pull request title

The pull request body.
```

To merge it, only after the owner asks for that merge, use this one line:

```
merge feat/short-name
```

Then push the request:

```
git push origin "+$(git commit-tree HEAD^{tree} -p HEAD -F request.md):refs/heads/<thread branch>"
```

The workflow deletes the thread branch when it is done. A merge waits for the required checks. It stops if `HEAD` is not the last commit of the pull request.

## See changes on an iPhone in seconds

`src/ui/HotReload/phone.ts` runs on a Mac and keeps a second app, "Moneta Dev", up to date on any network. It follows one branch. Each changed Swift file is compiled, signed and sent through a small relay Worker, and the running app swaps the code in. Anything it can't swap, such as a new stored property, an asset or a widget, gets a full build by itself. Release builds contain none of this.

1. Deploy the relay with `bunx wrangler deploy` in `src/ui/HotReload/Relay`, then set two different random secrets, `MAC_TOKEN` and `PHONE_TOKEN`, with `bunx wrangler secret put <name>`.
2. On the Mac, use a checkout of its own and write `~/Library/Application Support/MonetaLive/config.json` with `host`, `macToken`, `phoneToken`, `device` and `branch`. Make the signing key beside it with `openssl genpkey -algorithm ed25519 -out key.pem`. The app refuses any change this key didn't sign. Keep both files out of the repository.
3. Run `bun src/ui/HotReload/phone.ts`.

To show work on the phone, push it to that branch.
