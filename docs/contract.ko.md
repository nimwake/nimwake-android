# 계약 — nimwake-android가 약속하는 것

[English](contract.md) · [온보딩](onboarding.ko.md)

소비처 레포와 운영자가 기대도 되는 것을 모두 적는다. **v1.0.0부터 SemVer를 따른다:** 아래 것을 바꾸거나 없애려면 major 버전이 필요하고, minor 버전은 더하기만 한다. 없앨 것은 적어도 한 minor 동안 경고와 함께 남긴다. 여기에 없는 것 — 로그 문장, 사람이 읽는 `status` 줄, `~/.nimwake-host/run/` 아래 파일, 테스트 출력 — 은 어느 릴리스에서든 바뀔 수 있다.

> `make lint`가 `host/host.conf.example`의 모든 키가 이 문서에 있는지, 코드 블록의 `make` 대상이 실제로 있는지 검사한다.

## 버전

| | |
| - | - |
| 소비처 레포가 고정하는 것 | `nimwake-android.lock` → `rev=<릴리스 태그나 commit SHA>`, `main`은 쓰지 않는다 |
| 이 레포가 Core를 고정하는 것 | `core.lock` → Core 릴리스 태그와 그 commit. `make fetch-core`가 commit을 확인한다. `nimwake.toml`의 키와 상태 JSON은 Core의 것이다 — [Core의 계약](https://github.com/nimwake/nimwake/blob/main/CONTRACT.md) |
| 앱의 Node | `guest/node.lock` — 버전과 sha256. 폰에 `/opt/node/bin/node`로 설치된다 |

## 앱 디렉터리

```text
apps/<name>/
  nimwake.toml   Core manifest
  exposure       public | lan | tailnet  (missing means lan)
  build.env      optional — BUILD_CMD, STATIC_DIR, SERVER_DIR, NIMWAKE_PM for this app
  app/           source, built on your machine (package.json + a lock file), or a symlink to it
  bundle/        what runs on the phone — produced by the build, never built on the phone
```

배포가 폰을 건드리기 전에 검사하는 manifest 규칙:

| 규칙 | |
| ---- | - |
| `name` | 소문자, 숫자, `-` — 폰의 경로 이름이 된다 |
| `[server] host`, `aliases` | 공개 hostname과 같은 앱의 다른 이름(Core v0.1.6). `aliases`는 한 줄로 |
| `[server] port` | 1024–65535, 8080 제외, 폰에서 겹치지 않게 |
| `[server] allow` | 한 줄로. `public` 앱은 `127.0.0.1`을 넣거나 `allow`를 빼야 한다. `allow`가 없는 `lan` 앱은 경고, `tailnet` 앱은 거부 |
| `[schedule]` | `wake`는 필수이고 UTC. `path`가 없으면 경고. Core v0.1.7: 요청에 `Nimwake-Scheduled: 1`이 붙고 `allow`는 걸리지 않는다 |
| `[runtime] command` | `/opt/node/bin/node` 또는 `/opt/nimwake/bin/` 아래 binary |
| `working_dir`, `NIMWAKE_DATA_DIR`, `NIMWAKE_SECRETS_DIR` | 적지 않는다 — 배포가 채운다 |
| bundle | 네이티브 모듈(`*.node`) 없음 |

앱이 받는 것:

| | |
| - | - |
| 작업 디렉터리 | release 디렉터리 — **배포마다 바뀐다** |
| `NIMWAKE_DATA_DIR` | `/home/nimwake/data/<name>`(0700) — 재배포, rollback, `remove-app`을 거쳐 남고 `make backup`이 복사한다 |
| `NIMWAKE_SECRETS_DIR` | `/home/nimwake/secrets/<name>`(0700, 파일 0600) — 키마다 파일 하나, `make secret`이 넣는다. 앱이 시작할 때 읽는다. 백업하지 않는다 |
| 네트워크 | `127.0.0.1:<port>`에서 듣는다. 요청은 gateway를 거쳐 `X-Forwarded-For`와 함께 온다(맨 오른쪽 값이 gateway가 본 peer) |

## 배포의 의미

| 명령 | 약속 |
| ---- | ---- |
| `deploy-app` | 묶음이 새 release가 된다. Core는 다른 앱을 건드리지 않고 다시 읽는다. 새 release를 한 번 깨워 보고 **뜨지 않으면 되돌린다**(`NO_VERIFY=1`이면 건너뛴다). release는 최근 셋을 남긴다 |
| `rollback-app` | 직전 release로 |
| `remove-app` | 앱이 멈추고 라우팅에서 빠진다. release와 데이터는 폰에 남는다 |
| `exposure` | `public` 앱만 ingress에 넘긴다. `tailnet`은 `lan`에 폰의 `NIMWAKE_TAILNET_ALLOW`를 더한 것 — 앱의 `allow`에 합친다 |

## 명령

이 레포:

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

소비처 템플릿:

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

폰에서: `nimwake-host start | stop | status [--json] | logs [N]`, 그리고 `nimwake` — control socket이 설정된 Core CLI(`nimwake status`, `nimwake status --json`. JSON은 Core의 계약이고 자기 `contract` 번호를 담는다).

## 호스트 상태

폰 자체의 상태 — 대시보드 앱을 위한 것이다. 폰에서는 `nimwake-host status --json`이 출력하고, 모든 앱은 파일로 읽는다. control socket과 함께 온다(`NIMWAKE_CONTROL_SOCKET=1`):

| | |
| - | - |
| `/run/nimwake/host.json` | 아래 객체. 약 30초마다, 그리고 서버의 상태가 바뀔 때 다시 쓴다. 쓰다 만 파일은 읽히지 않는다. **`updated_at`을 확인한다** — supervisor가 멈추면 파일은 마지막 값으로 남는다 |
| `/run/nimwake/history.jsonl` | 정리 작업(`NIMWAKE_HOUSEKEEPING_INTERVAL`, 10분)마다 한 줄, 오래된 것부터, `NIMWAKE_HISTORY_DAYS`일 동안 |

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

읽지 못한 값은 `null`이다. 필드를 더해도 `contract`는 바뀌지 않으니 모르는 필드는 무시한다. `supervisor.state`는 `STARTING`, `RUNNING`, `BACKOFF`, `UNHEALTHY`, `STOPPED`. `network.state`는 `ONLINE`, `DEGRADED`, `OFFLINE`, `RECOVERING`. `battery.level`은 `ok`, `low`, `unplugged`, `draining`, `unknown`. `storage.level`은 `ok`, `low`. `last_unclean.cause`는 `reboot`, `killed`, `unknown`. 앱들의 상태는 Core의 `nimwake status --json`에 있다. 폰의 모든 앱이 이 파일을 읽을 수 있으므로 주소, 네트워크 이름, URL, 로그 문장은 넣지 않는다.

## `host.conf`

폰의 `~/.nimwake-host/host.conf`, `KEY=value`. 없는 키는 기본값을 쓴다. `make deploy`는 이 파일을 덮지 않고, `make backup`이 사본을 남긴다.

| 키 | 의미 |
| -- | ---- |
| `NIMWAKE_LISTEN` | gateway 주소. 비우면 Core 기본값 `127.0.0.1:8080`, `0.0.0.0:8080`이면 LAN에 연다 |
| `NIMWAKE_BASE_DOMAIN` | `public`이 아닌 앱을 배포할 때 `aliases`에 `<name>.<기본 도메인>`을 더한다. 비우면 꺼짐. 앱을 배포할 때 반영된다 |
| `NIMWAKE_TAILNET_ALLOW` | `tailnet` 앱이 더 받을 주소. CIDR을 공백으로 구분한다. 기본값이 없다 — 비어 있으면 `tailnet` 배포를 거부한다. 앱을 배포할 때 반영된다 |
| `NIMWAKE_CONTROL_SOCKET` | `1`(기본)이면 Core를 control socket과 함께 띄운다 |
| `NIMWAKE_ISOLATED` | `1`(기본)이면 Core와 앱을 격리된 proot에서 띄운다 |
| `NIMWAKE_MIN_FREE_MEMORY_MB` | Core의 메모리 입장 제어와 유휴 eviction 임계값. 비우면 꺼짐 |
| `NIMWAKE_HEALTH_INTERVAL` · `NIMWAKE_HEALTH_FAILURES` | supervisor가 Core를 확인하는 간격과, 몇 번 실패하면 재시작하는지 |
| `NIMWAKE_MAX_RESTARTS` · `NIMWAKE_RESTART_WINDOW` | crash loop 한도 — 이 시간 안에 이만큼 재시작하면 `UNHEALTHY` |
| `NIMWAKE_HOUSEKEEPING_INTERVAL` | 저장공간 · 배터리 · 로그 순환 점검 간격(초) |
| `NIMWAKE_HISTORY_DAYS` | `history.jsonl`을 며칠 남길지(기본 7). `0`이면 끈다 |
| `NIMWAKE_MIN_FREE_MB` · `NIMWAKE_STORAGE_CLEANUP` | 저장공간 부족 알림 기준, 그리고 순환된 로그를 먼저 지울지 |
| `NIMWAKE_NOTIFY` | 폰 알림 명령. 메시지는 `$1`, 종류(`storage`, `battery`, `unhealthy`, `lost`, `ingress`, `network`)는 `$2` |
| `NIMWAKE_ALERT_URL` · `NIMWAKE_ALERT_FORMAT` | 같은 알림을 폰 밖으로 POST할 곳과 형식: `text`(ntfy 등), `discord`, `slack`. URL은 비밀이다 |
| `NIMWAKE_HEARTBEAT_URL` | 서버가 RUNNING인 동안 정리 작업 주기마다 GET — 신호가 끊기면 그 서비스가 알린다. 폰이 꺼져도 |
| `NIMWAKE_NAME` | 알림 앞에 붙는 이 서버의 이름 |
| `NIMWAKE_BATTERY_WATCH` · `NIMWAKE_BATTERY_LOW` | 배터리 감시 켜기, 낮은 잔량 기준(%) |
| `NIMWAKE_LOG_MAX_KB` · `NIMWAKE_LOG_KEEP` | 로그 순환 크기와 남길 옛 로그 수 |
| `NIMWAKE_NET_INTERVAL` · `NIMWAKE_NET_GATEWAY` · `NIMWAKE_NET_INTERNET_URL` | 네트워크 감시 간격, 확인할 공유기, 선택적 인터넷 확인 |
| `NIMWAKE_NET_ON_RECOVER` · `NIMWAKE_NET_HOOK_TIMEOUT` | 네트워크가 돌아올 때 돌릴 명령과 그 시간 제한 |
| `NIMWAKE_INGRESS` | ingress provider(`cloudflare`). 비우면 없음 |
| `NIMWAKE_INGRESS_CF_MODE` · `NIMWAKE_INGRESS_CF_QUICK_HOST` · `NIMWAKE_INGRESS_CF_METRICS` | cloudflare provider: `token` 또는 `quick`, quick 모드가 내줄 host, metrics 주소 |

## Ingress provider

`host/ingress/<provider>/`에 실행 파일 넷:

| 파일 | 계약 |
| ---- | ---- |
| `check` | 필요한 것이 다 있으면 0. 아니면 무엇이 없는지 한 줄 |
| `install` | 필요한 것을 설치한다. 멱등 |
| `run` | 포그라운드로 돈다. 끝나면 supervisor가 다시 띄운다. 종료 코드 `78`은 설정 오류라 다시 띄우지 않는다 |
| `health` | 연결돼 있으면 0. 한 줄(예: 공개 URL)을 출력할 수 있다 |

받는 환경 변수: `NIMWAKE_GATEWAY`(보낼 곳), `NIMWAKE_INGRESS_HOSTS`(`public` 앱의 hostname, 공백 구분), `NIMWAKE_SECRETS`(토큰을 두는 0700 디렉터리), `NIMWAKE_LOGS`, 그리고 `host.conf`의 모든 `NIMWAKE_INGRESS_*` 키. provider는 그 이름들을 gateway로 보낸다. cloudflare의 `token` 모드는 `Host` 헤더를 그대로 두고, `quick` 모드는 앱 하나의 host(`NIMWAKE_INGRESS_CF_QUICK_HOST`, 없으면 첫 public 앱)로 바꾼다.
