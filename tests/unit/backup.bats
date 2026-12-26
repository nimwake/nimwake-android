#!/usr/bin/env bats
# make backup — 받다 끊겨도 이전 백업을 잃지 않는다 (#117)
# 가짜 ssh가 기기 쪽 명령을 이 머신의 임시 디렉터리에서 그대로 돌린다

setup() {
	t="$(mktemp -d)"
	export PHONE="$t/phone" NIMWAKE_BACKUP_DIR="$t/backup" CUT=""
	root="$BATS_TEST_DIRNAME/../.."
	data="$PHONE/usr/var/lib/proot-distro/containers/ubuntu/rootfs/home/nimwake/data"
	mkdir -p "$t/bin" "$PHONE/home/.nimwake-host/lib" "$data/notes"
	echo "NIMWAKE_X=old" >"$PHONE/home/.nimwake-host/host.conf"
	head -c 300000 /dev/zero >"$data/notes/a.db"
	echo keep >"$data/notes/b.txt"
	# CUT=conf | data: 그 전송이 중간에 끊긴다 (일부만 오고 ssh는 255)
	cat >"$t/bin/ssh" <<'EOF'
#!/bin/sh
case "$2" in
*soak.csv*) what=conf ;;
*"ls -A"*) what=data ;;
*) what=other ;;
esac
if [ "$what" = "$CUT" ]; then
	HOME="$PHONE/home" PREFIX="$PHONE/usr" sh -c "$2" | head -c 2000
	exit 255
fi
HOME="$PHONE/home" PREFIX="$PHONE/usr" exec sh -c "$2"
EOF
	chmod +x "$t/bin/ssh"
	PATH="$t/bin:$PATH"
}

teardown() { rm -rf "$t"; }

backup() { run "$root/scripts/backup.sh"; echo "$output"; }

@test "backup copies host.conf and app data, and drops files deleted on the phone" {
	backup
	[ "$status" -eq 0 ]
	diff -r "$data" "$NIMWAKE_BACKUP_DIR/app-data"
	grep -q '=old' "$NIMWAKE_BACKUP_DIR/.nimwake-host/host.conf"
	rm "$data/notes/b.txt"
	backup
	[ "$status" -eq 0 ]
	diff -r "$data" "$NIMWAKE_BACKUP_DIR/app-data"
	[ ! -e "$NIMWAKE_BACKUP_DIR/incoming" ]
	[ ! -e "$NIMWAKE_BACKUP_DIR/app-data.old" ]
}

@test "a lost connection fails and leaves the previous backup as it was" {
	backup
	echo then >"$NIMWAKE_BACKUP_DIR/backed-up-at"
	cp -R "$NIMWAKE_BACKUP_DIR" "$t/before"
	echo "NIMWAKE_X=new" >"$PHONE/home/.nimwake-host/host.conf"
	echo changed >"$data/notes/b.txt"
	for CUT in conf data; do
		backup
		[ "$status" -ne 0 ]
		[[ "$output" == *"previous backup is unchanged (then)"* ]]
		diff -r "$t/before" "$NIMWAKE_BACKUP_DIR"
	done
}

@test "a phone without app data is not an error, and does not erase the copy we have" {
	mv "$data" "$t/data"
	backup
	[ "$status" -eq 0 ]
	[[ "$output" == *"app data: 0 app(s)"* ]]
	mv "$t/data" "$data"
	backup
	cp -R "$data" "$t/kept"
	rm -rf "$data"
	backup
	[ "$status" -eq 0 ]
	[[ "$output" == *"the phone has no app data"* ]]
	diff -r "$t/kept" "$NIMWAKE_BACKUP_DIR/app-data"
	mkdir -p "$data" # 빈 디렉터리도 같다
	backup
	[ "$status" -eq 0 ]
	diff -r "$t/kept" "$NIMWAKE_BACKUP_DIR/app-data"
}

@test "a swap interrupted last time is put back" {
	backup
	mv "$NIMWAKE_BACKUP_DIR/app-data" "$NIMWAKE_BACKUP_DIR/app-data.old"
	CUT=data
	backup
	[ "$status" -ne 0 ]
	diff -r "$data" "$NIMWAKE_BACKUP_DIR/app-data"
}

@test "an app that was awake is named" {
	command -v python3 >/dev/null || skip "python3 makes the test socket"
	cd "$t" # 소켓 경로는 짧아야 한다
	python3 -c 'import socket; socket.socket(socket.AF_UNIX).bind("s")'
	printf '#!/bin/sh\necho %s\n' "'{\"apps\":[{\"name\":\"notes\",\"state\":\"RUNNING\"},{\"name\":\"idle\",\"state\":\"SLEEPING\"}]}'" >"$t/cli"
	chmod +x "$t/cli"
	echo "NIMWAKE_SOCKET=$t/s NIMWAKE_CORE_CLI=$t/cli" >"$PHONE/home/.nimwake-host/lib/config.sh"
	mkdir "$data/idle"
	backup
	[ "$status" -eq 0 ]
	[[ "$output" == *"notes was awake"* ]]
	[[ "$output" != *"idle was awake"* ]]
}
