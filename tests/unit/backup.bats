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
	# CUT=conf | data | apps: 그 전송이 중간에 끊긴다 (일부만 오고 ssh는 255)
	cat >"$t/bin/ssh" <<'EOF'
#!/bin/sh
while [ "$1" = -o ]; do shift 2; done
if [ "$2" = sh ]; then shift 2; HOME="$PHONE/home" PREFIX="$PHONE/usr" exec sh "$@"; fi
case "$2" in
*soak.csv*) what=conf ;;
*"ls -A"*) what=data ;;
*'tar -cf - "$@"'*) what=apps ;;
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

# 배포된 앱 notes(release r1 · r2, 오래된 r0) · 비밀 하나 · 예시 앱 echo(current가 없다)
deployed_app() {
	home="$PHONE/usr/var/lib/proot-distro/containers/ubuntu/rootfs/home/nimwake"
	mkdir -p "$home/apps/notes/releases/r0" "$home/apps/notes/releases/r1" "$home/apps/notes/releases/r2" \
		"$home/.nimwake/apps/notes" "$home/.nimwake/apps/echo" "$home/secrets/notes" "$PHONE/home/.nimwake-host/secrets"
	for r in r0 r1 r2; do echo "$r" >"$home/apps/notes/releases/$r/server.js"; done
	echo r2 >"$home/apps/notes/current"
	echo r1 >"$home/apps/notes/previous"
	echo tailnet >"$home/apps/notes/exposure"
	printf 'name = "notes"\nhost = "notes.local"\nworking_dir = "/home/nimwake/apps/notes/releases/r2"\n' >"$home/.nimwake/apps/notes/nimwake.toml"
	echo 'name = "echo"' >"$home/.nimwake/apps/echo/nimwake.toml"
	echo s3cret-value >"$home/secrets/notes/API_KEY"
	echo t0ken-value >"$PHONE/home/.nimwake-host/secrets/cloudflare.token"
}

# 새 폰: 설치는 가짜(install.sh 대신 서버가 뜬 상태만), nimwake-host · curl도 가짜
new_phone() {
	export PHONE="$t/phone2" SERVER="$t/server.log"
	home="$PHONE/usr/var/lib/proot-distro/containers/ubuntu/rootfs/home/nimwake"
	mkdir -p "$home/.nimwake/apps/echo" "$PHONE/home"
	mkdir -p "$t/repo"
	cp -R "$root/scripts" "$t/repo/scripts"
	cat >"$t/repo/scripts/install.sh" <<'EOF'
#!/bin/sh
echo "install ran"
mkdir -p "$PHONE/home/.nimwake-host/run"
"$(dirname "$0")/backup.sh" restore
echo "RUNNING now" >"$PHONE/home/.nimwake-host/run/state"
exit 1
EOF
	cat >"$t/bin/nimwake-host" <<'EOF'
#!/bin/sh
echo "$1 apps=$(ls "$PREFIX/var/lib/proot-distro/containers/ubuntu/rootfs/home/nimwake/.nimwake/apps" | tr '\n' ' ')" >>"$SERVER"
if [ "$1" = start ]; then echo "RUNNING now"; else echo "STOPPED now"; fi >"$HOME/.nimwake-host/run/state"
EOF
	printf '#!/bin/sh\nprintf %%s "${HTTP_CODE:-200}"\n' >"$t/bin/curl"
	chmod +x "$t/bin/nimwake-host" "$t/bin/curl" "$t/repo/scripts/install.sh"
}
restore_all() { run "$t/repo/scripts/backup.sh" restore-all; echo "$output"; }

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
	for CUT in conf data apps; do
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

@test "backup keeps deployed apps with their previous release, and only the names of secrets" {
	deployed_app
	backup
	[ "$status" -eq 0 ]
	[[ "$output" == *"apps: notes ("* ]]
	list="$(tar -tf "$NIMWAKE_BACKUP_DIR/apps.tar")"
	[[ "$list" == *"apps/notes/releases/r2/server.js"* ]]
	[[ "$list" == *"apps/notes/releases/r1/server.js"* ]]
	[[ "$list" != *"releases/r0"* ]]
	[[ "$list" != *"echo"* ]]
	grep -qx "app notes API_KEY" "$NIMWAKE_BACKUP_DIR/secret-names"
	grep -qx "host cloudflare.token" "$NIMWAKE_BACKUP_DIR/secret-names"
	! grep -rq -e s3cret-value -e t0ken-value "$NIMWAKE_BACKUP_DIR"
}

@test "restore-all puts host.conf, apps and data on a new phone and names the secrets to put back" {
	deployed_app
	echo "NIMWAKE_ALERT_URL=https://ntfy.sh/hidden-topic" >>"$PHONE/home/.nimwake-host/host.conf"
	backup
	old="$home"
	new_phone
	restore_all
	[ "$status" -eq 0 ]
	diff -r "$data" "$home/data"
	diff "$old/.nimwake/apps/notes/nimwake.toml" "$home/.nimwake/apps/notes/nimwake.toml"
	diff -r "$old/apps/notes/releases/r2" "$home/apps/notes/releases/r2"
	[ "$(cat "$home/apps/notes/previous")" = r1 ]
	[ -d "$home/.nimwake/apps/echo" ]
	[ -z "$(find "$home" -name '._*')" ]
	grep -q '=old' "$PHONE/home/.nimwake-host/host.conf"
	[ ! -e "$PHONE/home/.nimwake-host/incoming" ]
	# 앱을 놓는 동안 서버는 멈춰 있다
	[ "$(head -n 1 "$SERVER")" = "stop apps=echo " ]
	[ "$(tail -n 1 "$SERVER")" = "start apps=echo notes " ]
	[[ "$output" == *"[ok]    notes"* ]]
	[[ "$output" == *"make secret APP=notes KEY=API_KEY"* ]]
	[[ "$output" == *"make ingress-token INGRESS=cloudflare"* ]]
	[[ "$output" != *"hidden-topic"* ]]
	[[ "$output" != *"-value"* ]]
}

@test "restore-all reports an app that does not start" {
	deployed_app
	backup
	new_phone
	export HTTP_CODE=502
	restore_all
	[ "$status" -ne 0 ]
	[[ "$output" == *"[FAIL]  notes"* ]]
}

@test "restore-all refuses a phone in use, and FORCE=1 sets aside what was there" {
	deployed_app
	backup
	new_phone
	mkdir -p "$home/data/notes"
	echo newer >"$home/data/notes/b.txt"
	restore_all
	[ "$status" -ne 0 ]
	[[ "$output" == *"already in use (app data in /home/nimwake/data/notes)"* ]]
	[[ "$output" != *"install ran"* ]]
	[ "$(cat "$home/data/notes/b.txt")" = newer ]

	export FORCE=1
	restore_all
	[ "$status" -eq 0 ]
	diff -r "$data" "$home/data"
	[ "$(cat "$home"/replaced-*/data/notes/b.txt)" = newer ]
}
