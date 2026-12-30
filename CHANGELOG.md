# Changelog

이 레포(Android Host Layer)의 변경 기록이다. Core(`nimwaked`)의 변경은 [Core 레포](https://github.com/nimwake/nimwake)가 기록한다.
형식은 [Keep a Changelog](https://keepachangelog.com/ko/1.1.0/), 버전은 [SemVer](https://semver.org/lang/ko/)를 따른다.

릴리스할 때 `[Unreleased]`를 `[X.Y.Z] — YYYY-MM-DD`로 바꾸고 `make release-check TAG=vX.Y.Z`로 확인한 뒤 태그를 단다.
태그를 push하면 `.github/workflows/release.yml`이 같은 검사를 거쳐 GitHub Release를 만든다.

## [Unreleased]

### Core

- **Core `v0.1.9`** (`46d0c5b`) — 결코 동작할 수 없는 설정(`host`의 `*` · `/` · 공백, `port = 0`, 요청이 될 수 없는 `[schedule] path`, 오지 않는 날의 `wake`)이 있으면 거부한다(nimwake#135). 전에는 받아 주고 조용히 실패했다. **이미 배포된 앱에 이런 설정이 있으면 재시작한 뒤 Core가 뜨지 않으므로** 올리기 전에 고친다. Core가 1.0.0에서 약속할 목록은 Core의 [CONTRACT.md](https://github.com/nimwake/nimwake/blob/v0.1.9/CONTRACT.md)에 있다
- Core `v0.1.8` (`23e487d`) — `nimwake status --json`에 마지막 재적재 결과(`last_reload`, nimwake#130)와 앱마다 예약의 다음 시각 · 마지막 결과(`schedule`, nimwake#131). 형식 번호는 1 그대로다

### Added

- `make restart`가 예약 작업이 돌고 있거나 60초 안에 시작하면 앱 이름을 알리고 5초를 기다린다 — 놓친 예약은 다시 돌지 않는다. `FORCE=1`이면 기다리지 않는다
- 앱을 배포 · 되돌리기 · 제거할 때 그 앱의 예약 작업이 돌고 있으면 알린다

### Fixed

- `make deploy-app`이 재적재 결과를 로그 문구로 판단했다 — 앱이 같은 문구를 찍으면 잘못 읽을 수 있었다. 이제 Core가 주는 결과로 판단하고, 거부된 이유를 그대로 보여 준다. Core v0.1.7까지는 전처럼 로그를 읽는다

## [0.7.0] — 2026-12-30

폰이 바뀌거나 고장 나도 서버를 이어 가는 명령(`make restore-all` · `make migrate`)과, 앱이 읽는 호스트 상태(`/run/nimwake/host.json`). `make backup`이 이전 백업을 잃을 수 있던 버그를 고쳤다 — 백업을 쓴다면 올린다. Core는 `v0.1.7` 그대로다.

**올릴 때:** 호스트 상태 파일은 `make deploy` 뒤 `make restart`부터 쓰인다 — `make upgrade`는 재시작까지 한다. 올린 뒤 `make backup`을 한 번 돌리면 배포된 앱도 백업에 들어간다. v0.6.0 이하로 만든 백업에는 앱이 없어 `restore-all`에 쓸 수 없다.

**기기 검증:** 폰에서 `make verify` 7단계를 통과했고(2026-12-30), 전체 백업과 격리된 앱에서 호스트 상태를 읽는 것을 확인했다. **`restore-all`과 `migrate`는 아직 두 번째 폰에서 끝까지 돌려 보지 않았다**(#118) — 개발 머신의 테스트까지다. 재부팅 뒤 호스트 상태의 갱신도 확인 전이다(#120).

### Added

- **`make restore-all` — 폰이 고장 나거나 없어졌을 때 새 폰을 마지막 백업으로 세운다** (#118): 설치 뒤 `host.conf` · 앱 · 앱 데이터를 놓고 앱마다 깨워 본다. 이미 쓰고 있는 폰이면 거부하고, `FORCE=1`이면 있던 것을 `/home/nimwake/replaced-<시각>/`으로 옮겨 둔다
- **`make migrate FROM=… TO=…` — 두 폰이 모두 살아 있을 때 서버 전체를 옮긴다** (#118): 새 폰을 설치한 뒤 옛 폰을 멈추고 앱 · 데이터 · 비밀 · `host.conf`를 옮긴다. 비밀 값은 개발 머신의 디스크에 쓰지 않는다. 해시를 비교하고 앱마다 깨워 보며, 실패하면 옛 폰을 다시 띄운다. 옛 폰은 재부팅해도 시작하지 않고(`nimwake-host start`가 거부한다) 내용은 그대로 남는다 — `make migrate-undo`로 되돌린다
- `make backup`이 배포된 앱(지금 release와 직전 release · manifest · 노출 선언)도 담는다. **비밀 값은 여전히 담지 않는다** — 이름만 적어 두고 `restore-all`이 다시 넣을 것을 알린다 (#118)
- **호스트 상태를 앱이 읽는다** (#120): 격리된 앱에서는 보이지 않던 배터리 · 온도 · 네트워크 · supervisor 상태 · 켠 시각을 `/run/nimwake/host.json`(약 30초마다)과 `history.jsonl`(10분마다 한 줄, `NIMWAKE_HISTORY_DAYS`일 — 기본 7)로 넘긴다. 폰에서는 `nimwake-host status --json`. 형식은 [계약](docs/contract.ko.md)에 있다. 모든 앱이 읽으므로 주소 · URL · 로그는 넣지 않는다. `make deploy` 뒤 `make restart`부터 쓰인다

### Fixed

- `make deploy`가 `dist/`의 Core가 `core.lock`과 다르면 거부한다 — `git pull`로 `core.lock`이 올라가도 받아 둔 옛 binary가 남아, 폰의 Core를 조용히 내릴 수 있었다. `make install`은 다르면 다시 받는다
- macOS에서 `make deploy-app` · `make deploy`가 `._` 파일을 폰에 함께 올렸다 — 정적 사이트면 그대로 공개됐다. 이미 올라간 것은 앱을 다시 배포하면 새 release에는 없다
- macOS에서 `make restore-data`가 앱 데이터에 `._` 파일을 끼워 넣었다 — macOS tar가 확장 속성을 파일로 묶는다
- 초기화한 폰에 `host.conf`를 되살릴 때 알림 URL(비밀)이 화면에 나왔다 — 가린다
- `make backup`이 앱 데이터를 받다 끊기면 **이전 백업을 비었거나 잘린 것으로 바꾸고 성공으로 끝났다** (#117) — 이제 모두 받은 뒤에만 바꾸고, 끊기면 이전 백업을 둔 채 실패한다. 폰에 앱 데이터가 없으면(초기화한 폰) 이미 받아 둔 것을 지우지 않는다
- macOS에서 `make backup`이 깨어 있던 앱을 알리지 못했다 — BSD sed가 읽지 못하는 문법이었다

## [0.6.0] — 2026-12-26

Node 서버 앱(`KIND=server`)과 내 기기에서만 여는 앱(`exposure`의 `tailnet`). **Core가 `v0.1.7`로 오른다** — 예정된 깨움(`[schedule]`)의 버그 셋을 고쳤다. `[schedule]`을 쓴다면 올린다.

**올릴 때:** Core는 `make restart` 뒤에 들어간다 — `make upgrade`는 재시작까지 한다. 예약 때문에 `allow`에 넣은 `127.0.0.1/32`는 뺀다(터널도 함께 들어온다). 공개 앱의 예약 경로는 `Nimwake-Scheduled: 1` 헤더로 가른다.

**기기 검증:** 서버 앱과 `tailnet` 배포는 폰에서 확인했다(2026-12-26). 릴리스 뒤 같은 날 폰에 Core v0.1.7과 함께 올려 `make verify` 7단계를 통과했고, 매분 일정은 충전 중에 253분 동안 253회 돌았다(앞부분은 v0.1.6). Core의 세 수정은 각각 개발 머신(x86_64)에서 재현 시험으로 봤고, 네트워크 감시 수정은 개발 머신의 테스트까지다. 다른 네트워크에서의 tailnet 접속 · 재부팅 뒤 재연결은 확인 전이다(#109).

### Core

- **Core `v0.1.7`** (`a2b1ed8`, nimwake#127) — 재적재로 더한 첫 `[schedule]`이 재시작 없이 돈다(nimwake#124: 폰에서 사흘 동안 0회였다) · 한 앱의 `keep_awake_seconds`가 다른 앱의 일정을 막지 않는다(#125) · 예약 요청이 `allow`에 걸리지 않고 `Nimwake-Scheduled: 1`이 붙는다(#126)

### Added

- **내 기기에서만 여는 앱 — `exposure`의 `tailnet`** (#109): `lan`과 같되 폰의 `NIMWAKE_TAILNET_ALLOW`를 앱의 `allow`에 합친다. 기본값은 없다 — `100.64.0.0/10`은 통신사 CGNAT 대역이기도 해서 직접 고른다. ingress에는 넘기지 않는다
- **폰의 기본 도메인 — `NIMWAKE_BASE_DOMAIN`** (#109): 공개 앱이 아닌 앱을 배포할 때 `<name>.<기본 도메인>`을 `aliases`에 더한다. 두 값 모두 `host.conf`에 한 번만 적고 배포 때 반영한다. `make doctor`가 옛 값인 앱 · tailnet 주소로 gateway가 답하는지 · 유심이 있는데 CGNAT 대역 전체를 여는지를 본다. 비워 두면 전과 같다
- **Node 서버 앱** (#110): 템플릿 `apps/api`(`node:http` · `node:sqlite` · 토큰 · `SIGTERM`)와 `make new-app KIND=server`. `build-app.sh`는 `build.env`의 `SERVER_DIR`이 있으면 그 디렉터리를 그대로 묶는다 — 맨 위에 `server.mjs`나 `server.js`가 있어야 하고, 네이티브 모듈(`*.node`)이 있으면 이전 묶음을 두고 거절한다. `static` · `next`는 그대로다. `tests/build/server.sh`가 CI에서 묶고 띄워 본다

### Fixed

- `[schedule]` 앱을 배포할 때 폰에서 도는 Core가 v0.1.6 이하면 `make deploy`와 `make doctor`가 알린다 (#95)
- 배포 검사가 LAN 전용 `allow`와 `[schedule] path`를 함께 쓰는 앱을 거부하지 않는다 — Core v0.1.7에서는 된다
- `[schedule]` 예시의 `keep_awake_seconds`를 600에서 0으로 — 일을 요청 안에서 끝내면 필요 없다
- 네트워크 감시가 VPN 인터페이스(`tun*`)를 네트워크로 셌다 — Tailscale을 켠 폰은 Wi-Fi가 끊겨도 `OFFLINE`이 되지 않는다. 이제 뺀다 (#109)
- `make deploy-app`이 멀쩡한 release를 되돌릴 수 있었다 — `allow`에 `127.0.0.1`이 없는 앱을 확인하는 순간 LAN의 다른 요청이 앱을 깨우면 `STARTING` + 403을 실패로 읽었다. 이제 상태가 정해질 때까지 기다린다: `RUNNING`이면 성공, `FAILED`면 되돌린다 (#106)
- `make deploy-app`의 확인 요청이 시간 안에 답을 받지 못하면 **되돌리지 않고 멈췄다** — 뜨지 않는 release의 manifest가 그대로 남았다. 이제 이전 release로 되돌린다

## [0.5.0] — 2026-12-23

macOS에서 앱 배포가 다시 된다. 예정된 깨움(`[schedule]`) · `aliases` · pnpm · yarn · workspace 빌드. **Core가 `v0.1.6`으로 오른다** — 폰에는 `make deploy` 뒤 `make restart`로 들어간다.

### Core

- **Core `v0.1.6`** (`f2efa5e`, #95) — §87 `[server] aliases` · §89 `[schedule]`. v0.1.5는 태그만 있고 릴리스가 없다. 기기에서 `make verify` 7단계 통과 (2026-12-23). **`aliases` · `[schedule]` 자체는 기기 검증 전이다**

### Fixed

- `make test-app` · `make verify`의 app 단계가 Core v0.1.6에서 멈췄다 — 기동 구간 로그가 `queue_us`…에서 `queue_ns`…로 바뀌었다. 둘 다 읽는다
- **macOS에서 `make deploy-app` · `rollback-app` · `remove-app` · `apps` · `doctor`가 문법 오류로 멈췄다** — macOS의 `/bin/sh`(bash 3.2)는 `$( … <<EOF … )` 안의 `case` 패턴 `x)`를 명령 치환의 끝으로 읽는다. `(x)`로 쓴다. `make lint`가 모든 `#!/bin/sh` 스크립트를 그 머신의 `/bin/sh -n`으로 읽어 본다 — CI(macOS)가 잡는다
- `nimwake-host start`가 wake lock을 잡는다 — 부팅 스크립트만 잡아서 `make install` 직후나 Android가 Termux를 내린 뒤 손으로 시작한 서버는 lock 없이 돌았다 (#95, validation/19)

### Added

- **예정된 깨움 (`[schedule]`, Core §89)**: 템플릿 · 온보딩 · 계약. 배포 검사가 `wake`를 내 시간대로 보여 주고(UTC 실수 방지), `path`가 없으면 경고하고, `allow`가 `127.0.0.1`을 막으면 거부한다 — 예약 요청은 gateway를 지나 매번 403이 된다. `make test-schedule`이 매분 일정으로 놓친 횟수를 센다
- **`[server] aliases` (Core §87)**: ingress가 공개할 이름에 넣는다 · 한 줄 검사
- **pnpm · yarn · workspace**: `build-app.sh`가 lock 파일로 패키지 매니저를 정한다 — 앱 폴더에서 레포 최상위까지(`$HOME` 전에서 멈춘다) `pnpm-lock.yaml` · `yarn.lock` · `package-lock.json`. `NIMWAKE_PM`으로 고정. lock이 위에 있으면 workspace — 설치는 거기서, 빌드는 앱 폴더에서. `BUILD_CMD` · 템플릿의 `apps/<앱>/build.env`. 없으면 Node의 corepack이 받는다(WSL PATH의 Windows 쪽 도구는 쓰지 않는다). Next.js standalone: workspace의 깊은 `server.js`를 맨 위에서 부르고, pnpm의 `.pnpm/sharp@*`도 뺀다. audit은 pnpm · yarn 1 · yarn 2+의 형식을 읽는다. `tests/build/package-managers.sh`가 CI에서 실제로 빌드해 띄우고 취약한 의존성을 잡는지 본다

## [0.4.0] — 2026-10-25

보안 수정이 들어간 릴리스다 — **템플릿에서 시작한 개인 레포는 `make upgrade REV=v0.4.0`과 함께 앱의 `next`를 16.4.1 이상으로 올린다.** 그리고 실서비스 앱을 위한 것들: 정적 사이트의 리디렉트 · 보안 헤더, `make new-app`, 빌드 때 의존성 취약점 검사. Core는 그대로 `v0.1.4`.

### Security

- **예시 앱 Next.js 16.3.8 → 16.4.1** — next 16.0.0–16.4.0의 critical 취약점: 인증 없이 원격 코드 실행 둘(이미지 최적화 API에서 SVG · GHSA-2464-fhr4-w9xw, `use cache`의 typed array · GHSA-673q-mjm6-r5xr)과 Server Actions 서비스 거부(GHSA-p3m5-59mp-jv5r). 아래의 새 의존성 검사가 찾았다. 템플릿(#90) · `examples/blog`. 예시는 이미지 최적화를 끄고 `use cache`를 쓰지 않지만 **템플릿에서 시작한 개인 레포는 `next`를 16.4.1 이상으로 올린다**

### Added

- **빌드 때 의존성 취약점 검사**: `build-app.sh`가 `npm ci` 뒤 묶음에 들어갈 의존성(dev 제외)에 `npm audit` — critical · high가 있으면 알린다. `NIMWAKE_AUDIT=fail`이면 멈추고 `off`면 건너뛴다. 오프라인이면 확인하지 못했다고만 한다 (Phase 2 04 T1 — 공개 앱 하나가 뚫리면 폰 전체)
- **템플릿 `make new-app NAME=… KIND=static|next`** (`scripts/new-app.sh`): 예시(site · blog)를 소스만 복사하고 name · host(`HOST`, 기본 `NAME.example.com`) · 개인 레포의 다른 앱과 겹치지 않는 port(3200부터, manifest와 `PORT` 둘 다) · `package.json`과 lock의 이름을 채운다. `EXPOSURE=lan`(기본)이면 LAN 대역 `allow`를 넣는다. 있는 폴더 · 잘못된 이름 · 종류는 거부
- **정적 사이트의 `_redirects` · `_headers`** (Cloudflare Pages · Netlify 형식): 리디렉트(301 · 302 · 303 · 307 · 308, `*` → `:splat`, `:name`, 질의 문자열 유지, 다른 사이트로)와 경로별 응답 헤더(보안 헤더, `Cache-Control` 덮어쓰기 — 200 · 304 · 404 · 리디렉트 모두). 잘못된 줄은 이유와 함께 무시, 두 파일은 내주지 않는다. 템플릿 site에 기본 보안 헤더(`X-Frame-Options` · `Referrer-Policy` · `Permissions-Policy`)

## [0.3.0] — 2026-10-24

실서비스 직전. 서버가 고장 나거나 폰이 꺼지면 밖에서 알게 하고(알림 URL · 생존 신호), 앱의 비밀을 레포 밖 폰에 둔다. Core는 그대로 `v0.1.4`.

### Added

- `make backup`이 깨어 있던 앱(RUNNING · STARTING · STOPPING)의 데이터가 쓰는 중에 복사됐을 수 있다고 이름을 들어 알린다 — 잠든 뒤 다시 하면 된다 (SQLite 등)
- **앱의 비밀 — `make secret`**: `make secret APP=… KEY=… < 파일`이 값을 폰의 `/home/nimwake/secrets/<app>/<KEY>`(디렉터리 0700, 파일 0600)에 둔다 — 표준 입력으로만(터미널 직접 입력 · 명령줄 거부), 빈 값 거부, 임시 파일에서 옮긴다. 배포가 `NIMWAKE_SECRETS_DIR`을 manifest에 넣고(직접 적으면 거부) 디렉터리를 만든다. `secrets`(이름과 시각만) · `secret-rm`. 백업하지 않는다. 템플릿 · 계약 · 온보딩(주기 작업 절의 ssh 명령을 대체). 기기: 넣기 전 missing → 넣은 뒤 다음 시작에서 읽음 · 권한 · 백업에 없음 · 삭제
- **밖으로 알리기와 생존 신호** (`host/lib/alert.sh`): `NIMWAKE_ALERT_URL`(+ `NIMWAKE_ALERT_FORMAT` text · discord · slack)이 상태가 나빠질 때 POST를 받는다 — supervisor `UNHEALTHY`, 재부팅 · Termux 종료 뒤 꺼져 있었음, 저장공간 · 배터리, ingress `UNHEALTHY`, 네트워크 복구. 백그라운드로 보내고 실패하면 다시 시도한다(부팅 직후 네트워크). `NIMWAKE_HEARTBEAT_URL`은 RUNNING인 동안 정리 작업 주기마다 GET — 끊기면 healthchecks.io 등이 알린다(폰이 꺼져도). `NIMWAKE_NAME`이 메시지 앞에. 폰 화면 알림은 같은 함수로. 기기: kill -9로 Termux 종료를 재현하자 `lost (killed)` POST와 heartbeat가 도착

## [0.2.0] — 2026-10-24

v1.0으로 가는 길의 자동 기준 다섯([v1.0](https://github.com/nimwake/nimwake-android/blob/main/.docs/phases/v1.0/README.md)). 배포가 스스로 확인하고 되돌리며, 로그 · 검증 · 올리기가 명령 하나가 됐고, 약속하는 것을 [계약](https://github.com/nimwake/nimwake-android/blob/main/docs/contract.md)으로 적었다. 남은 것은 사람이 필요한 실사용 근거뿐이다. Core는 그대로 `v0.1.4`.

### Added

- **계약 문서** `docs/contract.md`(영문, 기본) · `contract.ko.md` — v1.0부터 SemVer로 약속하는 것: 버전 고정, 앱 디렉터리와 manifest 규칙, 앱이 받는 것, 배포의 의미, 명령, `host.conf` 키 전부, ingress provider. `check-docs`가 `host.conf.example`의 모든 키가 두 판에 있는지 본다
- **템플릿 `make upgrade REV=…`**: nimwake-android 올리기를 한 번에 — lock의 rev(태그나 SHA만, `main` 거부) → setup → 폰에 Core · Host Layer(`fetch-core deploy`) → restart → `apps/`의 앱 전부 재배포(뜨지 않는 앱은 이전 release를 유지하고 실패로 알린다)
- **`make verify`**(이 레포 · 템플릿): 사람 손이 필요 없는 기기 검증을 한 번에 — doctor에 FAIL 없음 · Core socket 응답 · 배터리를 읽고 충전 중 · lifecycle · recovery · LAN(열려 있을 때) · 실제 앱(있을 때, cold · RSS). PASS/FAIL/SKIP과 시간을 표로, 단계별 로그와 `summary.md`를 `dist/verify/<UTC>/`에. soak 중 거부(`FORCE=1`)
- **`make logs APP=…`**(이 레포 · 템플릿): 그 앱의 출력(stdout · stderr)과 Core의 사건만 `시각 out|err|core 내용`으로. `LINES=` · `FOLLOW=1`(최근 줄 뒤로 새 줄을 따라간다, 로그 순환에도). APP 없이는 supervisor · daemon 로그
- **배포 후 확인과 자동 롤백**: `make deploy-app`이 재적재 뒤 새 release를 한 번 깨우고 control socket으로 상태를 본다. 뜨지 않으면(FAILED · 무응답 · 5xx) 이전 manifest로 되돌리고 새 release를 지우며, 앱의 마지막 로그(에러와 파일 · 줄)를 보여 준다. 처음 올린 앱이면 다시 내린다. `allow`에 127.0.0.1이 없으면 확인할 수 없다고만 하고 유지. `NO_VERIFY=1`로 건너뛴다. 기기 stage를 풀 때 수정 시각을 복원하지 않는다(PC와 폰의 시계 차이 경고)

## [0.1.1] — 2026-10-23

실사용 첫 개선. 정적 사이트와 상태를 가진 앱을 올릴 수 있고, 폰의 전원과 Core 상태를 직접 본다. 개인 레포는 이 태그로 고정한다 — [온보딩](https://github.com/nimwake/nimwake-android/blob/main/docs/onboarding.md).

### Core

- **Core `v0.1.4`** (`bf79367`, #71) — §85 control socket · §86 `nimwake` CLI · §84 WebSocket upgrade는 501 · 정지 완료 로그 `took_ms`. v0.1.2 · v0.1.3은 건너뛴다(기동 직후 SIGTERM에 app 생존 · FAILED app에서 CLI 실패)

### Changed

- 예시 앱 Next.js 16.3.6 → 16.3.8 — 템플릿 블로그(#69) · `examples/blog`(#72)
- `make test-app`이 Core의 정지 완료 `took_ms`도 출력한다 — polling으로 잰 `stop_ms`는 거칠다 (validation/18)

### Added

- **온보딩: 주기 작업과 웹훅** — 스케줄러 없이 밖(GitHub Actions `schedule` · Cloudflare Worker Cron Trigger)에서 HTTP로 깨우는 법, Cloudflare Access 서비스 토큰으로 보호, 요청 안에서 끝내기, 멱등, 웹훅 서명, 비밀은 데이터 디렉터리에
- **앱의 영구 데이터 디렉터리**: 배포가 앱마다 `/home/nimwake/data/<name>`(0700)을 만들고 manifest의 `[runtime.env]`에 `NIMWAKE_DATA_DIR`로 알린다. 작업 디렉터리(release)와 달리 재배포 · rollback · `remove-app`을 거쳐 남는다. 소비처가 직접 적으면 배포가 거부한다. `make backup`이 앱 데이터도 가져오고 `make restore-data`가 되살린다(폰의 데이터가 비어 있을 때만, `FORCE=1`). 기기에서 v1 → 재배포 → rollback → remove 동안 카운터가 이어졌다
- **Core에게 직접 묻는다 — control socket** (§85 · §86): daemon을 `--control-socket`으로 띄운다. 격리된 proot에는 Termux 경로가 보이지 않고 proot 안 경로는 Unix socket 한계(108바이트)를 넘으므로, 짧은 `~/.nimwake-host/run/core` 하나만 `/run/nimwake`로 bind한다. 폰에서 `nimwake status`(래퍼), `nimwake-host status`에 Core 버전과 앱 상태, `make apps` · `device-status` · `test-app`이 `SIGUSR1` + 로그 grep 대신 `nimwake status --json`(없으면 예전 방식). 기동 전 디렉터리 0700 · 낡은 socket 정리. `NIMWAKE_CONTROL_SOCKET=0`으로 끈다 (validation/18)
- **배터리 · 전원 감시** (`host/lib/battery.sh`): supervisor가 정리 작업 주기(10분)마다 Termux:API로 잔량 · 충전 연결 · 충전 상태를 보고 `ok` · `unplugged` · `draining`(꽂혀 있는데 방전) · `low`(`NIMWAKE_BATTERY_LOW`, 기본 20%) · `unknown`을 바뀔 때만 `supervisor.log`와 Android 알림에 남긴다. `status`에 배터리 줄, `make doctor`가 Termux:API 응답과 전원을 본다 (#67). soak CSV에 `plugged` · `battery_status` 열(15열)과 요약의 전원 줄. 알림은 종류(storage · battery)마다 따로 남는다 — 10-18 · 10-20 기기에서 USB에 꽂힌 채 하루 약 45%씩 줄어 두 번 꺼졌는데 아무도 몰랐다
- **온보딩 가이드** `docs/onboarding.md`(영문, 기본) · `docs/onboarding.ko.md` — 개인 레포를 만들어 lock을 고정하고, 앱(정적 사이트 · Next.js)을 추가해 배포하고, quick tunnel · 내 도메인으로 공개하기까지. `make lint`의 `check-docs`가 두 판의 제목 뼈대 · 코드 블록이 같은지, 코드 블록의 `make` 대상이 실제로 있는지 본다
- **정적 빌드 사이트** — Vite · Vite + TanStack Router · Docusaurus 같은 정적 사이트를 Next.js 앱처럼 `make deploy APP=…`로. `build-app.sh`가 `next.config.*`가 없으면 빌드 결과(`dist/` · `build/` · `out/`)를 `site/`에, 정적 서버 `runtime/static-server.mjs`(Node 내장 모듈만 · SPA fallback · 해시 파일 immutable 캐시 · ETag · 경로 탈출 · 점 파일 차단)를 `server.mjs`로 묶는다. 템플릿 예시 `apps/site`. 폰에서 cold 1.1s · warm 40–80ms · RSS 58 MB

## [0.1.0] — 2026-10-15

첫 릴리스. Android 폰(root 없음, Termux)을 Nimwake 서버로 — 설치 · 부팅 자동 기동 · 감시와 복구, 그 위에 내 앱을 배포하고 공개하는 계약까지. 기기 검증은 [Android 8항목 근거](https://github.com/nimwake/nimwake-android/blob/main/.docs/validation/09-android-acceptance.md)와 [validation/16](https://github.com/nimwake/nimwake-android/blob/main/.docs/validation/16-core-rc7.md) · [17](https://github.com/nimwake/nimwake-android/blob/main/.docs/validation/17-install-wiped-device.md)에 있다.

### Core

- `core.lock`으로 Core binary를 commit SHA나 태그에 고정한다. 이 레포는 빌드하지 않고 Core CI의 aarch64 artifact만 받는다 (#2, D-A3 · D-A4)
- **Core `v0.1.0`** (`b6fec40`) — rc7(`1e2bf91`)과 런타임이 같다(그 뒤는 기본값 테스트 · dependabot · 버전). 기기에서 lifecycle · 블로그 확인
- rc7에서 #59의 넷: 배치 · 초기화 기기 `make install` · 태그 binary로 lifecycle · recovery · 재부팅 · Wi-Fi · §82 앱별 peer 제한(`[server] allow`) · §83 header 읽기 15초 (#61–#63). 그 전 rc6 (`4f7d991`, #46) — §79 SIGUSR1 상태 스냅샷 · §80 유휴 eviction · §81 `X-Forwarded-For` · `--version`
- 판정 대상이었던 rc5 (#36): rc3 이후 들어온 §77 crash-loop backoff · §78 메모리 입장 제어가 매 요청 경로를 지나 앞선 증거를 돌려 쓸 수 없었다 — rc4로 옮겼다가(#34) 런타임이 같은 rc5로. soak은 24h에서 멈췄다(결함 0, 실제 앱 우선 — #45)
- 그 전 검증: Core main `d7c5590` (`nimwaked 0.1.0`, `nimwake-bench` 포함, #16) — 72h soak 결함 없음 (#33). 처음은 `v0.1.0-rc1` (#7)

### Added

- **수동 기동 경로**: `make fetch-core` · `deploy` · `run` · `stop` — Termux → proot Ubuntu 26.04 → `nimwaked` (#2)
- **supervisor** `nimwake-host start | stop | status | logs`: health probe(미등록 Host → 404), 종료 코드 분류, backoff, crash loop → `UNHEALTHY` (#4)
- **부팅 자동 기동**: Termux:Boot의 `00-sshd` · `10-nimwake`, 단계별 `boot.log`, READY 대기 (#3, #6)
- **설치**: `make install` — 기기 설치를 한 번에, 다시 돌려도 바뀌는 것이 없다 (#14)
- **점검**: `make doctor`(기기 — wake lock · 배터리 예외 · phantom process · sshd · 저장공간) (#6, #8, #12), `make doctor-dev`(개발 머신) (#13)
- **실기기 테스트** `tests/device/`: lifecycle · recovery · boot · LAN · Wi-Fi 복구 · 실패 경로 실험 E2–E4 (#2, #5, #15)
- **bench**: `make bench` — Core와 같은 workload를 기기에서 돌려 CI baseline과 비교 (#16)
- **soak**: 기기에서 도는 sampler와 `make soak-start | soak-stop | soak-report` (#5). 재부팅 뒤 이어서 돈다 (#19, #20). `--md` · `--hours N`로 리포트용 표와 구간 판정 (#23)
- **저장공간 감시**: supervisor가 운영 중 10분마다 보고 1 GB 아래면 `supervisor.log`와 Android 알림, `status`에 표시. 부족하면 알리기 전에 순환된 이전 로그를 먼저 지운다 (#26, #29)
- **로그 순환**: `supervisor.log` · `nimwaked.log` · `boot.log`가 20 MB를 넘으면 `.1`–`.3`으로 민다. daemon이 연 채 쓰는 로그도 잃지 않게 copytruncate. 기동 직전과 RUNNING 동안 10분마다 (#28)
- **네트워크 상태 감시** (PRD §13–§14): supervisor가 30초마다 인터페이스 · 게이트웨이(설정 시) · 외부(설정 시)를 보고 `ONLINE` · `DEGRADED` · `OFFLINE`을 바뀔 때만 `supervisor.log`에 남긴다. `status`에 표시. 끊겨도 Nimwake는 내리지 않는다. Android가 netlink · `/proc/net`을 막아 인터페이스는 `ifconfig`로 본다 — `make install`이 `net-tools`를 설치한다 (#30). 돌아올 때 `RECOVERING`을 거치며 `NIMWAKE_NET_ON_RECOVER`(ingress 재연결 등, PRD §15)를 시간 제한을 걸고 돌린다. `make doctor`가 상태와 게이트웨이 설정을 보고, `make test-wifi`가 supervisor 기록을 확인한다 (#31)
- **기기 상태와 보호**: `make device-status` — 설치된 Core binary와 **실제 메모리에 있는** binary, supervisor · 네트워크 · 저장공간, soak 진행과 끝 시각. 이 기기는 여러 작업이 같이 쓴다 — soak 중에는 `make deploy`(`install` 포함) · `make bench`가 거부한다, `FORCE=1`로 강행 (#38)
- **`allow`와 `exposure` 맞춤** (Core §82): 배포 계약 검사가 public 앱의 `allow`에 127.0.0.1이 빠지면 거부(터널 요청이 모두 403), lan 앱에 `allow`가 없거나 127.0.0.1이 들어 있으면 경고한다 (validation/16)
- **백업**: `make backup`이 기기에만 있는 `host.conf`와 soak 기록을 개발 머신(레포 밖)으로, `make install`이 초기화한 기기에 `host.conf`를 되살린다. 토큰은 폰 밖으로 꺼내지 않는다 (validation/17)
- **사라진 supervisor 감지**: supervisor가 감시 주기마다 `run/heartbeat`를 남기고, 다음 `start`가 이전 실행이 종료 기록 없이 끝났으면 마지막 heartbeat와 부팅 시각으로 **재부팅**인지 **폰이 켜진 채 죽었는지**(Android가 Termux를 내림 — Termux:Boot가 다시 돌지 않는다)를 `supervisor.log` · `status`(`last-lost`) · `make doctor`에 남긴다 (10-15 기기에서 로그가 아무 기록 없이 끊긴 일에서)
- **CI**: shellcheck(버전 고정) · 이식성 금지 패턴 검사 · bats, ubuntu는 항상 · macOS는 개발 머신 코드가 바뀔 때 (#9)
- **릴리스**: `CHANGELOG.md`, `make release-check TAG=…`(CHANGELOG 절 · 정식 릴리스면 `core.lock`이 Core 태그에 고정), 태그 push → `release.yml`이 소스 묶음과 sha256을 GitHub Release로 (#27)
- **메모리 임계값**: `host.conf` `NIMWAKE_MIN_FREE_MEMORY_MB` → Core `--min-free-memory-mb` (§78 입장 제어 · §80 eviction, 기기에서 둘 다 확인) · soak이 MemAvailable을 기록 (#43, validation/14)
- **실제 앱**: 예시 Next.js 블로그(`examples/blog`) — 개발 머신에서 standalone으로 빌드(`make app-blog`, 네이티브 모듈이 섞이면 멈춘다) · 폰에는 Node(`guest/node.lock`, sha256 확인)와 묶음만 · `make test-app`(cold · warm · RSS · 유휴 정지 · SIGUSR1). 폰에서 cold 1.6s · warm 30–50ms · RSS 약 95 MB (#47, #48, validation/13). soak이 실제 앱을 잰다 — `SOAK_HOST` · `SOAK_PATH` (#49)
- **앱 배포 계약** (Phase 2 03): 소비처 앱(`nimwake.toml` — `working_dir` 없이 · `bundle/` · `exposure`)을 `make deploy-app APP=…`이 `releases/<id>`에 놓고 SIGHUP 재적재 — 다른 앱은 그대로, 거부되면 되돌림, release 3개 보관. `rollback-app` · `remove-app` · `apps` (#52)
- **ingress provider 플러그인** (Phase 2 03): `host/ingress/<provider>/{check,install,run,health}` — supervisor가 daemon과 따로 감시 · 78은 재기동 안 함 · 네트워크 복구 때 다시 붙인다. 첫 provider **cloudflare**(token · quick). `make ingress-enable` · `ingress-token`(표준 입력으로만, `secrets/` 0600) · `ingress-disable` · `restart` (#53, #54)
- **소비처 템플릿** `examples/consumer-template` — 개인 레포의 출발점: 이 레포 버전 고정 · Makefile(setup · deploy · rollback · ingress · token · restart · status) · Cloudflare 공개 순서 (#54)
- **노출 보안** (Phase 2 04): daemon과 앱을 `proot-distro --isolated`로(기본) — 격리하지 않으면 앱이 Termux의 SSH 키 · 부팅 스크립트를 읽고 쓴다(기기에서 확인). 앱마다 `exposure`(public · lan, 기본 lan) — ingress는 public 앱만. doctor가 노출 · 격리를 보인다 (#55, #56). Core에 앱별 peer 제한을 요청 (nimwake#66)

### Fixed

- proot가 SIGKILL로 죽으면 남는 고아 `nimwaked`와 application을 supervisor가 정리한다 — 5초 안에 복구 (#15)
- `doctor`가 sshd 실제 적용값(`sshd -T`)으로 비밀번호 로그인을 판정한다 (#8)
- `doctor`가 WSL에서 Windows `adb.exe`로도 동작한다 (#12)
- `fetch-core` · `setup-ubuntu.sh`가 artifact의 모든 binary에 실행 권한을 주고 설치한다 (#16)
- `make deploy`가 끝나면 기기의 stage 디렉터리를 지운다 — 이전 binary가 남아 있었다 (#29)
- `make test-boot`가 부팅이 진행 중이면 READY까지 기다린다 — ssh가 붙자마자 돌면 READY 2초 전에 FAIL했다 (#35). '부팅 직후 모두 SLEEPING' 검사는 soak 중이거나 READY 5분 뒤면 이유를 출력하고 건너뛴다 — sampler가 app을 깨운다 (#39)
- 기기 검증에서 찾은 셋 (#57, validation/15): `deploy-app`의 원격 인자가 빈 값에서 밀렸다(ssh가 인자를 공백으로 잇는다) · provider가 `host.conf`의 `NIMWAKE_INGRESS_*`를 못 받았다 · ingress pid가 바깥 서브셸이라 cloudflared가 고아로 남았다

### Docs

- PRD를 `.docs/prd/NN-그룹/NN-주제.md`로 나눴다. `§N` 번호는 그대로다 (#25)
- 검증 리포트 `.docs/validation/01–15`: 수동 기준선 · 부팅 · rc1 · recovery · LAN · 실험 · soak(rc1 12h · `d7c5590` 24h · 72h) · bench(`d7c5590` · rc5) · 8항목 근거 · 실제 앱(13) · 메모리 임계값(14) · 배포와 공개 URL(15) (#6, #10, #17, #21, #24, #33, #34, #36, #48, #50, #57). rc4 · rc5 재검증 — Boot · Network recovery (#35, #37)
- Phase 2 설계: supervisor를 Rust `nimwake-hostd`로 — 같은 바깥 계약, `supervisor.bats`가 수용 테스트 (#32) · ingress 결정(02, #44) · 배포 · ingress 계약(03, #51) · 노출 보안(04, #55)

### Known limits

- 비밀번호 잠금 기기는 재부팅 뒤 잠금을 한 번 풀어야 Termux:Boot가 돈다 (Android 정책)
- 동시 연결 수십부터 무너진다 — 커널 `somaxconn 128`과 proot(ptrace) 비용. 홈서버 규모에서는 문제 없다 ([validation/08](https://github.com/nimwake/nimwake-android/blob/main/.docs/validation/08-core-d7c5590-bench.md))
- 앱 release 정리(PRD §19)는 Core에 release 구조가 생긴 뒤 — 소비처 앱은 `deploy-app`이 release 3개를 관리한다
- **proot는 보안 sandbox가 아니다.** `--isolated`가 Termux 파일을 감추지만 ptrace 기반이라 탈출 취약점이 있으면 넘어간다 — root 없는 Android의 한계 (Phase 2 04)
- LAN 전용 앱은 manifest에 `allow`(LAN 대역)를 적어야 터널 요청이 403이 된다 — 적지 않으면 'Cloudflare에 그 이름을 등록하지 않는다'로만 막힌다. 배포 계약 검사가 경고한다
- ingress token 모드(내 도메인)와 네트워크 복구 때의 재연결은 아직 기기에서 보지 못했다 (validation/15)
