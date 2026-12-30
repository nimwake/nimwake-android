#!/usr/bin/env bats
# scripts/apps.sh deploy의 확인 단계 — 새 release를 받아들일지 되돌릴지. 기기 없이 돈다.
# ssh는 가짜 폰(임시 HOME · PREFIX)에서 같은 스크립트를 돌리고, daemon은 SIGHUP에 재적재 줄만 남긴다.
# 앱의 상태는 states 파일에서 한 줄씩 읽는다 — 마지막 줄은 계속 남는다.

setup() {
	root="$(cd "$BATS_TEST_DIRNAME/../.." && pwd -P)"
	t="$BATS_TEST_TMPDIR"
	export FAKE="$t"
	export PHONE_HOME="$t/home" PHONE_PREFIX="$t/prefix"
	rootfs="$PHONE_PREFIX/var/lib/proot-distro/containers/ubuntu/rootfs"
	host_dir="$PHONE_HOME/.nimwake-host"
	manifest="$rootfs/home/nimwake/.nimwake/apps/blog/nimwake.toml"
	apps="$rootfs/home/nimwake/apps/blog"
	mkdir -p "$t/bin" "$host_dir/logs" "$host_dir/run/core" "$rootfs/opt/nimwake/bin" "$(dirname "$manifest")" "$apps/releases/old"
	: >"$host_dir/logs/nimwaked.log"
	echo old >"$apps/current"
	echo '# old manifest' >"$manifest"

	# app_state는 socket 파일이 있는지 본다. 경로가 길면 bind가 실패하므로 그 폴더에서 상대 경로로 만든다
	(cd "$host_dir/run/core" && python3 -c 'import socket; socket.socket(socket.AF_UNIX).bind("nimwake.sock")')

	cat >"$t/bin/ssh" <<'EOF'
#!/bin/sh
shift
HOME="$PHONE_HOME" PREFIX="$PHONE_PREFIX" exec sh -c "$1"
EOF
	cat >"$t/bin/pgrep" <<'EOF'
#!/bin/sh
cat "$FAKE/daemon.pid"
EOF
	# 확인 요청 — curl.out의 응답 코드와 curl.exit의 종료 코드
	cat >"$t/bin/curl" <<'EOF'
#!/bin/sh
touch "$FAKE/asked"
cat "$FAKE/curl.out"
exit "$(cat "$FAKE/curl.exit")"
EOF
	# 상태를 다시 읽기 전의 1초는 기다리지 않고 세기만 한다
	cat >"$t/bin/sleep" <<'EOF'
#!/bin/sh
[ "$1" = 1 ] || exec /bin/sleep "$1"
echo 1 >>"$FAKE/waits"
EOF
	cat >"$rootfs/opt/nimwake/bin/nimwake" <<'EOF'
#!/bin/sh
s="$(head -n 1 "$FAKE/states")"
# 확인 요청 뒤부터 센다 — 재적재 앞뒤로도 status를 묻는다
if [ -f "$FAKE/asked" ] && [ "$(wc -l <"$FAKE/states")" -gt 1 ]; then
	tail -n +2 "$FAKE/states" >"$FAKE/states.next"
	mv "$FAKE/states.next" "$FAKE/states"
fi
pid=null
[ "$s" != RUNNING ] || pid=4242
echo "{\"contract\":1,\"version\":\"$(cat "$FAKE/core-version" 2>/dev/null || echo 0.1.7)\",\"apps\":[{\"name\":\"blog\",\"host\":\"blog.local\",\"state\":\"$s\",\"active\":0,\"pending\":0,\"pid\":$pid,\"error\":null,\"schedule\":$(cat "$FAKE/schedule" 2>/dev/null || echo null)}]$(cat "$FAKE/last-reload" 2>/dev/null)}"
EOF
	cat >"$t/bin/fake-daemon" <<'EOF'
#!/bin/sh
# v0.1.8의 흉내 — last-reload가 있으면 거기에 결과를 쓴다. 로그에는 앱이 같은 문구를 찍어 둔다
hup() {
	if [ ! -f "$FAKE/last-reload" ]; then
		echo "INFO nimwaked: reloaded: +0 -0 ~1 =0" >>"$1"
		return
	fi
	n=$(($(cat "$FAKE/seq" 2>/dev/null || echo 0) + 1))
	echo "$n" >"$FAKE/seq"
	if [ "$n" = 1 ] && [ -f "$FAKE/reject" ]; then
		echo "INFO app=other reloaded: +9 -9" >>"$1"
		r='false,"error":"duplicate port 3102 used by \\"a\\" and `blog`"'
	else
		echo "INFO app=other keeping the current set" >>"$1"
		r='true,"error":null'
	fi
	printf ',"last_reload":{"seq":%s,"at":"2026-12-30T00:00:00Z","ok":%s}' "$n" "$r" >"$FAKE/last-reload.new"
	mv "$FAKE/last-reload.new" "$FAKE/last-reload"
}
trap 'hup "$1"' HUP
echo $$ >"$FAKE/daemon.pid"
while :; do /bin/sleep 0.1; done
EOF
	chmod +x "$t"/bin/* "$rootfs/opt/nimwake/bin/nimwake"
	export PATH="$t/bin:$PATH"

	"$t/bin/fake-daemon" "$host_dir/logs/nimwaked.log" >/dev/null 2>&1 3>&- &
	daemon=$!
	i=0
	while [ ! -s "$t/daemon.pid" ] && [ "$i" -lt 50 ]; do /bin/sleep 0.1; i=$((i + 1)); done

	app="$t/app"
	mkdir -p "$app/bundle"
	echo "console.log(1)" >"$app/bundle/server.js"
	cat >"$app/nimwake.toml" <<'EOF'
name = "blog"

[server]
host = "blog.local"
port = 3102
allow = ["192.168.0.0/16"]

[runtime]
command = ["/opt/node/bin/node", "server.js"]

[runtime.env]
PORT = "3102"
HOSTNAME = "127.0.0.1"

[lifecycle]
idle_timeout_seconds = 120
startup_timeout_seconds = 5
shutdown_timeout_seconds = 10
max_pending_requests = 256
EOF
}

teardown() {
	kill "$daemon" 2>/dev/null || true
	wait "$daemon" 2>/dev/null || true
}

# deploy_with 응답코드 curl종료코드 상태…
deploy_with() {
	printf '%s' "$1" >"$t/curl.out"
	echo "$2" >"$t/curl.exit"
	shift 2
	printf '%s\n' "$@" >"$t/states"
	: >"$t/waits"
	rm -f "$t/asked"
	run "$root/scripts/apps.sh" deploy "$app"
	echo "$output"
}

kept() {
	[ "$status" -eq 0 ]
	[ "$(cat "$apps/previous")" = old ]
	[ -d "$apps/releases/$(cat "$apps/current")" ]
	grep -q "releases/$(cat "$apps/current")" "$manifest"
}

rolled_back() {
	[ "$status" -eq 1 ]
	[[ "$output" == *"rolling back"* ]]
	[ "$(cat "$manifest")" = '# old manifest' ]
	[ "$(cat "$apps/current")" = old ]
	[ "$(ls "$apps/releases")" = old ]
}

@test "deploy keeps a release that answers" {
	deploy_with 200 0 RUNNING
	kept
	[[ "$output" == *"is up"* ]]
}

@test "deploy keeps a release it cannot wake from the phone (403, SLEEPING)" {
	deploy_with 403 0 SLEEPING
	kept
	[[ "$output" == *"cannot check from the phone"* ]]
	[ ! -s "$t/waits" ]
}

# #106 — 403은 allow의 판정이고, STARTING은 LAN의 다른 요청이 깨운 것이다
@test "deploy waits for an app that another request is waking (403, STARTING → RUNNING)" {
	deploy_with 403 0 STARTING STARTING RUNNING
	kept
	[[ "$output" == *"is up"* ]]
	[ "$(wc -l <"$t/waits")" -eq 2 ]
}

@test "deploy rolls back when the app another request woke fails (403, STARTING → FAILED)" {
	deploy_with 403 0 STARTING FAILED
	rolled_back
	[[ "$output" == *"Core reports FAILED"* ]]
}

@test "deploy keeps a release that already went back to sleep (403, STOPPING → SLEEPING)" {
	deploy_with 403 0 STOPPING SLEEPING
	kept
	[[ "$output" == *"cannot check from the phone"* ]]
}

@test "deploy gives up on an app that stays STARTING" {
	deploy_with 403 0 STARTING
	rolled_back
	[[ "$output" == *"still STARTING after 15s"* ]]
	[ "$(wc -l <"$t/waits")" -eq 15 ]
}

@test "deploy rolls back when the release fails to start (502, FAILED)" {
	deploy_with 502 0 FAILED
	rolled_back
}

# curl은 시간이 다 되면 28로 끝난다 — set -e가 되돌리기 전에 스크립트를 끝내면 안 된다
@test "deploy rolls back when nothing answers in time" {
	deploy_with 000 28 STARTING
	rolled_back
	[[ "$output" == *"no answer in 15s"* ]]
}

# 폰의 host.conf에 한 번 적은 값이 앱의 manifest에 들어간다 (#109)
@test "deploy adds the phone's base domain and tailnet range, and records them for doctor" {
	printf 'NIMWAKE_BASE_DOMAIN=home.example.com\nNIMWAKE_TAILNET_ALLOW="100.1.1.1/32 100.1.1.2/32"\n' >"$host_dir/host.conf"
	echo tailnet >"$app/exposure"
	deploy_with 403 0 SLEEPING
	kept
	grep -qx 'aliases = \["blog.home.example.com"\]' "$manifest"
	grep -qx 'allow = \["192.168.0.0/16", "100.1.1.1/32", "100.1.1.2/32"\]' "$manifest"
	[ "$(cat "$apps/host-settings")" = "home.example.com|100.1.1.1/32 100.1.1.2/32" ]
	[ "$(cat "$apps/exposure")" = tailnet ]
	[[ "$output" == *"exposure lan → tailnet"* ]]
	[[ "$output" != *"make restart"* ]]
	# 앱 저장소의 manifest는 그대로다
	! grep -q 'home.example.com\|100.1.1' "$app/nimwake.toml"
}

@test "deploy refuses a tailnet app before touching the phone when it has no tailnet range" {
	echo tailnet >"$app/exposure"
	deploy_with 200 0 RUNNING
	[ "$status" -eq 1 ]
	[[ "$output" == *"NIMWAKE_TAILNET_ALLOW"* ]]
	[ "$(cat "$manifest")" = '# old manifest' ]
	[ "$(ls "$apps/releases")" = old ]
}

# Core v0.1.6까지는 예약이 돌지 않거나 밀리거나 403이었다 (nimwake#124 · #125 · #126)
@test "a scheduled app on a Core before v0.1.7 gets a warning — by the running version, and only then" {
	deploy_with 403 0 SLEEPING
	[ "$status" -eq 0 ]
	[[ "$output" != *"before v0.1.7"* ]]
	printf '\n[schedule]\nwake = "0 18 * * *"\npath = "/cron/x"\n' >>"$app/nimwake.toml"
	for v in 0.1.6 0.1.7 0.1.10 0.2.0; do
		echo "$v" >"$t/core-version"
		sleep 1.1
		deploy_with 403 0 SLEEPING
		[ "$status" -eq 0 ]
		if [ "$v" = 0.1.6 ]; then
			[[ "$output" == *"runs Core 0.1.6"*"before v0.1.7"* ]]
		else
			[[ "$output" != *"before v0.1.7"* ]]
		fi
	done
}

# Core v0.1.8은 재적재 결과를 status로 준다 (nimwake#130) — 로그에는 앱의 출력도 섞인다
@test "deploy trusts last_reload over what an app printed in the log" {
	printf ',"last_reload":null' >"$t/last-reload"
	deploy_with 200 0 RUNNING
	kept
	[[ "$output" == *"core: reloaded"* ]]
}

@test "deploy restores the manifest when last_reload says the reload was rejected, and shows why" {
	printf ',"last_reload":null' >"$t/last-reload"
	: >"$t/reject"
	deploy_with 200 0 RUNNING
	[ "$status" -eq 1 ]
	[[ "$output" == *'core: rejected — duplicate port 3102 used by "a" and `blog`'* ]]
	[ "$(cat "$manifest")" = '# old manifest' ]
	[ "$(ls "$apps/releases")" = old ]
	[ "$(cat "$t/seq")" -eq 2 ]
}

@test "deploy warns when it stops a scheduled job that is still running" {
	printf ',"last_reload":null' >"$t/last-reload"
	echo '{"next_at":"2026-12-30T18:00:00Z","last":{"due_at":"2026-12-29T18:00:00Z","started_at":"2026-12-29T18:00:00Z","result":null,"status":null}}' >"$t/schedule"
	deploy_with 200 0 RUNNING
	kept
	[[ "$output" == *"scheduled job of blog is running"* ]]
	sed -i.bak 's/"result":null/"result":"ok"/' "$t/schedule"
	/bin/sleep 1.1
	deploy_with 200 0 RUNNING
	[ "$status" -eq 0 ]
	[[ "$output" != *"is running"* ]]
}

# macOS: 확장 속성이 붙은 파일은 tar가 ._짝을 함께 묶고, exFAT 디스크에는 ._파일이 실제로 있다
@test "deploy leaves macOS ._ files behind" {
	mkdir "$app/bundle/site"
	echo hi >"$app/bundle/site/index.html"
	echo junk >"$app/bundle/site/._index.html"
	if command -v xattr >/dev/null; then xattr -w user.test 1 "$app/bundle/server.js" "$app/bundle/site/index.html"; fi
	# 보내는 tar를 따로 남긴다 — macOS의 tar는 풀 때도 목록에서도 ._를 숨겨, 폰(GNU tar)에서 생길 것이 보이지 않는다
	real="$(command -v tar)"
	printf '#!/bin/sh\ncase "$*" in *"-cf -"*) "%s" "$@" | tee "%s/sent.$$" ;; *) exec "%s" "$@" ;; esac\n' "$real" "$t" "$real" >"$t/bin/tar"
	chmod +x "$t/bin/tar"
	deploy_with 200 0 RUNNING
	kept
	[ -f "$apps/releases/$(cat "$apps/current")/site/index.html" ]
	names="$(python3 -c 'import sys, tarfile
for f in sys.argv[1:]: print(*tarfile.open(f).getnames(), sep="\n")' "$t"/sent.*)"
	[[ "$names" == *"bundle/site/index.html"* ]]
	[[ "$names" != *"._"* ]]
}

# make deploy: dist/는 git에 없어 core.lock보다 옛것일 수 있다
@test "make deploy refuses a Core that is not the one core.lock pins, before touching the phone" {
	repo="$t/repo"
	mkdir -p "$repo/dist/aarch64"
	cp -R "$root/scripts" "$repo/"
	printf 'tag=v0.1.7\nrev=new\n' >"$repo/core.lock"
	printf 'ref=v0.1.6\ncommit=old\n' >"$repo/dist/aarch64/BUILD_INFO"
	: >"$repo/dist/aarch64/nimwaked"
	chmod +x "$repo/dist/aarch64/nimwaked"
	printf '#!/bin/sh\necho called >>"%s/ssh-calls"\nexit 1\n' "$t" >"$t/bin/ssh"
	run env FORCE=1 "$repo/scripts/deploy.sh"
	[ "$status" -eq 1 ]
	[[ "$output" == *"v0.1.6 (old)"*"v0.1.7 (new)"*"make fetch-core"* ]]
	[ ! -e "$t/ssh-calls" ]
	printf 'ref=v0.1.7\ncommit=new\n' >"$repo/dist/aarch64/BUILD_INFO"
	run env FORCE=1 "$repo/scripts/deploy.sh"
	[ -e "$t/ssh-calls" ]
}
