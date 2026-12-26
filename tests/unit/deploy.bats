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
if [ "$(wc -l <"$FAKE/states")" -gt 1 ]; then
	tail -n +2 "$FAKE/states" >"$FAKE/states.next"
	mv "$FAKE/states.next" "$FAKE/states"
fi
pid=null
[ "$s" != RUNNING ] || pid=4242
echo "{\"contract\":1,\"apps\":[{\"name\":\"blog\",\"host\":\"blog.local\",\"state\":\"$s\",\"active\":0,\"pending\":0,\"pid\":$pid}]}"
EOF
	cat >"$t/bin/fake-daemon" <<'EOF'
#!/bin/sh
trap 'echo "INFO nimwaked: reloaded: +0 -0 ~1 =0" >>"$1"' HUP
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

# Core는 시작할 때 일정이 없으면 스케줄러를 띄우지 않는다 (nimwake#124)
add_schedule() {
	printf '\n[schedule]\nwake = "0 18 * * *"\n' >>"$app/nimwake.toml"
}

@test "the first schedule on a running daemon needs a restart, and the deploy keeps saying so until then" {
	add_schedule
	deploy_with 403 0 SLEEPING
	[ "$status" -eq 0 ]
	[[ "$output" == *"NOT be woken on its schedule"* ]]
	[ "$(cat "$host_dir/run/no-scheduler")" = "$(cat "$t/daemon.pid")" ]
	# 이제 manifest에 일정이 있지만 daemon은 그대로다
	sleep 1.1
	deploy_with 403 0 SLEEPING
	[ "$status" -eq 0 ]
	[[ "$output" == *"NOT be woken on its schedule"* ]]
	# 재시작하면 pid가 바뀐다
	echo 1 >"$host_dir/run/no-scheduler"
	sleep 1.1
	deploy_with 403 0 SLEEPING
	[ "$status" -eq 0 ]
	[[ "$output" != *"NOT be woken"* ]]
}

@test "no schedule warning when another app was scheduled already, or the app has none" {
	deploy_with 403 0 SLEEPING
	[[ "$output" != *"NOT be woken"* ]]
	mkdir -p "$rootfs/home/nimwake/.nimwake/apps/other"
	printf '[schedule]\nwake = "* * * * *"\n' >"$rootfs/home/nimwake/.nimwake/apps/other/nimwake.toml"
	add_schedule
	sleep 1.1
	deploy_with 403 0 SLEEPING
	[ "$status" -eq 0 ]
	[[ "$output" != *"NOT be woken"* ]]
	[ ! -e "$host_dir/run/no-scheduler" ]
}
