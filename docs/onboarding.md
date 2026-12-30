# Onboarding — host your own apps on an Android phone

[한국어](onboarding.ko.md)

This guide takes you from an empty folder to your own site running on a phone, reachable from the internet. It covers the **consumer repo**: your own (usually private) repository that holds your apps and domain, and uses nimwake-android to put them on the phone.

> Keep this guide in sync: `onboarding.md` (English, default) and `onboarding.ko.md` (Korean) must have the same headings and the same code blocks — `make lint` checks it, along with every `make` target the code blocks use.

## How the pieces fit

```text
your consumer repo      apps/<name>/ (source + nimwake.toml) · domain · token file path (.env)
  └── nimwake-android   pinned by nimwake-android.lock — install, supervisor, deploy-app, ingress
        └── phone        Termux → proot Ubuntu → nimwaked (Core) → your apps, woken on demand
              └── Cloudflare Tunnel (optional) → https://<your name>
```

- **nimwake-android** (this repo) runs the phone: installing, booting, watching, deploying, and exposing apps.
- **Your consumer repo** only has your apps and your domain. It never contains secrets — `.env` holds a *path* to the token file.
- **Core** (`nimwaked`) routes each request by its `Host` header to the app whose manifest names that host, starts it on the first request, and stops it when idle.

## What you need

| | |
| - | - |
| Phone | Android with Termux, Termux:Boot, Termux:API from the **same source** (F-Droid). Prepared with `make install` — see the [README](../README.md#기기-준비) |
| Dev machine | macOS or Windows + WSL2 (Ubuntu). `git`, `make`, `ssh`, `curl`, and Node at the version in [`guest/node.lock`](../guest/node.lock) (for example via `mise`) |
| Domain | Optional. Without one you can still get a public URL (quick tunnel, step 5) |

## 1. Prepare the phone

Once, from a checkout of nimwake-android:

```sh
make install          # packages, proot Ubuntu, key-only sshd, Core, supervisor, doctor
make doctor           # [OK]/[WARN]/[FAIL] for the phone
make backup           # keep host.conf, apps and app data on this machine
```

The README's device section lists the few manual steps before ssh works (install the apps, start `sshd`, register your key).

## 2. Create your consumer repo

Copy the template, then pin the nimwake-android version you deploy with:

```sh
cp -R nimwake-android/examples/consumer-template my-sites
cd my-sites
git init
cp .env.example .env  # NIMWAKE_DEVICE, CLOUDFLARE_TOKEN_FILE — never commit .env
```

`nimwake-android.lock` decides which nimwake-android your repo uses:

```text
repo=nimwake/nimwake-android
rev=v0.7.0
```

- `rev` is a **release tag or a commit SHA** — never `main`, which moves under you.
- Choose a tag from the [releases](https://github.com/nimwake/nimwake-android/releases) and check the [CHANGELOG](../CHANGELOG.md). Some features need a newer version than the template pins — see [Version notes](#version-notes).

Then fetch that version into `.nimwake-android/` (ignored by git):

```sh
make setup
```

## 3. Add an app

Each app is a folder under `apps/`:

```text
apps/<name>/
  nimwake.toml   Core manifest — name, host, port, command, lifecycle
  exposure       public | lan | tailnet (missing means lan)
  build.env      optional — BUILD_CMD, STATIC_DIR, SERVER_DIR, NIMWAKE_PM for this app
  app/           your project's source (package.json + a lock file), or a symlink to it
  bundle/        build output — created by make deploy, ignored by git
```

Pick the kind that matches your app — `make new-app` copies its example and fills in the name, the host, and a port no other app in your repo uses (from 3200). A `lan` app (the default) also gets `allow` for your LAN:

| Your app | Copy | `command` | Notes |
| -------- | ---- | --------- | ----- |
| Static site — Vite, Vite + TanStack Router / React Router, Docusaurus | `apps/site` | `server.mjs` | `SPA = "1"` for client routers, `"0"` for sites with a page per URL (Docusaurus). Redirects and response headers go in `_redirects` and `_headers` at the site root (Cloudflare Pages format) |
| Next.js | `apps/blog` | `server.js` | `output: "standalone"` and `images.unoptimized: true` in `next.config.mjs` |
| Node server — an API, a webhook receiver | `apps/api` | `server.js` | `SERVER_DIR` in `build.env` names the build output; it becomes the bundle as it is |

```sh
make new-app NAME=about KIND=static                          # or KIND=next, KIND=server
make new-app NAME=www KIND=static HOST=www.example.com EXPOSURE=public
```

Check `apps/about/nimwake.toml` — what each field means:

| Field | Set it to |
| ----- | --------- |
| `name` | the folder name — lowercase letters, digits, `-` |
| `[server] host` | the public hostname, exactly as visitors type it (and as registered in Cloudflare) |
| `[server] port` and `PORT` | a port no other app uses, 1024–65535, not 8080 |
| `[server] allow` | only for LAN-only apps: `["192.168.0.0/16"]` (your LAN, on one line) |
| `working_dir` | **leave it out** — deploy fills it in |

And `apps/about/exposure`: `public` to publish it through the tunnel, `lan` to keep it at home, `tailnet` for home plus your own devices anywhere ([Tailscale](#only-to-your-own-devices--tailscale)).

**A Node server** needs `SERVER_DIR=dist` (its build output, a folder inside the app) in `build.env`, with `server.js` or `server.mjs` at the top — the same file `command` runs. What `apps/api` shows, and your own server should do:

- listen on `PORT` and `HOSTNAME`, keep data in `NIMWAKE_DATA_DIR`, read secrets from `NIMWAKE_SECRETS_DIR`;
- on `SIGTERM`, finish the requests in progress and exit within `shutdown_timeout_seconds` — it arrives on every deploy and every time the app goes idle;
- **bundle into one file** (the example uses esbuild). If a package cannot be bundled, have your build put a production `node_modules` inside `SERVER_DIR`. Native modules do not work either way — for SQLite use the built-in `node:sqlite`, not `better-sqlite3`.

Two things a server cannot do here: **WebSocket** (the gateway answers `501`), and **work after the response** — it can be cut off when the app goes to sleep, so finish it inside the request.

Rules the deploy checks for you (`make deploy` refuses or warns before touching the phone):

- the build runs **on your machine**, never on the phone, and must not contain native modules (`*.node`);
- the only runtime is the Node from `guest/node.lock` (`/opt/node/bin/node`);
- production dependencies are checked with your package manager's audit — critical or high findings are reported (`NIMWAKE_AUDIT=fail` stops the build instead, `off` skips it);
- a `public` app must not have an `allow` that leaves out `127.0.0.1` — tunnel traffic comes from there;
- `VITE_*` and other build-time values end up in the browser — never put secrets there.
- Secrets (API keys, passwords) go to the phone with `make secret APP=<name> KEY=<KEY> < file` — standard input only, stored 0600 in `/home/nimwake/secrets/<name>`, read by the app from `NIMWAKE_SECRETS_DIR`. They are not in `make backup`; keep the originals in your password manager.

**npm, pnpm and yarn all work.** The lock file decides: the build looks for `pnpm-lock.yaml`, `yarn.lock` or `package-lock.json` from the app folder upwards, up to the top of the repository. pnpm and yarn come from Node's corepack if they are not installed (pin the version with `packageManager` in `package.json`). `NIMWAKE_PM` overrides the choice.

**In a monorepo,** point `apps/<name>/app` at the app inside it with a symlink. A lock file above the app means a workspace: dependencies install at the workspace root and the app builds in its own folder. If internal packages must build first, say so in `apps/<name>/build.env` — `make deploy` and `make upgrade` both read it:

```sh
# apps/about/build.env
BUILD_CMD="pnpm --filter about... build"
```

**Data your app keeps** (SQLite, uploads, caches) goes in the directory named by the `NIMWAKE_DATA_DIR` environment variable — `/home/nimwake/data/<name>` on the phone. The deploy creates it and fills the variable in; don't set it yourself. The working directory is a new release folder on every deploy, so anything written there is gone after the next one. The data directory survives redeploys, rollbacks and `remove-app`, and `make backup` copies it to your machine (`make restore-data` puts it back on a wiped phone, `make restore-all` brings back the whole server).

## 4. Deploy and check it on your LAN

```sh
make deploy APP=about    # build → bundle/ → phone → reload; other apps keep running
make status              # apps, Core, supervisor, ingress
```

After the reload, `make deploy` **wakes the new release once**. If it does not start (Core reports `FAILED`, no answer, or a 5xx from the gateway), the deploy puts the previous release back, prints the app's last log lines, and fails — your site keeps serving the old version. A brand-new app that never starts is removed again. Set `NO_VERIFY=1` to skip the check. An app whose `allow` leaves out `127.0.0.1` cannot be woken from the phone itself; the deploy says so and keeps it.

To reach apps from other devices at home, open the phone's gateway to the LAN once (the default is loopback only), then restart:

```sh
ssh nimwake-phone 'echo NIMWAKE_LISTEN=0.0.0.0:8080 >> ~/.nimwake-host/host.conf'
make restart
curl -H 'Host: about.example.com' http://<phone IP>:8080/
```

The first request after the app has been idle is a **cold start** (about 1 s for a static site, 1.6 s for Next.js on the reference phone); after that it is tens of milliseconds.

## 5. Go public

### Without a domain — quick tunnel

```sh
make ingress MODE=quick
make restart
make status              # ingress cloudflare RUNNING — connected https://<random>.trycloudflare.com
```

No account or token. The URL changes every time the tunnel restarts, and it serves **one** public app (the first `public` one, or `NIMWAKE_INGRESS_CF_QUICK_HOST` in the phone's `host.conf`). Good for trying things, not for keeping.

### With your domain — token mode

1. Add the domain to Cloudflare (buying it at Cloudflare Registrar skips the nameserver step).
2. Zero Trust → Networks → Tunnels → **Create a tunnel** (Cloudflared). Save the token to a file **outside** the repo and `chmod 600` it; put that path in `.env` as `CLOUDFLARE_TOKEN_FILE`.
3. Add a **Public Hostname** for each public app — `about.example.com` → `HTTP` `localhost:8080`. One name per app; no wildcards.
4. On the phone:

```sh
make ingress
make token               # reads the token file through stdin, stores it 0600 on the phone
make restart
make status
```

Several domains can share one tunnel and one phone — add each as a Public Hostname and give each app its own `host`.

### Only to your own devices — Tailscale

Reach your apps from anywhere without publishing them. The phone's domain and tailnet addresses are set **once on the phone**; your apps never mention them.

1. Install the Tailscale app on the phone and on your devices, and sign in. On the phone, in Android's VPN settings, turn **Always-on VPN on** and **Block connections without VPN off**, and set Tailscale's battery use to **Unrestricted**. In the Tailscale admin console, **disable key expiry** for the phone — by default it signs out after 180 days.
2. In your domain's DNS, add one record: `*.home.example.com` → `A` → the phone's tailnet address (`100.x.y.z`, DNS only). MagicDNS gives a device one name, and several apps need one each. Only devices on your tailnet can connect to that address.
3. On the phone, set the base domain and the addresses to let in — your devices' tailnet addresses. If `NIMWAKE_LISTEN` changed, `make restart`; the other two take effect when an app is deployed:

```text
# ~/.nimwake-host/host.conf on the phone
NIMWAKE_LISTEN=0.0.0.0:8080
NIMWAKE_BASE_DOMAIN=home.example.com
NIMWAKE_TAILNET_ALLOW="100.101.102.103/32 100.101.102.104/32"
```

`100.64.0.0/10` lets in the whole tailnet, but mobile carriers use the same range: on a phone with a SIM, others on that network could get in. List your devices there.

4. Make the app `tailnet` and deploy it:

```sh
make new-app NAME=notes KIND=server EXPOSURE=tailnet
make deploy APP=notes
curl http://notes.home.example.com:8080/   # from any device on your tailnet
```

The deploy adds `<name>.<base domain>` to the `aliases` of every app that is not `public`, and the tailnet addresses to the `allow` of `tailnet` apps, and prints what it added. `tailnet` is never handed to the ingress. After changing either value, deploy the apps again — `make doctor` in nimwake-android names the ones still on the old value, and checks that the gateway answers on the tailnet address.

## 6. Day to day

```sh
make deploy APP=about    # ship a new release (the phone keeps the last three)
make rollback APP=about  # back to the previous release
make status
make logs APP=about      # its output and Core's events (FOLLOW=1 to keep watching)
make verify              # every device check that needs no hands — run it after upgrades
```

**Know when it breaks.** A notification on the phone's screen helps nobody when the phone is off. Set two URLs in the phone's `host.conf`, then `make restart`:

```text
# ~/.nimwake-host/host.conf on the phone — the URLs are secrets, keep them out of your repo
NIMWAKE_ALERT_URL=https://ntfy.sh/<a-long-random-topic>
NIMWAKE_HEARTBEAT_URL=https://hc-ping.com/<uuid>
NIMWAKE_NAME=phone
```

`NIMWAKE_ALERT_URL` gets a POST when something goes wrong — the server became `UNHEALTHY`, it was found down after a reboot or after Android stopped Termux, storage or battery is low, the ingress failed, or the network came back. Use `NIMWAKE_ALERT_FORMAT=discord` or `slack` for those webhooks. `NIMWAKE_HEARTBEAT_URL` is pinged every 10 minutes while the server is healthy; give it a period of 10 minutes and a grace of at least 10 minutes in healthchecks.io (or Uptime Kuma's push monitor), and **it tells you when the pings stop — even when the phone is dead.**

Upgrade nimwake-android: read the new tag's CHANGELOG, then one command updates the lock, this machine and the phone, and redeploys every app (an app that does not start keeps its previous release):

```sh
make upgrade REV=v0.1.2   # lock → this machine → phone (Core, Host Layer) → restart → redeploy every app
make verify               # then check the phone
git commit -am "nimwake-android v0.1.2"
```

**A restart stops everything for a few seconds** — about 4 on a Galaxy A51. The old server ends before the new one starts, so requests in that time are refused, and every app starts asleep. `make upgrade` and `make restart` (after changing `host.conf`) do this. `make deploy APP=…` does not: only that app is replaced and the others keep running.

### If the phone breaks

```sh
# in nimwake-android, with ~/.ssh/config pointing at the new phone
make backup               # now and then, while the phone is fine
make restore-all          # on a new or wiped phone: install, host.conf, apps, app data
```

`make backup` copies the deployed apps (this release and the previous one), their data and `host.conf`, and overwrites the last backup. It never copies secret values, only their names. `make restore-all` sets up the new phone, wakes every app once, and then lists what only you can do: the secrets and the tunnel token to put back, DNS names, battery settings, Tailscale. An app that needs a secret may show `[FAIL]` until you put it back. It refuses a phone that already has apps or data. Make sure the old phone stays off: two phones with the same tunnel token split requests and data.

### Move to a new phone

```sh
# in nimwake-android, with both phones in ~/.ssh/config
make migrate FROM=nimwake-phone TO=new-phone
make migrate-undo FROM=nimwake-phone TO=new-phone   # back to the old phone
```

When both phones work, `make migrate` moves everything, secrets included, straight from one to the other; secret values are never written to your machine's disk. It installs the new phone first, stops the old server, copies, compares hashes, and wakes every app. If any of that fails, the old phone serves again. Afterwards the old server stays stopped, even after a reboot, and keeps all its files. `make migrate-undo` goes back, but data written on the new phone in the meantime stays there. The command ends with what is left for you: DNS names, `~/.ssh/config`, network values in `host.conf`, battery settings, Tailscale.

## 7. Scheduled jobs and webhooks

An app that is asleep cannot run its own cron. **Core can wake it on a schedule** (use Core v0.1.7 or later), or something outside the phone can call it.

```toml
# apps/jobs/nimwake.toml
[schedule]
wake = "0 18 * * *"        # UTC, not local time — 03:00 in Korea
keep_awake_seconds = 0     # extra time to stay up after the job answers
path = "/cron/nightly"     # requested once after waking
```

- **`wake` is UTC.** Five cron fields. `make deploy` prints the time in your own zone so you can check it.
- **Without `path` nothing happens** — a web server just starts. Put the job behind that path.
- **Core v0.1.6 is not enough.** There a first schedule waits for a restart, apps delay each other, and a LAN-only `allow` turns the job away. `make deploy` warns when the phone still runs it — `make upgrade` moves it to v0.1.7.
- **Finish the job inside the request** and leave `keep_awake_seconds` at `0`: the app stays up until it answers. If the previous run is still going when the next one is due, that one is skipped with a warning in the log. Apps due at the same minute start together — on a phone short of memory, keep their times apart.
- **A missed run is skipped, not caught up.** If the phone is off, or the server restarts at that moment, that run is gone. Don't deploy or `make restart` right around a job's time, and make the job safe to skip.
- **`allow` does not apply to it.** The request goes straight to the app, so a LAN-only app needs no `"127.0.0.1/32"` — remove it if you added it for this, because it also lets a tunnel in.
- **On a public app that path is reachable from the internet.** Accept the job only when the request has the header `Nimwake-Scheduled: 1` — the gateway removes it from every request that comes from outside (Core v0.1.7; older versions let it through).
- **To see whether it ran, use `nimwake status --json` on the phone** (Core v0.1.8). The app's `schedule` has the next time and the last result. `make restart` names the jobs that are running or start within 60 seconds and waits 5 seconds — with an app that is woken every minute, that is every time.

| Need | Use |
| ---- | --- |
| Run something every night / every 10 minutes | `[schedule]` above |
| The same, but it must run even if timers on the phone are late, or you want retries | GitHub Actions `schedule`, or a Cloudflare Worker with a Cron Trigger, calling an endpoint of your app |
| React to an event (GitHub push, payment, form) | the service's webhook, pointed at your app |
| Work that must not be lost while the phone is off | a queue outside the phone (Cloudflare Queues) whose consumer calls your app and retries |

From GitHub Actions:

```yaml
# .github/workflows/nightly.yml in your consumer repo
on:
  schedule:
    - cron: "0 15 * * *"   # UTC — 00:00 KST. GitHub may start it minutes late
  workflow_dispatch: {}
jobs:
  run:
    runs-on: ubuntu-latest
    steps:
      - run: |
          curl -fsS -m 120 -X POST https://jobs.example.com/run/nightly \
            -H "CF-Access-Client-Id: ${{ secrets.CF_ACCESS_CLIENT_ID }}" \
            -H "CF-Access-Client-Secret: ${{ secrets.CF_ACCESS_CLIENT_SECRET }}"
```

From a Cloudflare Worker:

```js
// Cloudflare Worker with a Cron Trigger (wrangler.toml: [triggers] crons = ["*/10 * * * *"])
export default {
  async scheduled(event, env, ctx) {
    ctx.waitUntil(fetch("https://jobs.example.com/run/check", {
      method: "POST",
      headers: {
        "CF-Access-Client-Id": env.CF_ACCESS_CLIENT_ID,
        "CF-Access-Client-Secret": env.CF_ACCESS_CLIENT_SECRET,
      },
    }));
  },
};
```

Rules that keep this reliable on a phone:

- **Put a Cloudflare Access application with a service token in front of the job hostname** (`jobs.example.com`). Only callers with the token get through, so the app itself needs no auth code. Store the token as a GitHub secret or a Worker secret.
- **Do the work inside the request** and answer when it is done. Nimwake stops an app `idle_timeout_seconds` after its last request — work left running after the response can be cut off. Raise `response_header_timeout_seconds` for jobs longer than a minute, or split them.
- **Make jobs idempotent.** A scheduled call can arrive late, twice, or not at all (phone off, home internet down). Keep what was done in `NIMWAKE_DATA_DIR` and skip work that is already done.
- **Webhooks:** verify the sender's signature (for GitHub, `X-Hub-Signature-256`). A cold start (1–2 s) fits inside GitHub's 10 s limit. A webhook sent while the phone is off is not retried automatically — redeliver it from the sender's page.
- **Secrets the app reads** (webhook secrets, API keys) go to the phone with `make secret`, never into `nimwake.toml`, which lives in your repo. The app reads `$NIMWAKE_SECRETS_DIR/<KEY>` when it starts:

```sh
# a secret the app reads at runtime — on the phone, never in the repo or the manifest
make secret APP=jobs KEY=WEBHOOK_SECRET < ~/.secrets/jobs-webhook-secret
make secrets APP=jobs    # names only, never values
```

## Troubleshooting

| You see | Do this |
| ------- | ------- |
| `build-app: no server.mjs or server.js in …` | the build did not put the server at the top of `SERVER_DIR` — check the output path in `build` |
| `make deploy` stops: `native module` | a dependency ships a compiled `.node` file — drop it or use a pure-JS alternative |
| `app-manifest: … does not include 127.0.0.1` | a `public` app with `allow` — remove `allow`, or add `"127.0.0.1/32"` |
| `app-manifest: warning: … lan but has no [server] allow` | add `allow = ["192.168.0.0/16"]` so the tunnel can never reach it |
| `apps: release … did not start (…) — rolling back` | the new release crashed on start; the log lines below the message show why. The previous release is serving again |
| `app-manifest: … the phone has no tailnet range` | set `NIMWAKE_TAILNET_ALLOW` in the phone's `host.conf` |
| `core: … keeping the current set` | Core rejected the manifest (duplicate port, bad CIDR …); deploy restored the previous one — read the message |
| `/about` is 404 on a static site, `/` works | set `SPA = "1"` for client-side routers |
| 503 from the gateway | the phone is short on memory (`NIMWAKE_MIN_FREE_MEMORY_MB`) — fewer awake apps, or a lower threshold |
| `ssh: connect … refused` after days of uptime | Android stopped Termux. Open Termux, run `sshd`, then `nimwake-host start` |
| Quick tunnel URL stopped working | it changes on every restart — read the new one from `make status` |

## Version notes

| Feature | nimwake-android | Core |
| ------- | --------------- | ---- |
| Next.js apps, `make deploy`, Cloudflare ingress, `exposure` | v0.1.0 | v0.1.0 |
| `[server] allow` (403 for other peers, does not wake the app) | v0.1.0 | v0.1.0 |
| Static sites (`server.mjs`, `SPA`) | v0.1.1 | v0.1.0 |
| `NIMWAKE_DATA_DIR` (persistent app data), `make restore-data` | v0.1.1 | v0.1.0 |
| `nimwake status` on the phone (Core control socket) | v0.1.1 | v0.1.2 or later — v0.1.1 pins v0.1.4 |
| Deploy check and automatic rollback, `make logs`, `make verify`, `make upgrade` | v0.2.0 | v0.1.4 |
| Alerts off the phone and heartbeat (`NIMWAKE_ALERT_URL`, `NIMWAKE_HEARTBEAT_URL`), `make secret` | v0.3.0 | v0.1.4 |
| `_redirects` · `_headers` for static sites, `make new-app`, `npm audit` at build | v0.4.0 | v0.1.4 |
| pnpm and yarn, workspaces, `build.env` | v0.5.0 | v0.1.4 |
| `[server] aliases` | v0.5.0 | v0.1.6 |
| `[schedule]` | v0.6.0 (v0.5.0 with known bugs) | v0.1.7 |
| Node server apps (`KIND=server`, `SERVER_DIR`) | v0.6.0 | v0.1.6 |
| Deployed apps in `make backup`, `make restore-all`, `make migrate` | v0.7.0 | v0.1.7 |
| Host status (`/run/nimwake/host.json`, `history.jsonl`, `nimwake-host status --json`) | v0.7.0 | v0.1.7 |
| Next time and last result of a schedule (`nimwake status --json`), warning before a restart cuts one off | after v0.7.0 | v0.1.8 |
| Settings that can never work are refused at startup | after v0.7.0 | v0.1.9 |
| `exposure` `tailnet`, `NIMWAKE_BASE_DOMAIN`, `NIMWAKE_TAILNET_ALLOW` | v0.6.0 | v0.1.6 |

## Reference

- [Contract](contract.md) — exactly what is stable: app directory, manifest rules, commands, `host.conf` keys, ingress providers
- [Consumer template README](../examples/consumer-template/README.md) — the template itself (Korean)
- [Deploy and ingress contract](../.docs/phases/phase-2/03-deploy-and-ingress-contract.md) · [Exposure security](../.docs/phases/phase-2/04-exposure-security.md) (Korean)
- [CHANGELOG](../CHANGELOG.md) · [Validation reports](../.docs/validation/)
