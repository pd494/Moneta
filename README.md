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
