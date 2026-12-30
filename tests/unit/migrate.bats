#!/usr/bin/env bats
# make migrate — 폰에서 폰으로. 두 서버가 함께 돌지 않고, 실패하면 옛 폰이 돌아온다 (#118)
# 가짜 ssh가 이름마다 다른 임시 디렉터리를 폰으로 쓴다. 설치 · nimwake-host · curl은 가짜다

setup() {
	t="$(mktemp -d)"
	export T="$t" LOG="$t/log" CUT="" HTTP_CODE=200 START_FAILS=""
	root="$(cd "$BATS_TEST_DIRNAME/../.." && pwd -P)"
	mkdir -p "$t/bin" "$t/repo" "$t/tmp"
	export TMPDIR="$t/tmp"
	cp -R "$root/scripts" "$t/repo/scripts"
	cat >"$t/bin/ssh" <<'E'
#!/bin/sh
while [ "$1" = -o ]; do shift 2; done
export PHONE_NAME="$1" HOME="$T/$1/home" PREFIX="$T/$1/usr"
[ -d "$HOME" ] && [ ! -e "$T/$1/off" ] || exit 255
shift
if [ "$1" = sh ]; then shift; exec sh "$@"; fi
# CUT=home | host: 그 묶음을 보내다 끊긴다
case "$CUT:$*" in
home:*'cd "$r" || exit 3'*'tar -cf - "$@"'* | host:*'cd "$h" || exit 3'*'tar -cf - "$@"'*)
	sh -c "$*" | head -c 1500
	exit 255
	;;
esac
exec sh -c "$*"
E
	# 두 서버가 함께 RUNNING이면 남긴다
	cat >"$t/bin/nimwake-host" <<'E'
#!/bin/sh
run="$HOME/.nimwake-host/run"
mkdir -p "$run"
case "$1" in
start)
	[ ! -f "$HOME/.nimwake-host/retired" ] || { echo "retired" >&2; exit 1; }
	[ "$START_FAILS" != "$PHONE_NAME" ] || exit 1
	echo "RUNNING now" >"$run/state"
	;;
stop) echo "STOPPED now" >"$run/state" ;;
*) exit 0 ;;
esac
echo "$PHONE_NAME $1" >>"$LOG"
E
	cat >"$t/bin/pgrep" <<'E'
#!/bin/sh
grep -q RUNNING "$HOME/.nimwake-host/run/state"
E
	printf '#!/bin/sh\nprintf %%s "$HTTP_CODE"\n' >"$t/bin/curl"
	cat >"$t/repo/scripts/install.sh" <<'E'
#!/bin/sh
ssh "$NIMWAKE_DEVICE" 'mkdir -p "$HOME/.nimwake-host" "$HOME/.termux/boot" "$PREFIX/var/lib/proot-distro/containers/ubuntu/rootfs/home/nimwake/.nimwake/apps/echo"
[ -f "$HOME/.nimwake-host/host.conf" ] || echo "# default" >"$HOME/.nimwake-host/host.conf"
: >"$HOME/.termux/boot/10-nimwake"
nimwake-host start'
echo install >>"$LOG"
E
	chmod +x "$t"/bin/* "$t/repo/scripts/install.sh"
	PATH="$t/bin:$PATH"

	for p in old new; do
		mkdir -p "$t/$p/home" "$t/$p/usr/etc/ssh"
		echo "key $p" >"$t/$p/usr/etc/ssh/ssh_host_ed25519_key.pub"
	done
	o="$(phone old)"
	n="$(phone new)"
	mkdir -p "$o/apps/notes/releases/r1" "$o/.nimwake/apps/notes" "$o/data/notes" "$o/secrets/notes" \
		"$t/old/home/.nimwake-host/secrets" "$t/old/home/.nimwake-host/run" "$t/old/home/.termux/boot"
	head -c 200000 /dev/zero >"$o/data/notes/a.db"
	echo js >"$o/apps/notes/releases/r1/server.js"
	echo r1 >"$o/apps/notes/current"
	printf 'name = "notes"\nhost = "notes.local"\nworking_dir = "/home/nimwake/apps/notes/releases/r1"\n' >"$o/.nimwake/apps/notes/nimwake.toml"
	echo s3cret-value >"$o/secrets/notes/API_KEY"
	echo t0ken-value >"$t/old/home/.nimwake-host/secrets/cloudflare.token"
	echo "NIMWAKE_NAME=mine" >"$t/old/home/.nimwake-host/host.conf"
	echo "RUNNING now" >"$t/old/home/.nimwake-host/run/state"
	echo boot >"$t/old/home/.termux/boot/10-nimwake"
	echo mine >"$t/old/home/.termux/boot/30-mine"
	: >"$LOG"
	cp -R "$t/old" "$t/before"
}

teardown() { rm -rf "$t"; }

phone() { echo "$t/$1/usr/var/lib/proot-distro/containers/ubuntu/rootfs/home/nimwake"; }
state() { cut -d' ' -f1 "$t/$1/home/.nimwake-host/run/state"; }
migrate() { run "$t/repo/scripts/migrate.sh" "$1" old new; echo "$output"; cat "$LOG"; }

# 옛 폰이 전과 같다 — 상태 · 부팅 스크립트 · 내용. 새 폰에는 사본도 비밀도 없다
back_to_old() {
	[ "$status" -ne 0 ]
	[ "$(state old)" = RUNNING ]
	[ "$(state new)" != RUNNING ]
	rmdir "$t/old/home/.nimwake-host/boot-disabled"
	diff -r "$t/before" "$t/old"
	run grep -rl -e s3cret-value -e t0ken-value "$t/new"
	[ -z "$output" ]
	[ ! -e "$n/data" ]
	[ ! -e "$n/apps/notes" ]
	[ ! -e "$t/new/home/.nimwake-host/retired" ]
}

@test "migrate moves apps, data, secrets and host.conf, and the old phone stays stopped" {
	migrate run
	[ "$status" -eq 0 ]
	diff -r "$o/data" "$n/data"
	diff -r "$o/secrets" "$n/secrets"
	diff -r "$o/apps" "$n/apps"
	diff "$o/.nimwake/apps/notes/nimwake.toml" "$n/.nimwake/apps/notes/nimwake.toml"
	grep -q mine "$t/new/home/.nimwake-host/host.conf"
	diff -r "$t/old/home/.nimwake-host/secrets" "$t/new/home/.nimwake-host/secrets"
	[ "$(state new)" = RUNNING ]
	[ -f "$t/new/home/.termux/boot/10-nimwake" ]
	[ ! -e "$t/new/home/.nimwake-host/migrating" ]
	[ ! -e "$t/new/home/.nimwake-host/incoming" ]
	# 옛 폰: 멈췄고, 부팅해도 뜨지 않고, 내용은 그대로
	[ "$(state old)" = STOPPED ]
	grep -q "moved to new" "$t/old/home/.nimwake-host/retired"
	[ ! -e "$t/old/home/.termux/boot/10-nimwake" ]
	[ -f "$o/data/notes/a.db" ]
	# 새 폰이 옮긴 서버로 뜬 것은 옛 폰이 멈춘 뒤다
	[ "$(tr '\n' ',' <"$LOG")" = "new stop,new start,install,old stop,new stop,new start," ]
	[[ "$output" == *"30-mine"* ]]
}

@test "secret values never reach this machine's disk or the output" {
	migrate run
	[ "$status" -eq 0 ]
	[[ "$output" != *"-value"* ]]
	[ -z "$(ls -A "$TMPDIR")" ]
}

@test "a cut connection while copying brings the old phone back" {
	export CUT=home
	migrate run
	[[ "$output" == *"cut off"* ]]
	back_to_old
}

@test "a cut connection while copying the host secrets brings the old phone back" {
	export CUT=host
	migrate run
	[[ "$output" == *"cut off"* ]]
	back_to_old
}

@test "a server that does not start on the new phone brings the old phone back" {
	# 설치 때는 뜨고, 옮긴 뒤에는 뜨지 않는다
	sed 's/^nimwake-host start/START_FAILS= nimwake-host start/' "$t/repo/scripts/install.sh" >"$t/i" && cat "$t/i" >"$t/repo/scripts/install.sh"
	export START_FAILS=new
	migrate run
	[[ "$output" == *"did not start on new"* ]]
	back_to_old
}

@test "an app that does not start brings the old phone back, unless NO_VERIFY=1" {
	export HTTP_CODE=502
	migrate run
	[[ "$output" == *"[FAIL]  notes"* ]]
	back_to_old
	NO_VERIFY=1 migrate run
	[ "$status" -eq 0 ]
	[ "$(state new)" = RUNNING ]
	[ "$(state old)" = STOPPED ]
}

@test "a new phone that vanishes while its server may run leaves the old one stopped" {
	printf '#!/bin/sh\n: >"$T/new/off"\nprintf 502\n' >"$t/bin/curl"
	migrate run
	[ "$status" -ne 0 ]
	[ "$(state old)" = STOPPED ]
	[[ "$output" == *"make migrate-undo FROM=old TO=new FORCE=1"* ]]
}

@test "a phone in use is refused before anything stops, and FORCE=1 sets aside what was there" {
	mkdir -p "$n/data/notes" "$t/new/home/.nimwake-host"
	echo newer >"$n/data/notes/a.db"
	echo "NIMWAKE_NAME=other" >"$t/new/home/.nimwake-host/host.conf"
	migrate run
	[ "$status" -ne 0 ]
	[[ "$output" == *"already in use"* ]]
	[ ! -s "$LOG" ]
	FORCE=1 migrate run
	[ "$status" -eq 0 ]
	diff -r "$o/data" "$n/data"
	[ "$(cat "$n"/replaced-*/data/notes/a.db)" = newer ]
	grep -q other "$t"/new/home/.nimwake-host/host.conf.replaced-*
}

@test "two names for one phone are refused" {
	cp "$t/old/usr/etc/ssh/ssh_host_ed25519_key.pub" "$t/new/usr/etc/ssh/"
	migrate run
	[ "$status" -ne 0 ]
	[[ "$output" == *"the same phone"* ]]
	[ ! -s "$LOG" ]
}

@test "undo stops the new phone first, and needs FORCE=1 when it does not answer" {
	migrate run
	: >"$LOG"
	migrate undo
	[ "$status" -eq 0 ]
	[ "$(tr '\n' ',' <"$LOG")" = "new stop,old start," ]
	[ -f "$t/new/home/.nimwake-host/retired" ]
	[ -f "$t/old/home/.termux/boot/10-nimwake" ]
	[ ! -e "$t/old/home/.nimwake-host/retired" ]

	: >"$t/new/off"
	: >"$LOG"
	migrate undo
	[ "$status" -ne 0 ]
	[ ! -s "$LOG" ]
	FORCE=1 migrate undo
	[ "$status" -eq 0 ]
	[ "$(state old)" = RUNNING ]
}
