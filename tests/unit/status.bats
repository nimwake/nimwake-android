#!/usr/bin/env bats
# host/lib/status.sh — nimwake-host status --json과 앱에게 넘기는 host.json · history.jsonl (#120)

setup() {
	root="$(cd "$BATS_TEST_DIRNAME/../.." && pwd -P)"
	export NIMWAKE_HOST_HOME="$BATS_TEST_TMPDIR/host" NIMWAKE_HOST_LIB="$root/host/lib"
	export NIMWAKE_STORAGE_PATH="$BATS_TEST_TMPDIR" NIMWAKE_MIN_FREE_MB=1 NIMWAKE_NOTIFY=""
	export NIMWAKE_MEMINFO="$BATS_TEST_TMPDIR/meminfo" NIMWAKE_BOOTED_AT="2026-01-01 00:00:00" TZ=Asia/Seoul
	for l in config policy supervisor logs network alert battery status; do . "$root/host/lib/$l.sh"; done
	run_dir="$NIMWAKE_HOST_HOME/run"
	core="$run_dir/core"
	mkdir -p "$core"
}

# get JSON식 — 표준 입력의 JSON을 끝까지 해석한다. 올바르지 않으면 실패
get() { python3 -c "import json,sys; d=json.load(sys.stdin); print(json.dumps($1))"; }

full_state() {
	echo "RUNNING 2026-01-01 00:03:00 nimwaked pid 1, ready after 1s" >"$run_dir/state"
	echo "2026-01-01 00:03:00 reboot — last seen in state RUNNING" >"$run_dir/last-unclean"
	echo "ONLINE 2026-01-01 00:03:00 wlan0 192.168.0.25" >"$run_dir/network"
	echo "ok 98 PLUGGED_AC FULL 26.4 2026-01-01 00:10:00" >"$run_dir/battery"
	printf 'MemTotal:        5452048 kB\nMemFree:  1 kB\nMemAvailable:    2687152 kB\n' >"$NIMWAKE_MEMINFO"
	echo v0.7.0 >"$NIMWAKE_HOST_HOME/VERSION"
}

@test "status --json reports what the phone knows, times in UTC" {
	full_state
	out="$("$root/host/bin/nimwake-host" status --json)"
	echo "$out"
	[ "$(echo "$out" | get 'd["contract"]')" = 1 ]
	[ "$(echo "$out" | get 'd["host_version"]')" = '"0.7.0"' ]
	[ "$(echo "$out" | get 'd["booted_at"]')" = '"2025-12-31T15:00:00Z"' ]
	# supervisor가 없는데 상태 파일만 RUNNING으로 남은 경우
	[ "$(echo "$out" | get 'd["supervisor"]')" = '{"running": false, "state": "RUNNING", "since": "2025-12-31T15:03:00Z"}' ]
	[ "$(echo "$out" | get 'd["last_unclean"]')" = '{"at": "2025-12-31T15:03:00Z", "cause": "reboot"}' ]
	[ "$(echo "$out" | get 'd["battery"]')" = '{"level": "ok", "percent": 98, "plugged": "PLUGGED_AC", "status": "FULL", "temperature_c": 26.4, "checked_at": "2025-12-31T15:10:00Z"}' ]
	[ "$(echo "$out" | get 'd["memory"]')" = '{"available_mb": 2624, "total_mb": 5324}' ]
	[ "$(echo "$out" | get 'd["network"]')" = '{"state": "ONLINE", "since": "2025-12-31T15:03:00Z"}' ]
	[ "$(echo "$out" | get 'd["storage"]["level"]')" = '"ok"' ]
	# 앱이 읽는다 — 주소는 넣지 않는다
	[[ "$out" != *192.168* ]]
}

@test "what cannot be read is null, and the JSON is still whole" {
	export NIMWAKE_BOOTED_AT="garbage"
	storage_free_mb() { :; }
	echo 'unknown NA NA NA NA 2026-01-01 00:10:00' >"$run_dir/battery"
	out="$(host_status_json)"
	echo "$out"
	[ "$(echo "$out" | get 'd["battery"]["percent"]')" = null ]
	[ "$(echo "$out" | get '[d["booted_at"], d["host_version"], d["supervisor"]["state"], d["memory"]["total_mb"], d["storage"]["free_mb"], d["network"]["state"], d["last_unclean"]["at"]]')" = "[null, null, null, null, null, null, null]" ]
	# 이상한 값이 파일에 있어도 JSON을 깨지 않는다
	echo '"x 1-2 a"b {} 1.2.3 ? ?' >"$run_dir/battery"
	[ "$(host_status_json | get 'd["battery"]')" = '{"level": null, "percent": null, "plugged": null, "status": null, "temperature_c": null, "checked_at": null}' ]
}

@test "history gets one line at a time and drops lines past the retention" {
	full_state
	now="$(date +%s)"
	printf '{"at":"%s","battery_percent":1}\n' "$(epoch_to_utc $((now - 8 * 86400)))" "$(epoch_to_utc $((now - 6 * 86400)))" >"$run_dir/history.jsonl"
	record_history
	cat "$core/history.jsonl"
	[ "$(wc -l <"$core/history.jsonl" | tr -d ' ')" -eq 2 ]
	[ "$(tail -n 1 "$core/history.jsonl" | get '[d["battery_percent"], d["temperature_c"], d["memory_available_mb"]]')" = "[98, 26.4, 2624]" ]
	NIMWAKE_HISTORY_DAYS=0
	record_history
	[ ! -e "$core/history.jsonl" ]
	publish_status
	[ -f "$core/host.json" ]
}

# 앱은 run/core에 무엇이든 둘 수 있다 (같은 uid, 위협 T1)
@test "a symlink an app left in place of the files is replaced, never followed" {
	full_state
	publish() { if [ "$name" = host.json ]; then publish_status; else record_history; fi; }
	mkdir "$BATS_TEST_TMPDIR/ssh"
	echo secret >"$BATS_TEST_TMPDIR/ssh/authorized_keys"
	for name in host.json history.jsonl; do
		# 파일로
		ln -sf "$BATS_TEST_TMPDIR/ssh/authorized_keys" "$core/$name"
		publish
		[ ! -L "$core/$name" ]
		# 디렉터리로 — mv가 그 안에 넣지 않는다
		rm "$core/$name"
		ln -s "$BATS_TEST_TMPDIR/ssh" "$core/$name"
		publish
		[ ! -L "$core/$name" ]
		[ -f "$core/$name" ]
		# 진짜 디렉터리
		rm "$core/$name"
		mkdir -p "$core/$name/x"
		publish
		[ -f "$core/$name" ]
	done
	[ "$(cat "$BATS_TEST_TMPDIR/ssh/authorized_keys")" = secret ]
	[ "$(ls -A "$BATS_TEST_TMPDIR/ssh")" = authorized_keys ]
	# 디렉터리 자체가 symlink로 바뀐 경우
	rm -rf "$core"
	ln -s "$BATS_TEST_TMPDIR/ssh" "$core"
	publish_status
	record_history
	[ "$(ls -A "$BATS_TEST_TMPDIR/ssh")" = authorized_keys ]
	[ -z "$(find "$run_dir" -name '.publish.*')" ]
}

@test "nothing is published when the control socket is off" {
	NIMWAKE_CONTROL_SOCKET=0
	publish_status
	[ -z "$(ls -A "$core")" ]
}
