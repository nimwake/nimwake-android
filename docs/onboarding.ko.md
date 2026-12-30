# 온보딩 — 내 앱을 Android 폰에서 호스팅하기

[English](onboarding.md)

빈 폴더에서 시작해 내 사이트를 폰에서 돌리고 인터넷에서 열리게 하기까지를 안내한다. 여기서 다루는 것은 **소비처 레포**다. 내 앱과 도메인을 담는 나만의 레포(보통 비공개)로, nimwake-android를 써서 앱을 폰에 올린다.

> 이 문서는 짝으로 유지한다: `onboarding.md`(영문, 기본)와 `onboarding.ko.md`(국문)는 제목과 코드 블록이 같아야 한다. `make lint`가 이것과, 코드 블록에 나오는 `make` 대상이 실제로 있는지를 검사한다.

## 구성 요소의 관계

```text
your consumer repo      apps/<name>/ (source + nimwake.toml) · domain · token file path (.env)
  └── nimwake-android   pinned by nimwake-android.lock — install, supervisor, deploy-app, ingress
        └── phone        Termux → proot Ubuntu → nimwaked (Core) → your apps, woken on demand
              └── Cloudflare Tunnel (optional) → https://<your name>
```

- **nimwake-android**(이 레포)가 폰을 운영한다. 설치, 부팅, 감시, 배포, 앱 공개를 맡는다.
- **소비처 레포**에는 내 앱과 내 도메인만 있다. 비밀은 넣지 않는다. `.env`에는 토큰 파일의 *경로*만 적는다.
- **Core**(`nimwaked`)는 요청의 `Host` 헤더를 보고, manifest에 그 host를 적은 앱으로 보낸다. 첫 요청에 앱을 띄우고, 쓰지 않으면 내린다.

## 필요한 것

| | |
| - | - |
| 폰 | Termux, Termux:Boot, Termux:API를 **같은 출처**(F-Droid)에서 설치한 Android. `make install`로 준비한다 — [README](../README.md#기기-준비) 참고 |
| 개발 머신 | macOS 또는 Windows + WSL2(Ubuntu). `git`, `make`, `ssh`, `curl`, 그리고 [`guest/node.lock`](../guest/node.lock)의 버전과 같은 Node(예: `mise`로) |
| 도메인 | 선택. 없어도 공개 URL을 받을 수 있다(5단계의 quick tunnel) |

## 1. 폰 준비

nimwake-android를 checkout한 곳에서 한 번:

```sh
make install          # packages, proot Ubuntu, key-only sshd, Core, supervisor, doctor
make doctor           # [OK]/[WARN]/[FAIL] for the phone
make backup           # keep host.conf, apps and app data on this machine
```

ssh가 되기 전까지 사람이 하는 몇 단계(앱 설치, `sshd` 실행, 키 등록)는 README의 기기 준비 절에 있다.

## 2. 소비처 레포 만들기

템플릿을 복사한 뒤, 배포에 쓸 nimwake-android 버전을 고정한다:

```sh
cp -R nimwake-android/examples/consumer-template my-sites
cd my-sites
git init
cp .env.example .env  # NIMWAKE_DEVICE, CLOUDFLARE_TOKEN_FILE — never commit .env
```

`nimwake-android.lock`이 이 레포가 쓸 nimwake-android를 정한다:

```text
repo=nimwake/nimwake-android
rev=v0.7.0
```

- `rev`에는 **릴리스 태그나 commit SHA**를 적는다. 계속 움직이는 `main`은 쓰지 않는다.
- [릴리스](https://github.com/nimwake/nimwake-android/releases)에서 태그를 고르고 [CHANGELOG](../CHANGELOG.md)를 확인한다. 일부 기능은 템플릿이 고정한 것보다 새 버전이 필요하다 — [버전 노트](#버전-노트) 참고.

그 버전을 `.nimwake-android/`(git이 무시)로 받는다:

```sh
make setup
```

## 3. 앱 추가

앱 하나는 `apps/` 아래의 폴더 하나다:

```text
apps/<name>/
  nimwake.toml   Core manifest — name, host, port, command, lifecycle
  exposure       public | lan | tailnet (missing means lan)
  build.env      optional — BUILD_CMD, STATIC_DIR, SERVER_DIR, NIMWAKE_PM for this app
  app/           your project's source (package.json + a lock file), or a symlink to it
  bundle/        build output — created by make deploy, ignored by git
```

내 앱에 맞는 종류를 고른다 — `make new-app`이 그 예시를 복사하고 이름, host, 개인 레포의 다른 앱과 겹치지 않는 port(3200부터)를 채운다. `lan` 앱(기본)에는 LAN 대역 `allow`도 넣는다:

| 내 앱 | 복사할 것 | `command` | 참고 |
| ----- | --------- | --------- | ---- |
| 정적 사이트 — Vite, Vite + TanStack Router / React Router, Docusaurus | `apps/site` | `server.mjs` | 클라이언트 라우터면 `SPA = "1"`, URL마다 페이지가 있는 사이트(Docusaurus)면 `"0"`. 리디렉트와 응답 헤더는 사이트 루트의 `_redirects` · `_headers`(Cloudflare Pages 형식) |
| Next.js | `apps/blog` | `server.js` | `next.config.mjs`에 `output: "standalone"`과 `images.unoptimized: true` |
| Node 서버 — API, 웹훅 수신 | `apps/api` | `server.js` | `build.env`의 `SERVER_DIR`이 빌드 결과를 가리킨다. 그대로 묶음이 된다 |

```sh
make new-app NAME=about KIND=static                          # or KIND=next, KIND=server
make new-app NAME=www KIND=static HOST=www.example.com EXPOSURE=public
```

`apps/about/nimwake.toml`을 확인한다 — 각 항목의 뜻:

| 항목 | 값 |
| ---- | -- |
| `name` | 폴더 이름 — 소문자, 숫자, `-` |
| `[server] host` | 공개 hostname. 방문자가 입력하는 그대로(Cloudflare에 등록하는 이름과 같게) |
| `[server] port`와 `PORT` | 다른 앱이 쓰지 않는 port, 1024–65535, 8080 제외 |
| `[server] allow` | LAN 전용 앱만: `["192.168.0.0/16"]`(내 LAN 대역, 한 줄로) |
| `working_dir` | **적지 않는다** — 배포가 채운다 |

그리고 `apps/about/exposure`: 터널로 공개하려면 `public`, 집 안에서만 쓰려면 `lan`. 집에 더해 밖의 내 기기에서도 열려면 `tailnet`([Tailscale](#내-기기에서만--tailscale)).

배포가 대신 검사하는 규칙(`make deploy`가 폰을 건드리기 전에 거부하거나 경고한다):

**Node 서버**는 `build.env`에 `SERVER_DIR=dist`(앱 폴더 안의 빌드 결과)를 적고, 그 맨 위에 `server.js`나 `server.mjs`를 둔다 — `command`가 돌리는 그 파일이다. `apps/api`가 보여 주는 것, 내 서버도 지킬 것:

- `PORT`와 `HOSTNAME`으로 듣고, 데이터는 `NIMWAKE_DATA_DIR`에, 비밀은 `NIMWAKE_SECRETS_DIR`에서.
- `SIGTERM`을 받으면 하던 요청을 마치고 `shutdown_timeout_seconds` 안에 끝낸다 — 배포할 때마다, 앱이 쉬러 갈 때마다 온다.
- **한 파일로 번들한다**(예시는 esbuild). 번들되지 않는 패키지가 있으면 빌드가 `SERVER_DIR` 안에 운영용 `node_modules`를 두게 한다. 어느 쪽이든 네이티브 모듈은 안 된다 — SQLite는 `better-sqlite3`가 아니라 내장 `node:sqlite`를 쓴다.

여기서 서버가 할 수 없는 것 둘: **WebSocket**(gateway가 `501`로 답한다)과 **응답 뒤에 남긴 일** — 앱이 잠들면 끊길 수 있으니 요청 안에서 끝낸다.

- 빌드는 **개발 머신에서** 한다. 폰에서는 빌드하지 않고, 묶음에 네이티브 모듈(`*.node`)이 있으면 안 된다.
- 런타임은 `guest/node.lock`의 Node(`/opt/node/bin/node`) 하나뿐이다.
- 묶음에 들어갈 의존성을 패키지 매니저의 audit으로 본다 — critical · high가 있으면 알린다(`NIMWAKE_AUDIT=fail`이면 빌드를 멈추고, `off`면 건너뛴다).
- `public` 앱의 `allow`에 `127.0.0.1`이 빠지면 안 된다. 터널 요청이 거기서 온다.
- `VITE_*` 같은 빌드 때 넣는 값은 브라우저에 그대로 보인다. 비밀을 넣지 않는다.
- 비밀(API 키, 비밀번호)은 `make secret APP=<name> KEY=<KEY> < 파일`로 폰에 넣는다 — 표준 입력으로만, `/home/nimwake/secrets/<name>`에 0600, 앱은 `NIMWAKE_SECRETS_DIR`에서 읽는다. `make backup`에는 들어가지 않는다 — 원본은 비밀번호 관리자에.

**npm, pnpm, yarn 모두 된다.** lock 파일이 정한다: 빌드가 앱 폴더에서 레포 최상위까지 올라가며 `pnpm-lock.yaml`, `yarn.lock`, `package-lock.json`을 찾는다. pnpm과 yarn이 설치돼 있지 않으면 Node의 corepack이 받는다(버전은 `package.json`의 `packageManager`로 고정). `NIMWAKE_PM`으로 직접 정할 수도 있다.

**모노레포라면** `apps/<name>/app`을 그 안의 앱으로 향하는 심볼릭 링크로 둔다. lock이 앱 위에 있으면 workspace다: 의존성은 workspace 루트에서 설치하고 앱은 자기 폴더에서 빌드한다. 내부 패키지를 먼저 빌드해야 하면 `apps/<name>/build.env`에 적는다 — `make deploy`와 `make upgrade`가 함께 읽는다:

```sh
# apps/about/build.env
BUILD_CMD="pnpm --filter about... build"
```

**앱이 남겨야 하는 데이터**(SQLite, 업로드, 캐시)는 환경 변수 `NIMWAKE_DATA_DIR`이 가리키는 디렉터리에 둔다 — 폰의 `/home/nimwake/data/<name>`. 배포가 만들고 변수를 채우니 직접 적지 않는다. 작업 디렉터리는 배포마다 새 release 폴더라 거기에 쓴 것은 다음 배포 뒤 사라진다. 데이터 디렉터리는 재배포, rollback, `remove-app`을 거쳐도 남고, `make backup`이 개발 머신으로 복사한다(초기화한 폰에는 `make restore-data`로, 서버 전체는 `make restore-all`로 되살린다).

## 4. 배포하고 LAN에서 확인

```sh
make deploy APP=about    # build → bundle/ → phone → reload; other apps keep running
make status              # apps, Core, supervisor, ingress
```

재적재 뒤 `make deploy`는 **새 release를 한 번 깨워 본다.** 뜨지 않으면(Core가 `FAILED`, 응답 없음, gateway의 5xx) 이전 release로 되돌리고 앱의 마지막 로그를 보여 준 뒤 실패로 끝난다 — 사이트는 옛 버전을 계속 내준다. 처음 올리는 앱이 뜨지 않으면 다시 내린다. `NO_VERIFY=1`이면 건너뛴다. `allow`에 `127.0.0.1`이 없는 앱은 폰 안에서 깨울 수 없다 — 배포가 그렇게 알리고 유지한다.

집 안의 다른 기기에서 앱에 접속하려면, 폰의 gateway를 LAN에 한 번 연다(기본은 loopback만). 그리고 다시 띄운다:

```sh
ssh nimwake-phone 'echo NIMWAKE_LISTEN=0.0.0.0:8080 >> ~/.nimwake-host/host.conf'
make restart
curl -H 'Host: about.example.com' http://<phone IP>:8080/
```

앱이 쉬고 있다가 받는 첫 요청은 **cold start**다(기준 폰에서 정적 사이트 약 1초, Next.js 1.6초). 그 뒤로는 수십 ms다.

## 5. 공개하기

### 도메인 없이 — quick tunnel

```sh
make ingress MODE=quick
make restart
make status              # ingress cloudflare RUNNING — connected https://<random>.trycloudflare.com
```

계정도 토큰도 필요 없다. 터널이 다시 뜰 때마다 URL이 바뀌고, 공개 앱은 **하나**만 된다(첫 번째 `public` 앱, 또는 폰 `host.conf`의 `NIMWAKE_INGRESS_CF_QUICK_HOST`). 시험용이지 계속 쓰는 용도가 아니다.

### 내 도메인으로 — token 모드

1. 도메인을 Cloudflare에 추가한다(Cloudflare Registrar에서 사면 네임서버 단계가 없다).
2. Zero Trust → Networks → Tunnels → **Create a tunnel**(Cloudflared). 토큰을 레포 **밖**의 파일에 저장하고 `chmod 600`. 그 경로를 `.env`의 `CLOUDFLARE_TOKEN_FILE`에 적는다.
3. 공개 앱마다 **Public Hostname**을 추가한다 — `about.example.com` → `HTTP` `localhost:8080`. 앱 하나에 이름 하나, 와일드카드는 쓰지 않는다.
4. 폰에:

```sh
make ingress
make token               # reads the token file through stdin, stores it 0600 on the phone
make restart
make status
```

도메인 여러 개가 터널 하나, 폰 한 대를 함께 쓸 수 있다. 각각을 Public Hostname으로 추가하고 앱마다 `host`를 따로 준다.

### 내 기기에서만 — Tailscale

앱을 공개하지 않고 어디서나 연다. 폰의 도메인과 tailnet 주소는 **폰에 한 번만** 적고, 앱에는 적지 않는다.

1. 폰과 내 기기에 Tailscale 앱을 설치하고 로그인한다. 폰의 Android VPN 설정에서 **Always-on VPN은 켜고**, **VPN 없이 연결 차단은 끈다**. Tailscale의 배터리 사용은 **제한 없음**으로 둔다. Tailscale 관리 페이지에서 폰의 **key expiry를 끈다** — 기본은 180일 뒤 로그아웃이다.
2. 도메인의 DNS에 레코드 하나를 넣는다: `*.home.example.com` → `A` → 폰의 tailnet 주소(`100.x.y.z`, DNS only). MagicDNS는 기기마다 이름이 하나인데 앱은 저마다 이름이 필요하다. 이 주소에는 내 tailnet의 기기만 접속할 수 있다.
3. 폰에 기본 도메인과 받을 주소(내 기기들의 tailnet 주소)를 적는다. `NIMWAKE_LISTEN`을 바꿨으면 `make restart`를 한다. 나머지 둘은 앱을 배포할 때 반영된다:

```text
# ~/.nimwake-host/host.conf on the phone
NIMWAKE_LISTEN=0.0.0.0:8080
NIMWAKE_BASE_DOMAIN=home.example.com
NIMWAKE_TAILNET_ALLOW="100.101.102.103/32 100.101.102.104/32"
```

`100.64.0.0/10`이면 tailnet 전체를 받지만, 통신사도 같은 대역을 쓴다. 유심이 있는 폰에서는 같은 통신망의 다른 사람이 들어올 수 있으니 내 기기 주소만 적는다.

4. 앱을 `tailnet`으로 만들고 배포한다:

```sh
make new-app NAME=notes KIND=server EXPOSURE=tailnet
make deploy APP=notes
curl http://notes.home.example.com:8080/   # from any device on your tailnet
```

배포는 `public`이 아닌 앱의 `aliases`에 `<name>.<기본 도메인>`을, `tailnet` 앱의 `allow`에 tailnet 주소를 더하고, 더한 것을 보여 준다. `tailnet` 앱은 ingress에 넘기지 않는다. 두 값을 바꾸면 앱을 다시 배포한다 — nimwake-android의 `make doctor`가 아직 옛 값인 앱을 알려 주고, tailnet 주소로 gateway가 답하는지도 본다.

## 6. 매일

```sh
make deploy APP=about    # ship a new release (the phone keeps the last three)
make rollback APP=about  # back to the previous release
make status
make logs APP=about      # its output and Core's events (FOLLOW=1 to keep watching)
make verify              # every device check that needs no hands — run it after upgrades
```

**고장 나면 알게 한다.** 폰 화면의 알림은 폰이 꺼지면 아무도 못 본다. 폰의 `host.conf`에 URL 두 개를 넣고 `make restart`:

```text
# ~/.nimwake-host/host.conf on the phone — the URLs are secrets, keep them out of your repo
NIMWAKE_ALERT_URL=https://ntfy.sh/<a-long-random-topic>
NIMWAKE_HEARTBEAT_URL=https://hc-ping.com/<uuid>
NIMWAKE_NAME=phone
```

`NIMWAKE_ALERT_URL`은 문제가 생기면 POST를 받는다 — 서버가 `UNHEALTHY`가 됨, 재부팅이나 Android의 Termux 종료 뒤 꺼져 있었음이 드러남, 저장공간이나 배터리 부족, ingress 실패, 네트워크 복구. Discord · Slack 웹훅이면 `NIMWAKE_ALERT_FORMAT=discord` 또는 `slack`. `NIMWAKE_HEARTBEAT_URL`은 서버가 정상인 동안 10분마다 호출된다. healthchecks.io(또는 Uptime Kuma의 push 모니터)에서 period 10분, grace 10분 이상으로 두면 **신호가 끊길 때 알려 준다 — 폰이 꺼져 있어도.**

nimwake-android 올리기: 새 태그의 CHANGELOG를 읽은 뒤, 명령 하나가 lock · 이 머신 · 폰을 올리고 앱을 전부 다시 배포한다(뜨지 않는 앱은 이전 release를 유지한다):

```sh
make upgrade REV=v0.1.2   # lock → this machine → phone (Core, Host Layer) → restart → redeploy every app
make verify               # then check the phone
git commit -am "nimwake-android v0.1.2"
```

**재시작하면 몇 초 동안 전부 멈춘다** — Galaxy A51에서 약 4초. 이전 서버가 끝난 뒤에 새 서버가 뜨므로 그 사이의 요청은 거부되고, 앱은 모두 잠든 채로 시작한다. `make upgrade`와 `make restart`(`host.conf`를 바꿨을 때)가 그렇다. `make deploy APP=…`는 아니다: 그 앱만 바뀌고 나머지는 계속 돈다.

### 폰이 고장 났을 때

```sh
# in nimwake-android, with ~/.ssh/config pointing at the new phone
make backup               # now and then, while the phone is fine
make restore-all          # on a new or wiped phone: install, host.conf, apps, app data
```

`make backup`은 배포된 앱(지금 release와 직전 release), 앱 데이터, `host.conf`를 복사하고 지난 백업을 덮는다. 비밀 값은 복사하지 않고 이름만 적는다. `make restore-all`은 새 폰을 설치하고 앱마다 한 번씩 깨워 본 뒤, 사람이 해야 할 일을 알려 준다: 다시 넣을 비밀과 터널 토큰, DNS 이름, 배터리 설정, Tailscale. 비밀이 필요한 앱은 넣기 전까지 `[FAIL]`일 수 있다. 앱이나 데이터가 이미 있는 폰이면 거부한다. 옛 폰은 꺼 둔다 — 같은 터널 토큰으로 두 폰이 돌면 요청과 데이터가 갈라진다.

### 새 폰으로 옮기기

```sh
# in nimwake-android, with both phones in ~/.ssh/config
make migrate FROM=nimwake-phone TO=new-phone
make migrate-undo FROM=nimwake-phone TO=new-phone   # back to the old phone
```

두 폰이 모두 살아 있으면 `make migrate`가 비밀까지 전부 폰에서 폰으로 바로 옮긴다. 비밀 값은 개발 머신의 디스크에 쓰지 않는다. 새 폰을 먼저 설치하고, 옛 서버를 멈춘 뒤 복사하고, 해시를 비교하고, 앱마다 깨워 본다. 하나라도 실패하면 옛 폰이 다시 서비스한다. 끝나면 옛 서버는 재부팅해도 멈춰 있고 파일은 모두 남는다. `make migrate-undo`로 되돌리되, 그동안 새 폰에 쓴 데이터는 새 폰에 남는다. 명령이 끝날 때 사람이 할 일을 보여 준다: DNS 이름, `~/.ssh/config`, `host.conf`의 네트워크 값, 배터리 설정, Tailscale.

## 7. 주기 작업과 웹훅

잠든 앱은 자기 cron을 돌리지 못한다. **Core가 정해진 시각에 깨우거나**(Core v0.1.7 이상을 쓴다), 폰 밖에서 호출한다.

```toml
# apps/jobs/nimwake.toml
[schedule]
wake = "0 18 * * *"        # UTC, not local time — 03:00 in Korea
keep_awake_seconds = 0     # extra time to stay up after the job answers
path = "/cron/nightly"     # requested once after waking
```

- **`wake`는 UTC다.** cron 다섯 칸. `make deploy`가 내 시간대의 시각을 보여 주니 확인한다.
- **`path`가 없으면 아무 일도 일어나지 않는다** — 웹 서버는 뜨기만 한다. 작업은 그 경로 뒤에 둔다.
- **Core v0.1.6으로는 모자라다.** 첫 일정이 재시작을 기다리고, 앱끼리 서로 늦추고, LAN만 받는 `allow`가 작업을 거절한다. 폰이 아직 그 버전이면 `make deploy`가 경고한다 — `make upgrade`가 v0.1.7로 올린다.
- **일은 요청 안에서 끝내고** `keep_awake_seconds`는 `0`으로 둔다. 답할 때까지 앱은 깨어 있다. 앞의 회차가 끝나지 않았는데 다음 시각이 되면 그 회차는 로그에 경고를 남기고 건너뛴다. 같은 분의 앱들은 함께 뜬다 — 메모리가 빠듯한 폰이면 시각을 떨어뜨린다.
- **놓친 실행은 건너뛴다. 따라잡지 않는다.** 폰이 꺼져 있거나 그 순간 서버가 재시작되면 그 회차는 사라진다. 작업 시각 앞뒤로 배포나 `make restart`를 하지 않고, 한 번 건너뛰어도 괜찮게 만든다.
- **`allow`는 이 요청에 걸리지 않는다.** 요청이 앱으로 바로 가므로 LAN 전용 앱에 `"127.0.0.1/32"`가 필요 없다 — 이것 때문에 넣었다면 뺀다. 터널도 함께 들어온다.
- **공개 앱이면 그 경로는 인터넷에서도 닿는다.** `Nimwake-Scheduled: 1` 헤더가 있을 때만 작업을 받는다 — 밖에서 온 요청에서는 gateway가 이 헤더를 지운다(Core v0.1.7. 그 전 버전은 지우지 않는다).
- **돌았는지는 폰에서 `nimwake status --json`으로 본다**(Core v0.1.8). 앱의 `schedule`에 다음 예정 시각과 마지막 결과가 있다. `make restart`는 60초 안에 시작하거나 돌고 있는 작업을 알리고 5초를 기다린다 — 매분 깨우는 앱이 있으면 늘 나온다.

| 필요한 것 | 쓰는 것 |
| --------- | ------- |
| 매일 밤 · 10분마다 무언가 돌리기 | 위의 `[schedule]` |
| 같은 일인데 폰의 타이머가 늦어도 돌아야 하거나 재시도가 필요할 때 | GitHub Actions `schedule`, 또는 Cron Trigger를 단 Cloudflare Worker가 앱의 엔드포인트를 부른다 |
| 이벤트에 반응(GitHub push, 결제, 폼) | 그 서비스의 웹훅을 앱으로 |
| 폰이 꺼져 있어도 잃으면 안 되는 일 | 폰 밖의 큐(Cloudflare Queues) — consumer가 앱을 부르고 실패하면 다시 시도한다 |

GitHub Actions에서:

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

Cloudflare Worker에서:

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

폰에서 이것을 믿을 만하게 하는 규칙:

- **작업용 hostname(`jobs.example.com`) 앞에 서비스 토큰을 쓰는 Cloudflare Access 애플리케이션을 둔다.** 토큰을 가진 호출만 통과하므로 앱에는 인증 코드가 필요 없다. 토큰은 GitHub secret이나 Worker secret에 둔다.
- **일은 요청 안에서 끝내고**, 끝나면 응답한다. Nimwake는 마지막 요청 뒤 `idle_timeout_seconds`가 지나면 앱을 내린다 — 응답 뒤에 남겨 둔 일은 끊길 수 있다. 1분이 넘는 작업은 `response_header_timeout_seconds`를 올리거나 나눈다.
- **작업은 여러 번 돌아도 같은 결과가 되게 만든다.** 예약 호출은 늦게, 두 번, 또는 아예 안 올 수 있다(폰 꺼짐, 집 인터넷 끊김). 한 일을 `NIMWAKE_DATA_DIR`에 기록하고 이미 한 일은 건너뛴다.
- **웹훅:** 보낸 쪽의 서명을 확인한다(GitHub는 `X-Hub-Signature-256`). cold start(1–2초)는 GitHub의 10초 제한 안에 든다. 폰이 꺼져 있을 때 온 웹훅은 자동으로 다시 오지 않는다 — 보낸 쪽 페이지에서 재전송한다.
- **앱이 읽는 비밀**(웹훅 secret, API 키)은 `make secret`으로 폰에 넣는다. 레포에 있는 `nimwake.toml`에는 넣지 않는다. 앱은 시작할 때 `$NIMWAKE_SECRETS_DIR/<KEY>`를 읽는다:

```sh
# a secret the app reads at runtime — on the phone, never in the repo or the manifest
make secret APP=jobs KEY=WEBHOOK_SECRET < ~/.secrets/jobs-webhook-secret
make secrets APP=jobs    # names only, never values
```

## 문제 해결

| 이런 것이 보이면 | 이렇게 한다 |
| ---------------- | ----------- |
| `build-app: no server.mjs or server.js in …` | 빌드가 서버를 `SERVER_DIR` 맨 위에 두지 않았다 — `build`의 출력 경로를 본다 |
| `make deploy`가 `native module`로 멈춤 | 의존성이 컴파일된 `.node` 파일을 담고 있다 — 빼거나 순수 JS 대안을 쓴다 |
| `app-manifest: … does not include 127.0.0.1` | `allow`가 있는 `public` 앱 — `allow`를 지우거나 `"127.0.0.1/32"`를 넣는다 |
| `app-manifest: warning: … lan but has no [server] allow` | 터널이 절대 닿지 않게 `allow = ["192.168.0.0/16"]`을 넣는다 |
| `apps: release … did not start (…) — rolling back` | 새 release가 시작하다 죽었다. 메시지 아래 로그가 이유다. 이전 release가 다시 응답한다 |
| `app-manifest: … the phone has no tailnet range` | 폰의 `host.conf`에 `NIMWAKE_TAILNET_ALLOW`를 적는다 |
| `core: … keeping the current set` | Core가 manifest를 거부했다(port 중복, 잘못된 CIDR …). 배포가 이전 것으로 되돌렸다 — 메시지를 읽는다 |
| 정적 사이트에서 `/`는 되는데 `/about`이 404 | 클라이언트 라우터면 `SPA = "1"` |
| gateway가 503 | 폰 메모리가 부족하다(`NIMWAKE_MIN_FREE_MEMORY_MB`) — 깨어 있는 앱을 줄이거나 임계값을 낮춘다 |
| 며칠 켜 둔 뒤 `ssh: connect … refused` | Android가 Termux를 멈췄다. Termux를 열어 `sshd`, 그다음 `nimwake-host start` |
| quick tunnel URL이 안 열림 | 재시작마다 바뀐다 — `make status`에서 새 URL을 읽는다 |

## 버전 노트

| 기능 | nimwake-android | Core |
| ---- | --------------- | ---- |
| Next.js 앱, `make deploy`, Cloudflare ingress, `exposure` | v0.1.0 | v0.1.0 |
| `[server] allow`(다른 peer는 403, 앱을 깨우지 않음) | v0.1.0 | v0.1.0 |
| 정적 사이트(`server.mjs`, `SPA`) | v0.1.1 | v0.1.0 |
| `NIMWAKE_DATA_DIR`(앱의 영구 데이터), `make restore-data` | v0.1.1 | v0.1.0 |
| 폰에서 `nimwake status`(Core control socket) | v0.1.1 | v0.1.2 이상 — v0.1.1은 v0.1.4를 고정한다 |
| 배포 확인과 자동 롤백, `make logs`, `make verify`, `make upgrade` | v0.2.0 | v0.1.4 |
| 폰 밖으로 알리기와 생존 신호(`NIMWAKE_ALERT_URL`, `NIMWAKE_HEARTBEAT_URL`), `make secret` | v0.3.0 | v0.1.4 |
| 정적 사이트의 `_redirects` · `_headers`, `make new-app`, 빌드 때 `npm audit` | v0.4.0 | v0.1.4 |
| pnpm과 yarn, workspace, `build.env` | v0.5.0 | v0.1.4 |
| `[server] aliases` | v0.5.0 | v0.1.6 |
| `[schedule]` | v0.6.0(v0.5.0에는 알려진 버그) | v0.1.7 |
| Node 서버 앱(`KIND=server`, `SERVER_DIR`) | v0.6.0 | v0.1.6 |
| `make backup`에 배포된 앱, `make restore-all`, `make migrate` | v0.7.0 | v0.1.7 |
| 호스트 상태(`/run/nimwake/host.json`, `history.jsonl`, `nimwake-host status --json`) | v0.7.0 | v0.1.7 |
| 예약의 다음 시각과 마지막 결과(`nimwake status --json`), 예약 직전의 재시작 경고 | v0.7.0 다음 | v0.1.8 |
| 결코 동작할 수 없는 설정을 기동 시점에 거부 | v0.7.0 다음 | v0.1.9 |
| `exposure`의 `tailnet`, `NIMWAKE_BASE_DOMAIN`, `NIMWAKE_TAILNET_ALLOW` | v0.6.0 | v0.1.6 |

## 참고

- [계약](contract.ko.md) — 무엇이 안정적인가: 앱 디렉터리, manifest 규칙, 명령, `host.conf` 키, ingress provider
- [소비처 템플릿 README](../examples/consumer-template/README.md) — 템플릿 자체 설명
- [배포 · ingress 계약](../.docs/phases/phase-2/03-deploy-and-ingress-contract.md) · [노출 보안](../.docs/phases/phase-2/04-exposure-security.md)
- [CHANGELOG](../CHANGELOG.md) · [검증 리포트](../.docs/validation/)
