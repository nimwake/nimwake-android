#!/bin/sh
# shellcheck disable=SC2016 # 작은따옴표 안 $는 모두 기기에서 푼다
# 운영 중인 서버를 다른 폰으로 옮긴다 — 두 폰이 모두 살아 있을 때. 옛 폰이 없으면 make restore-all. (#118)
#
#   migrate.sh run FROM TO    TO를 설치 → FROM을 멈춤 → 앱 · 데이터 · 비밀 · host.conf를 옮김 → 해시 비교 → TO를 띄워 검사
#   migrate.sh undo FROM TO   TO를 멈추고 FROM을 다시 띄운다. TO에서 새로 쓴 데이터는 돌아오지 않는다 (TO에 남는다)
#
# FROM · TO는 ~/.ssh/config의 이름이다.
#   - 비밀 값은 이 머신의 디스크에 쓰지 않는다 — FROM의 ssh에서 TO의 ssh로 파이프로만 지나간다
#   - 두 서버가 함께 돌지 않는다 — FROM이 멈춘 것을 확인한 뒤에 옮긴다. FROM은 재부팅해도 다시 뜨지 않는다 (nimwake-host start가 거부)
#   - FROM의 내용은 지우지 않는다. 중간에 실패하면 FROM을 다시 띄운다
#   FORCE=1      앱이나 데이터가 이미 있는 TO(있던 것은 옆으로 옮겨 둔다) · soak 중인 폰이어도
#                undo: TO에 닿지 않아도 FROM을 띄운다 — TO가 꺼져 있다는 것을 직접 확인했을 때만
#   NO_VERIFY=1  TO에서 뜨지 않는 앱이 있어도 되돌리지 않는다 (옛 폰에서도 뜨지 않던 앱)
set -eu

root="$(cd "$(dirname "$0")/.." && pwd -P)"
# shellcheck source=scripts/transfer.sh
. "$root/scripts/transfer.sh"

usage() {
	echo "usage: make migrate FROM=<ssh name> TO=<ssh name> · make migrate-undo FROM=<ssh name> TO=<ssh name>" >&2
	exit 2
}

fail() {
	echo "migrate: $*" >&2
	exit 1
}

on() {
	_device="$1"
	shift
	ssh "$_device" "$on_phone_env$*" </dev/null
}

reachable() {
	ssh -o BatchMode=yes -o ConnectTimeout=10 "$1" true </dev/null 2>/dev/null
}

# 이 폰이 어느 폰인가 — 이름 둘이 같은 폰을 가리키면 자기 자신을 덮는다
identity() {
	on "$1" 'cat "$PREFIX/etc/ssh/ssh_host_ed25519_key.pub"'
}

retire() {
	printf '%s\n' "$2" | ssh "$1" "$on_phone_env$on_phone_retire"
}

# FROM에서 옮길 것을 "$@"에 — 배포된 앱과 모든 앱의 데이터 · 비밀
from_home='cd "$r" || exit 3
'"$on_phone_app_files"'for d in data secrets; do if [ -d "$d" ]; then set -- "$@" "$d"; fi; done
'
from_host='cd "$h" || exit 3
set --
for d in host.conf secrets; do if [ -e "$d" ]; then set -- "$@" "$d"; fi; done
'
# 빈 목록이면 빈 tar
send='if [ "$#" -gt 0 ]; then tar -cf - "$@"; else tar -cf - -T /dev/null; fi'
hash='if [ "$#" -gt 0 ]; then find "$@" -type f -exec sha256sum {} +; fi | LC_ALL=C sort -k 2 | sha256sum'

# relay FROM쪽명령 TO쪽명령 — sh의 파이프는 왼쪽의 실패를 버리므로 표시를 남긴다 (#117과 같은 이유)
relay() {
	rm -f "$tmp/cut"
	{ on "$from" "$1" || : >"$tmp/cut"; } | ssh "$to" "$on_phone_env$2" && [ ! -e "$tmp/cut" ]
}

# 실패 · Ctrl-C. old_stopped: FROM을 멈추기 시작했다 · to_started: TO를 띄웠을 수 있다
on_exit() {
	code=$?
	trap - EXIT
	trap '' INT TERM
	rm -rf "$tmp"
	if [ "$old_stopped" = 1 ]; then
		echo "migrate: did not finish — going back to $from" >&2
		# TO의 것은 모두 이번에 놓은 사본이다 (있던 것은 시작할 때 옆으로 옮겼다). 비밀이 남지 않게 지운다
		if on "$to" "$to_clear"; then
			to_started=0
		elif [ "$to_started" = 1 ]; then
			echo "migrate: $to does not answer and its server may be running — $from stays stopped so that two servers do not run. Turn $to off, then: make migrate-undo FROM=$from TO=$to FORCE=1" >&2
			exit 1
		else
			echo "migrate: could not clean up $to — copies of the apps and secrets may be left in ~/.nimwake-host/incoming there" >&2
		fi
		if ! on "$from" "$on_phone_unretire"; then
			echo "migrate: $from does not answer. When it does: make migrate-undo FROM=$from TO=$to" >&2
		elif [ "$was_running" = 1 ]; then
			if on "$from" "$on_phone_start"; then
				echo "migrate: $from is serving again, as before" >&2
			else
				echo "migrate: $from did not come back — look at it: make doctor NIMWAKE_DEVICE=$from" >&2
			fi
		fi
	fi
	exit "$code"
}

# TO에 있던 것을 지우지 않고 옆으로. 설치가 옛 앱이나 옛 토큰으로 서버를 띄우지 않게 설치보다 먼저 한다
to_set_aside='set -eu
if command -v nimwake-host >/dev/null 2>&1; then nimwake-host stop; fi
t="$(date -u +%Y%m%dT%H%M%SZ)"
rm -rf "$stage"
aside="$r/replaced-$t"
move() {
	mkdir -p "$aside/$1"
	mv "$r/$1/$2" "$aside/$1/$2"
}
for f in "$r"/apps/*/current; do
	[ -f "$f" ] || continue
	n="${f%/current}"
	n="${n##*/}"
	move apps "$n"
	if [ -e "$r/.nimwake/apps/$n" ]; then move .nimwake/apps "$n"; fi
done
for k in data secrets; do
	for d in "$r/$k"/*; do
		if [ -e "$d" ]; then move "$k" "${d##*/}"; fi
	done
done
if [ -d "$aside" ]; then
	chmod 700 "$aside"
	echo "  what was on this phone is kept in /home/nimwake/replaced-$t"
fi
for f in host.conf secrets; do
	if [ -e "$h/$f" ]; then mv "$h/$f" "$h/$f.replaced-$t"; fi
done
rm -f "$h/migrating"
'"$on_phone_unretire"

# 실패했을 때 TO에서 사본을 지운다
to_clear='set -eu
rm -rf "$stage"
if [ -f "$h/migrating" ]; then
	nimwake-host stop
	for f in "$r"/apps/*/current; do
		[ -f "$f" ] || continue
		n="${f%/current}"
		n="${n##*/}"
		rm -rf "$r/apps/$n" "$r/.nimwake/apps/$n"
	done
	rm -rf "$r/data" "$r/secrets" "$h/secrets" "$h/host.conf"
	rm -f "$h/migrating"
fi
'"$on_phone_unretire"

cmd_run() {
	# 1) 옛 폰이 도는 채로 할 수 있는 것을 모두 먼저 — 멈춰 있는 시간을 줄인다
	reachable "$from" || fail "cannot ssh to $from. If the old phone is gone: make restore-all NIMWAKE_DEVICE=$to"
	if ! reachable "$to"; then
		NIMWAKE_DEVICE="$to" "$root/scripts/install.sh" || true
		exit 1
	fi
	id_from="$(identity "$from")" || fail "cannot read the ssh host key of $from"
	id_to="$(identity "$to")" || fail "cannot read the ssh host key of $to"
	[ "$id_from" != "$id_to" ] || fail "$from and $to are the same phone"
	if on "$from" '[ -f "$h/retired" ]'; then
		fail "$from was already moved — its data is old. To run it again: make migrate-undo FROM=$from TO=$to"
	fi
	if [ "${FORCE:-}" != 1 ]; then
		if why="$(NIMWAKE_DEVICE="$from" "$root/scripts/device-status.sh" --soak-running)"; then
			fail "a soak is running on $from ($why) — moving the server would end it. FORCE=1"
		fi
		code=0
		why="$(on "$to" "$on_phone_in_use")" || code=$?
		case "$code" in
		0) fail "$to is already in use ($why). FORCE=1 sets aside what is there and replaces it" ;;
		1) ;;
		*) fail "lost the connection to $to" ;;
		esac
	fi

	echo "== $to: install"
	on "$to" "$to_set_aside"
	# 지난 백업의 host.conf를 되살리지 않게 — 옛 폰의 것을 아래에서 옮긴다
	NIMWAKE_DEVICE="$to" NIMWAKE_BACKUP_DIR="$tmp/no-backup" "$root/scripts/install.sh" ||
		echo "migrate: install reported a problem — checking whether the server is up" >&2
	on "$to" 'grep -q "^RUNNING" "$h/run/state"' || fail "the server does not run on $to yet — fix that first (make install NIMWAKE_DEVICE=$to). $from was not touched"
	ingress="$(on "$from" 'if [ -f "$h/host.conf" ]; then . "$h/host.conf"; fi; printf "%s\n" "${NIMWAKE_INGRESS:-}"' | tail -n 1)"
	case "$ingress" in
	'') ;;
	*[!a-z0-9-]*) fail "unexpected NIMWAKE_INGRESS '$ingress' on $from" ;;
	*) on "$to" "\"\$h/ingress/$ingress/install\"" || fail "could not install the ingress '$ingress' on $to. $from was not touched" ;;
	esac
	need="$(on "$from" "$from_home"'if [ "$#" -gt 0 ]; then du -sk "$@"; fi | awk "{ s += \$1 } END { print s + 0 }"')"
	free="$(on "$to" 'df -Pk "$HOME" | awk "NR == 2 { print \$4 }"')"
	[ "$free" -gt $((need + 102400)) ] || fail "$to has $((free / 1024))MB free, the server needs $((need / 1024))MB and some room. $from was not touched"

	# 2) 옛 폰을 멈춘다. 여기부터 실패하면 on_exit가 되돌린다
	echo "== $from: stop"
	was_running=0
	if on "$from" 'grep -q "^RUNNING" "$h/run/state"'; then was_running=1; fi
	old_stopped=1
	retire "$from" "moved to $to on $(date '+%Y-%m-%d %H:%M')"
	# TO도 다 놓을 때까지 뜨지 않게 — 도중에 재부팅해도 반쯤 옮긴 서버가 시작하지 않는다
	on "$to" ': >"$h/migrating"'
	retire "$to" "half-way through a migration from $from"

	echo "== $from → $to: $((need / 1024))MB, straight from phone to phone"
	on "$to" 'rm -rf "$stage" && mkdir -p "$stage/home" "$stage/host" && chmod 700 "$stage"'
	relay "$from_home$send" 'tar -xpf - -C "$stage/home"' || fail "the copy of the apps and data was cut off"
	relay "$from_host$send" 'tar -xpf - -C "$stage/host"' || fail "the copy of host.conf was cut off"
	received='set --; for d in * .nimwake; do if [ -e "$d" ]; then set -- "$@" "$d"; fi; done
'
	a="$(on "$from" "$from_home$hash")"
	b="$(on "$to" 'cd "$stage/home" || exit 3
'"$received$hash")"
	[ -n "$a" ] && [ "$a" = "$b" ] || fail "the files on $to differ from $from"
	a="$(on "$from" "$from_host$hash")"
	b="$(on "$to" 'cd "$stage/host" || exit 3
'"$received$hash")"
	[ -n "$a" ] && [ "$a" = "$b" ] || fail "host.conf or its secrets on $to differ from $from"
	echo "  every file has the same hash on both phones"

	echo "== $to: start"
	on "$to" 'set -eu
rm -rf "$h/secrets" "$h/host.conf"
for f in host.conf secrets; do if [ -e "$stage/host/$f" ]; then mv "$stage/host/$f" "$h/$f"; fi; done'
	on "$to" "$on_phone_place"
	to_started=1
	on "$to" "$on_phone_unretire$on_phone_start" || fail "the server did not start on $to"
	if ! on "$to" "$on_phone_check_apps"; then
		[ "${NO_VERIFY:-}" = 1 ] || fail "some apps did not start on $to. If they did not start on $from either: NO_VERIFY=1"
	fi
	on "$to" 'rm -f "$h/migrating"'
	old_stopped=0

	cat <<EOF
migrate: $to is serving. $from is stopped, stays stopped after a reboot, and still has everything.
== left for you
  names: point DNS records and hosts files (your base domain, *.local names) at the new phone
  ~/.ssh/config: the name you deploy to (NIMWAKE_DEVICE, default nimwake-phone) should be the new phone
  host.conf on $to: values tied to the network — NIMWAKE_NET_GATEWAY, NIMWAKE_LISTEN. Then make restart
  the new phone: battery unrestricted for Termux and Termux:Boot, Tailscale login if you use it, make doctor
  go back: make migrate-undo FROM=$from TO=$to  (data written on $to after this moment stays there)
EOF
	# 이 레포가 놓지 않은 부팅 스크립트는 무엇을 하는지 모르므로 옮기지 않는다
	on "$from" 'for f in "$HOME"/.termux/boot/*; do
	case "${f##*/}" in 00-sshd | 10-nimwake | 20-soak | "*") ;; *) echo "  not moved: your own boot script ~/.termux/boot/${f##*/}, still active on the old phone" ;; esac
done' || true
}

cmd_undo() {
	reachable "$from" || fail "cannot ssh to $from"
	if reachable "$to"; then
		echo "== $to: stop"
		retire "$to" "stopped by migrate-undo in favour of $from on $(date '+%Y-%m-%d %H:%M')" || fail "could not stop $to — $from was not started"
		on "$to" 'rm -f "$h/migrating"'
	elif [ "${FORCE:-}" != 1 ]; then
		fail "cannot ssh to $to — if its server runs, two servers would answer. Turn it off, then FORCE=1"
	fi
	echo "== $from: start"
	on "$from" "$on_phone_unretire$on_phone_start"
	echo "migrate: $from is serving again. Data written on $to since the move is still there, not here"
	if [ "${FORCE:-}" = 1 ] && ! reachable "$to"; then
		echo "migrate: $to was not told to stay stopped — if you turn it on again, first run this once more so that two servers do not run" >&2
	fi
}

cmd="${1:-}"
from="${2:-}"
to="${3:-}"
[ -n "$from" ] && [ -n "$to" ] || usage
case "$from$to" in *[!A-Za-z0-9._@-]* | -*) usage ;; esac
case "$to" in -*) usage ;; esac
[ "$from" != "$to" ] || fail "FROM and TO are the same"

case "$cmd" in
run)
	tmp="$(mktemp -d)"
	old_stopped=0
	to_started=0
	was_running=0
	trap on_exit EXIT
	trap 'exit 130' INT TERM
	cmd_run
	;;
undo) cmd_undo ;;
*) usage ;;
esac
