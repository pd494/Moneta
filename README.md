# Moneta

## Deploy staging

```
cd src/worker
bun run typecheck && bun run test
bunx wrangler deploy --env staging
```

Set each secret once with `bunx wrangler secret put <name> --env staging`.

- ROUTING_KEY: any random string.
- VAULT_KEY: base64 of 32 random bytes.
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

## Install on an iPhone from a link

`.github/workflows/install.yml` builds the app, signs it for the registered iPhone and puts it behind a private link. The link never changes. It always opens the newest build, and a build is deleted after 30 days. Open it in Safari.

To build a branch, push an empty commit with the message `install feat/short-name` on top of the work, to a `*/project-thread-*` branch. The branch must contain `src/install` and the workflow, so start it from `main` or merge `main` first.

```
git push origin "+$(git commit-tree HEAD^{tree} -p HEAD -m 'install feat/short-name'):refs/heads/<thread branch>"
```

You can also run the workflow by hand from the Actions tab.

The repository is public. Never write the link or the device id in it. These secrets hold them:

- INSTALL_TOKEN: the last part of the link, `openssl rand -hex 24`. A new value makes a new link and stops new builds from reaching the old one.
- IPHONE_UDID: the device id of the iPhone. The workflow registers it with Apple when it is new.
