# Contract — what nimwake-android promises

[한국어](contract.ko.md) · [Onboarding](onboarding.md)

This page lists everything a consumer repo or an operator may rely on. **From v1.0.0 these follow SemVer:** changing or removing any of them needs a major version; a minor version may add to them. Something about to go away stays for at least one minor version with a warning first. Anything not listed here — log wording, human-readable `status` lines, files under `~/.nimwake-host/run/`, test output — may change in any release.

> `make lint` checks that every key in `host/host.conf.example` appears on this page, and that every `make` target in its code blocks exists.

## Versions

| | |
| - | - |
| A consumer repo pins | `nimwake-android.lock` → `rev=<release tag or commit SHA>`, never `main` |
| This repo pins Core | `core.lock` → a Core release tag and its commit; `make fetch-core` checks the commit. The keys of `nimwake.toml` and the status JSON are Core's: see [its contract](https://github.com/nimwake/nimwake/blob/main/CONTRACT.md) |
| Node for apps | `guest/node.lock` — version and sha256; installed on the phone as `/opt/node/bin/node` |

## App directory

```text
apps/<name>/
  nimwake.toml   Core manifest
  exposure       public | lan | tailnet  (missing means lan)
  build.env      optional — BUILD_CMD, STATIC_DIR, SERVER_DIR, NIMWAKE_PM for this app
  app/           source, built on your machine (package.json + a lock file), or a symlink to it
  bundle/        what runs on the phone — produced by the build, never built on the phone
```

Manifest rules the deploy enforces before touching the phone:

| Rule | |
| ---- | - |
| `name` | lowercase letters, digits, `-` — it becomes a path on the phone |
| `[server] host`, `aliases` | the public hostname, plus other names for the same app (Core v0.1.6); `aliases` on one line |
| `[server] port` | 1024–65535, not 8080, unique on the phone |
| `[server] allow` | one line. A `public` app must include `127.0.0.1` or leave `allow` out; a `lan` app without it gets a warning, a `tailnet` app is refused |
| `[schedule]` | `wake` is required and UTC; without `path` a warning. Core v0.1.7: the request carries `Nimwake-Scheduled: 1` and `allow` does not apply to it |
| `[runtime] command` | `/opt/node/bin/node` or a binary under `/opt/nimwake/bin/` |
| `working_dir`, `NIMWAKE_DATA_DIR`, `NIMWAKE_SECRETS_DIR` | never set them — the deploy fills them |
| bundle | no native modules (`*.node`) |

What the app is given:

| | |
| - | - |
| Working directory | the release directory — **replaced on every deploy** |
| `NIMWAKE_DATA_DIR` | `/home/nimwake/data/<name>` (0700) — survives redeploy, rollback and `remove-app`; copied by `make backup` |
| `NIMWAKE_SECRETS_DIR` | `/home/nimwake/secrets/<name>` (0700, files 0600) — one file per key, put there by `make secret`; read when the app starts; never backed up |
| Network | it listens on `127.0.0.1:<port>`; requests arrive through the gateway with `X-Forwarded-For` (the rightmost value is the peer the gateway saw) |

## Deploy semantics

| Command | Promise |
| ------- | ------- |
| `deploy-app` | the bundle becomes a new release; Core reloads without touching other apps; the new release is woken once and **rolled back if it does not start** (`NO_VERIFY=1` skips that); the last three releases are kept |
| `rollback-app` | back to the previous release |
| `remove-app` | the app stops and leaves routing; its releases and data stay on the phone |
| `exposure` | only `public` apps are handed to the ingress. `tailnet` is `lan` plus the phone's `NIMWAKE_TAILNET_ALLOW`, added to the app's `allow` |

## Commands

This repo:

```sh
make install                      # set up a phone (idempotent)
make deploy                       # Core and Host Layer onto the phone
make restart                      # restart the supervisor (reads host.conf)
make deploy-app APP=<dir>         # deploy one app directory
make rollback-app NAME=<name>
make remove-app NAME=<name>
make apps                         # apps, host, port, exposure, release, state
make logs APP=<name>              # LINES=, FOLLOW=1
make secret APP=<name> KEY=<KEY>  # value on standard input only
make secrets APP=<name>           # names, never values
make secret-rm APP=<name> KEY=<KEY>
make ingress-enable INGRESS=cloudflare
make ingress-token INGRESS=cloudflare
make ingress-disable
make backup                       # host.conf, soak records, app data, deployed apps → ~/.nimwake-backup/<device>
make restore-data
make restore-all                  # install a new phone and bring back host.conf, apps and app data
make migrate FROM=<ssh name> TO=<ssh name>       # move the whole server to another phone
make migrate-undo FROM=<ssh name> TO=<ssh name>
make doctor
make device-status
make verify                       # every check that needs no hands
```

Consumer template:

```sh
make setup
make new-app NAME=<name> KIND=static|next|server
make deploy APP=<name>
make rollback APP=<name>
make ingress
make token
make restart
make status
make logs APP=<name>
make secret APP=<name> KEY=<KEY>
make secrets APP=<name>
make verify
make upgrade REV=<tag>
```

On the phone: `nimwake-host start | stop | status [--json] | logs [N]`, and `nimwake` — the Core CLI with the control socket already set (`nimwake status`, `nimwake status --json`; the JSON is Core's contract and carries its own `contract` number).

## Host status

What the phone itself is doing, for a dashboard app. `nimwake-host status --json` prints it on the phone, and every app can read it as files — they come with the control socket (`NIMWAKE_CONTROL_SOCKET=1`):

| | |
| - | - |
| `/run/nimwake/host.json` | the object below, rewritten about every 30 seconds and when the server's state changes. A reader never sees a half-written file. **Check `updated_at`**: when the supervisor stops, the file keeps its last values |
| `/run/nimwake/history.jsonl` | one line per housekeeping run (`NIMWAKE_HOUSEKEEPING_INTERVAL`, 10 minutes), oldest first, for `NIMWAKE_HISTORY_DAYS` |

```json
{
  "contract": 1,
  "updated_at": "2026-01-01T00:00:00Z",
  "host_version": "0.7.0",
  "booted_at": "2025-12-28T00:00:00Z",
  "supervisor": { "running": true, "state": "RUNNING", "since": "2025-12-28T00:03:00Z" },
  "last_unclean": { "at": "2025-12-28T00:03:00Z", "cause": "reboot" },
  "battery": { "level": "ok", "percent": 100, "plugged": "PLUGGED_AC", "status": "FULL", "temperature_c": 26.4, "checked_at": "2025-12-31T23:55:00Z" },
  "memory": { "available_mb": 2800, "total_mb": 5300 },
  "storage": { "level": "ok", "free_mb": 96000 },
  "network": { "state": "ONLINE", "since": "2025-12-28T00:03:00Z" }
}
```

```json
{"at":"2026-01-01T00:00:00Z","battery_percent":100,"temperature_c":26.4,"plugged":"PLUGGED_AC","memory_available_mb":2800,"storage_free_mb":96000}
```

A value that could not be read is `null`. New fields do not change `contract`, so ignore the ones you do not know. `supervisor.state` is `STARTING`, `RUNNING`, `BACKOFF`, `UNHEALTHY` or `STOPPED`; `network.state` is `ONLINE`, `DEGRADED`, `OFFLINE` or `RECOVERING`; `battery.level` is `ok`, `low`, `unplugged`, `draining` or `unknown`; `storage.level` is `ok` or `low`; `last_unclean.cause` is `reboot`, `killed` or `unknown`. The apps themselves are in Core's `nimwake status --json`. Every app on the phone can read these files, so they hold no addresses, network names, URLs or log text.

## `host.conf`

`~/.nimwake-host/host.conf` on the phone, `KEY=value`. A missing key takes its default. `make deploy` never overwrites the file; `make backup` keeps a copy.

| Key | Meaning |
| --- | ------- |
| `NIMWAKE_LISTEN` | gateway address. Empty = Core's default `127.0.0.1:8080`; `0.0.0.0:8080` opens it to the LAN |
| `NIMWAKE_BASE_DOMAIN` | the deploy adds `<name>.<base domain>` to the `aliases` of every app that is not `public`. Empty = off. Takes effect when an app is deployed |
| `NIMWAKE_TAILNET_ALLOW` | addresses a `tailnet` app also accepts, CIDRs separated by spaces. No default — a `tailnet` deploy is refused without it. Takes effect when an app is deployed |
| `NIMWAKE_CONTROL_SOCKET` | `1` (default) runs Core with its control socket |
| `NIMWAKE_ISOLATED` | `1` (default) runs Core and apps in an isolated proot |
| `NIMWAKE_MIN_FREE_MEMORY_MB` | Core's memory admission and idle eviction threshold. Empty = off |
| `NIMWAKE_HEALTH_INTERVAL` · `NIMWAKE_HEALTH_FAILURES` | how often the supervisor probes Core, and after how many failures it restarts it |
| `NIMWAKE_MAX_RESTARTS` · `NIMWAKE_RESTART_WINDOW` | crash-loop limit — that many restarts within the window means `UNHEALTHY` |
| `NIMWAKE_HOUSEKEEPING_INTERVAL` | seconds between storage, battery and log-rotation checks |
| `NIMWAKE_HISTORY_DAYS` | how many days of `history.jsonl` to keep (default 7). `0` turns it off |
| `NIMWAKE_MIN_FREE_MB` · `NIMWAKE_STORAGE_CLEANUP` | low-storage alert threshold, and whether rotated logs are removed first |
| `NIMWAKE_NOTIFY` | phone notification command; message in `$1`, kind (`storage`, `battery`, `unhealthy`, `lost`, `ingress`, `network`) in `$2` |
| `NIMWAKE_ALERT_URL` · `NIMWAKE_ALERT_FORMAT` | where to POST the same alerts off the phone, and how: `text` (ntfy and the like), `discord`, `slack`. The URL is a secret |
| `NIMWAKE_HEARTBEAT_URL` | pinged (GET) every housekeeping interval while the server is RUNNING — when the pings stop, that service alerts you, even if the phone is off |
| `NIMWAKE_NAME` | this server's name at the front of every alert |
| `NIMWAKE_BATTERY_WATCH` · `NIMWAKE_BATTERY_LOW` | battery watch on/off, and the low-battery percentage |
| `NIMWAKE_LOG_MAX_KB` · `NIMWAKE_LOG_KEEP` | log rotation size and how many old logs to keep |
| `NIMWAKE_NET_INTERVAL` · `NIMWAKE_NET_GATEWAY` · `NIMWAKE_NET_INTERNET_URL` | network watch interval, router to probe, optional internet probe |
| `NIMWAKE_NET_ON_RECOVER` · `NIMWAKE_NET_HOOK_TIMEOUT` | command run when the network comes back, and its time limit |
| `NIMWAKE_INGRESS` | ingress provider (`cloudflare`), empty = none |
| `NIMWAKE_INGRESS_CF_MODE` · `NIMWAKE_INGRESS_CF_QUICK_HOST` · `NIMWAKE_INGRESS_CF_METRICS` | cloudflare provider: `token` or `quick`, the host quick mode serves, the metrics address |

## Ingress provider

`host/ingress/<provider>/` holds four executables:

| File | Contract |
| ---- | -------- |
| `check` | exit 0 when everything the provider needs is present; otherwise one line saying what is missing |
| `install` | install what it needs; idempotent |
| `run` | run in the foreground. The supervisor restarts it when it exits; exit `78` means a configuration error and is not restarted |
| `health` | exit 0 when connected; may print one line (for example the public URL) |

They receive `NIMWAKE_GATEWAY` (where to send traffic), `NIMWAKE_INGRESS_HOSTS` (the hostnames of `public` apps, space-separated), `NIMWAKE_SECRETS` (a 0700 directory for tokens), `NIMWAKE_LOGS`, and every `NIMWAKE_INGRESS_*` key from `host.conf`. The provider forwards those hostnames to the gateway; in cloudflare's `token` mode the `Host` header is unchanged, in `quick` mode it is set to one app's host (`NIMWAKE_INGRESS_CF_QUICK_HOST`, or the first public app).
