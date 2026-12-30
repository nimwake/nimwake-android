#!/usr/bin/env bats
# scripts/restart.sh — 예약 작업이 돌고 있거나 곧 시작하면 알린다 (Core v0.1.8, nimwake#131). 가짜 폰에서 돈다.

setup() {
	root="$(cd "$BATS_TEST_DIRNAME/../.." && pwd -P)"
	t="$BATS_TEST_TMPDIR"
	export FAKE="$t" PHONE_HOME="$t/home" PHONE_PREFIX="$t/prefix"
	h="$PHONE_HOME/.nimwake-host"
	cli="$PHONE_PREFIX/var/lib/proot-distro/containers/ubuntu/rootfs/opt/nimwake/bin/nimwake"
	mkdir -p "$t/bin" "$h/run/core" "$(dirname "$cli")"
	(cd "$h/run/core" && python3 -c 'import socket; socket.socket(socket.AF_UNIX).bind("nimwake.sock")')
	echo RUNNING >"$h/run/state"
	printf '#!/bin/sh\nshift\nHOME="$PHONE_HOME" PREFIX="$PHONE_PREFIX" exec sh -c "$1 $2"\n' >"$t/bin/ssh"
	printf '#!/bin/sh\necho "$1" >>"$FAKE/host-calls"\n' >"$t/bin/nimwake-host"
	printf '#!/bin/sh\necho "$1" >>"$FAKE/sleeps"\n' >"$t/bin/sleep"
	printf '#!/bin/sh\ncat "$FAKE/status.json"\n' >"$cli"
	for c in proot-distro uptime; do printf '#!/bin/sh\n' >"$t/bin/$c"; done
	chmod +x "$t"/bin/* "$cli"
	export PATH="$t/bin:$PATH"
}

# status_json NEXT_AT RESULT — 일정이 없는 앱과 있는 앱
status_json() {
	printf '{"contract":1,"version":"0.1.8","apps":[{"name":"plain","state":"SLEEPING","error":null,"schedule":null},{"name":"nightly","state":"RUNNING","error":null,"schedule":{"next_at":"%s","last":{"due_at":"2026-01-01T00:00:00Z","started_at":"2026-01-01T00:00:00Z","result":%s,"status":null}}}],"last_reload":null}\n' "$1" "$2" >"$t/status.json"
}

restarted() {
	[ "$status" -eq 0 ]
	[ "$(grep -v status "$t/host-calls" | head -n 2 | tr '\n' ' ')" = "stop start " ]
}

@test "restart names the job that starts within a minute, and pauses" {
	status_json "$(date -u +%Y-%m-%dT%H:%M:%SZ)" '"ok"'
	run "$root/scripts/restart.sh"
	restarted
	[[ "$output" == *"nightly — next at"* ]]
	[[ "$output" != *"plain"* ]]
	grep -qx 5 "$t/sleeps"
}

@test "restart names the job that is running now — FORCE=1 does not pause" {
	status_json 2999-01-01T00:00:00Z null
	run env FORCE=1 "$root/scripts/restart.sh"
	restarted
	[[ "$output" == *"nightly — running now"* ]]
	[[ "$output" != *"next at"* ]]
	! grep -qx 5 "$t/sleeps"
}

@test "restart says nothing when no job is near, or when Core does not report schedules" {
	status_json 2999-01-01T00:00:00Z '"ok"'
	run "$root/scripts/restart.sh"
	restarted
	[[ "$output" != *"scheduled jobs"* ]]
	rm "$t/host-calls"
	echo '{"contract":1,"version":"0.1.7","apps":[{"name":"nightly","state":"RUNNING","error":null}]}' >"$t/status.json"
	run "$root/scripts/restart.sh"
	restarted
	[[ "$output" != *"scheduled jobs"* ]]
}
