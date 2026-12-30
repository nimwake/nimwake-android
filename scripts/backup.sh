#!/bin/sh
# 기기에만 있는 운영 기록을 개발 머신으로 — Termux 데이터가 지워져도 다시 세울 수 있게. (validation/17)
#
#   backup.sh               host.conf · soak 기록(~/nimwake-soak-archive, 진행 중 soak.csv) · 앱 데이터 · 배포된 앱을 가져온다
#   backup.sh restore       기기에 host.conf가 없을 때만 백업으로 되살린다 (make install이 deploy 전에 부른다)
#   backup.sh restore-data  앱 데이터(/home/nimwake/data)를 되살린다 — 기기의 그 디렉터리가 비어 있을 때만 (FORCE=1)
#   backup.sh restore-all   옛 폰이 없을 때 — 새 기기를 설치(install.sh)하고 host.conf · 앱 · 앱 데이터를 되살려 띄워 본다 (#118)
#                           이미 앱이나 데이터가 있는 기기면 거부한다 (FORCE=1이면 있던 것을 옆으로 옮겨 둔다)
#
# 가져오지 않는 것: 비밀 값(앱의 secrets/ · ingress 토큰) — 폰 밖에 두지 않는다. 이름만 적어 두고 restore-all이 다시 넣을 것을 알린다 ·
# proot Ubuntu · Core · 예시 앱(make install이 다시 만든다). 배포된 앱은 지금 release와 직전 release다
# 앱 데이터는 앱이 돌고 있으면 쓰는 중일 수 있다 — SQLite라면 앱이 잠든 때(make apps: SLEEPING) 백업한다
#   NIMWAKE_DEVICE      ssh 대상 (기본 nimwake-phone)
#   NIMWAKE_BACKUP_DIR  백업 위치 (기본 ~/.nimwake-backup/<device>) — 레포 밖이다
set -eu

device="${NIMWAKE_DEVICE:-nimwake-phone}"
dir="${NIMWAKE_BACKUP_DIR:-$HOME/.nimwake-backup/$device}"
root="$(cd "$(dirname "$0")/.." && pwd -P)"
# shellcheck source=scripts/transfer.sh
. "$root/scripts/transfer.sh"

# fetch 파일 명령 — 기기에서 명령을 돌려 그 출력을 $new/파일에 받는다. 받을 것이 없으면 빈 파일이다.
# 파이프로 바로 풀지 않는다 — sh의 파이프는 ssh의 실패를 버린다 (#117)
fetch() {
	if ! ssh "$device" "$2" </dev/null >"$new/$1"; then
		rm -rf "$new"
		echo "backup: could not copy the ${1%.tar} from $device (connection lost, or the phone could not read it) — the previous backup is unchanged ($(cat "$dir/backed-up-at" 2>/dev/null || echo none))" >&2
		exit 1
	fi
}

cmd_backup() {
	umask 077
	mkdir -p "$dir"
	chmod 700 "$dir"
	new="$dir/incoming"
	rm -rf "$new"
	mkdir -p "$new/data"
	# 바꾸는 도중에 끊긴 지난번 — 옛 데이터를 제자리로
	if [ ! -d "$dir/app-data" ] && [ -d "$dir/app-data.old" ]; then
		mv "$dir/app-data.old" "$dir/app-data"
	fi

	# 모두 받은 뒤에 바꾼다. GNU tar의 1은 읽는 동안 파일이 바뀐 것이다 — 받은 것으로 치고 아래에서 깨어 있던 앱을 알린다
	# 있는 것만 묶는다 — 갓 설치한 기기에는 soak 기록이 없다
	# shellcheck disable=SC2016 # $는 기기에서 푼다
	fetch settings.tar 'cd "$HOME" || exit 3
		cp .nimwake-host/logs/soak.csv nimwake-soak-archive/soak-latest.csv 2>/dev/null
		set --
		for f in .nimwake-host/host.conf nimwake-soak-archive; do [ -e "$f" ] && set -- "$@" "$f"; done
		[ "$#" -gt 0 ] || exit 0
		tar -cf - "$@" || [ "$?" -eq 1 ]'
	# 앱 데이터 (/home/nimwake/data — 배포가 앱마다 만든다)
	# shellcheck disable=SC2016 # $는 기기에서 푼다
	fetch data.tar 'd="$PREFIX/var/lib/proot-distro/containers/ubuntu/rootfs/home/nimwake/data"
		[ -d "$d" ] || exit 0
		cd "$d" || exit 3
		[ -n "$(ls -A)" ] || exit 0
		tar -cf - . || [ "$?" -eq 1 ]'
	# 배포된 앱 — 풀지 않고 tar로 둔다. 이 머신에서 볼 일이 없고, 파일 시스템(대소문자 · 권한)을 타지 않는다
	# shellcheck disable=SC2016 # $는 기기에서 푼다
	fetch apps.tar "$on_phone_env"'cd "$r" 2>/dev/null || exit 0
'"$on_phone_app_files"'[ "$#" -gt 0 ] || exit 0
		tar -cf - "$@" || [ "$?" -eq 1 ]'
	fetch secret-names "$on_phone_env$on_phone_secret_names"
	if [ -s "$new/data.tar" ]; then
		tar -xf "$new/data.tar" -C "$new/data"
	fi
	if [ -s "$new/apps.tar" ]; then
		tar -tf "$new/apps.tar" >"$new/apps.list"
	fi

	if [ -s "$new/settings.tar" ]; then
		tar -xf "$new/settings.tar" -C "$dir"
	fi
	[ -f "$dir/.nimwake-host/host.conf" ] && chmod 600 "$dir/.nimwake-host/host.conf"
	echo "backup: $device → $dir"
	if [ -f "$dir/.nimwake-host/host.conf" ]; then
		echo "  host.conf: $(grep -c '^NIMWAKE_' "$dir/.nimwake-host/host.conf") settings"
	fi
	echo "  soak records: $(find "$dir/nimwake-soak-archive" -name '*.csv' 2>/dev/null | wc -l | tr -d ' ')"
	if [ ! -s "$new/data.tar" ] && [ -n "$(ls -A "$dir/app-data" 2>/dev/null)" ]; then
		# 초기화한 폰이면 백업이 유일한 사본이다 — 빈 것으로 바꾸지 않는다
		echo "  warning: the phone has no app data — kept the copy already in $dir/app-data. On a wiped phone: make restore-data" >&2
	else
		# 통째로 바꾼다 — 지워진 파일이 남지 않게
		rm -rf "$dir/app-data.old"
		if [ -d "$dir/app-data" ]; then mv "$dir/app-data" "$dir/app-data.old"; fi
		mv "$new/data" "$dir/app-data"
		rm -rf "$dir/app-data.old"
	fi
	if [ -s "$new/apps.tar" ]; then
		mv "$new/apps.tar" "$dir/apps.tar"
		mv "$new/secret-names" "$dir/secret-names"
		echo "  apps: $(sed -n 's#^apps/\([^/]*\)/current$#\1#p' "$new/apps.list" | tr '\n' ' ')($(du -sk "$dir/apps.tar" | cut -f1) KB)"
	elif [ -f "$dir/apps.tar" ]; then
		echo "  warning: the phone has no deployed app — kept the copy already in $dir/apps.tar. On a wiped phone: make restore-all" >&2
	else
		mv "$new/secret-names" "$dir/secret-names"
	fi
	rm -rf "$new"
	date '+%Y-%m-%d %H:%M:%S' >"$dir/backed-up-at"
	echo "  app data: $(find "$dir/app-data" -mindepth 1 -maxdepth 1 -type d | wc -l | tr -d ' ') app(s), $(du -sk "$dir/app-data" | cut -f1) KB"
	# 깨어 있던 앱의 데이터는 쓰는 중에 복사됐을 수 있다(SQLite 등) — Core에게 물어 이름을 알린다 (control socket §85)
	# shellcheck disable=SC2016 # $는 기기에서 푼다
	awake="$(ssh "$device" '. "$HOME/.nimwake-host/lib/config.sh" 2>/dev/null && [ -S "$NIMWAKE_SOCKET" ] &&
		"$NIMWAKE_CORE_CLI" status --json --socket "$NIMWAKE_SOCKET" 2>/dev/null' </dev/null |
		tr '{' '\n' | sed -nE 's/.*"name":"([a-z0-9-]*)".*"state":"(RUNNING|STARTING|STOPPING)".*/\1/p' | tr '\n' ' ')"
	for app in $awake; do
		if [ -d "$dir/app-data/$app" ]; then
			echo "  warning: $app was awake — its data may have been copied mid-write (SQLite?). Run make backup again when make apps shows it SLEEPING" >&2
		fi
	done
}

cmd_restore_data() {
	src="$dir/app-data"
	[ -d "$src" ] || {
		echo "backup: no app data in $dir — make backup first" >&2
		exit 1
	}
	# 기기의 데이터가 백업보다 새로울 수 있다 — 비어 있을 때만, 아니면 FORCE=1
	if [ "${FORCE:-}" != 1 ] && ssh "$device" 'd="$PREFIX/var/lib/proot-distro/containers/ubuntu/rootfs/home/nimwake/data"; [ -d "$d" ] && [ -n "$(ls -A "$d")" ]' </dev/null; then
		echo "backup: the phone already has app data — restoring would overwrite newer files. FORCE=1" >&2
		exit 1
	fi
	(cd "$src" && pack .) |
		ssh "$device" 'd="$PREFIX/var/lib/proot-distro/containers/ubuntu/rootfs/home/nimwake/data"; mkdir -p "$d" && chmod 700 "$d" && tar -xf - -C "$d"'
	echo "backup: app data restored from $src (backed up $(cat "$dir/backed-up-at" 2>/dev/null || echo '?'))"
}

cmd_restore() {
	conf="$dir/.nimwake-host/host.conf"
	[ -f "$conf" ] || return 0
	# 기기에 이미 있으면 그것이 최신이다 — 덮지 않는다
	if ssh "$device" '[ -f "$HOME/.nimwake-host/host.conf" ]' </dev/null; then
		return 0
	fi
	ssh "$device" 'mkdir -p "$HOME/.nimwake-host" && umask 077 && cat >"$HOME/.nimwake-host/host.conf"' <"$conf"
	echo "backup: host.conf restored from $conf (backed up $(cat "$dir/backed-up-at" 2>/dev/null || echo '?')):"
	# URL은 비밀이다(ntfy 주제 등) — 화면과 CI 로그에 남기지 않는다
	grep '^NIMWAKE_' "$conf" | sed -e 's/^\(NIMWAKE_[A-Z_]*_URL=\)..*/\1(set, hidden)/' -e 's/^/  /'
}

cmd_restore_all() {
	if [ ! -s "$dir/apps.tar" ]; then
		echo "backup: no apps in $dir — made by nimwake-android v0.6.0 or older? Then: make install, make restore-data, then deploy each app" >&2
		exit 1
	fi
	tar -tf "$dir/apps.tar" >/dev/null || {
		echo "backup: $dir/apps.tar is damaged — nothing was changed on the phone" >&2
		exit 1
	}
	# 닿지 않으면 install.sh가 처음 할 일을 알려 준다. 닿지 않은 것을 '비어 있다'로 읽지 않는다
	if ! ssh -o BatchMode=yes -o ConnectTimeout=10 "$device" true </dev/null 2>/dev/null; then
		"$root/scripts/install.sh" || true
		exit 1
	fi
	if [ "${FORCE:-}" != 1 ] && why="$(ssh "$device" "$on_phone_env$on_phone_in_use" </dev/null)"; then
		echo "backup: $device is already in use ($why) — restore-all is for a new phone. FORCE=1 sets aside what is there and replaces it" >&2
		exit 1
	fi

	# doctor는 비밀이 아직 없다는 것 같은, 아래에서 풀릴 일로도 실패한다 — 서버가 떴는지로 판단한다
	"$root/scripts/install.sh" || echo "backup: install reported a problem — checking whether the server is up" >&2
	ssh "$device" "$on_phone_env"'grep -q "^RUNNING" "$h/run/state"' </dev/null || {
		echo "backup: the server is not running on $device — fix the install (make install), then run this again" >&2
		exit 1
	}

	echo "== apps and data from $dir (backed up $(cat "$dir/backed-up-at" 2>/dev/null || echo '?'))"
	ssh "$device" "$on_phone_env"'rm -rf "$stage" && mkdir -p "$stage/home/data" && chmod 700 "$stage" && tar -xpf - -C "$stage/home"' <"$dir/apps.tar"
	if [ -d "$dir/app-data" ]; then
		(cd "$dir/app-data" && pack .) | ssh "$device" "$on_phone_env"'tar -xpf - -C "$stage/home/data"'
	fi
	ssh "$device" "nimwake-host stop" </dev/null
	ssh "$device" "$on_phone_env$on_phone_place" </dev/null
	ssh "$device" "$on_phone_env$on_phone_start" </dev/null
	checked=0
	ssh "$device" "$on_phone_env$on_phone_check_apps" </dev/null || checked=1

	echo "== left for you"
	ssh "$device" "$on_phone_env$on_phone_secret_names" </dev/null | sort >"$dir/.secrets-now"
	sort "$dir/secret-names" 2>/dev/null | comm -23 - "$dir/.secrets-now" | while read -r kind name key; do
		case "$kind" in
		app) echo "  secret: make secret APP=$name KEY=$key < FILE" ;;
		host) echo "  secret: $name — for a tunnel token: make ingress-enable INGRESS=${name%.token}, make ingress-token INGRESS=${name%.token} < FILE" ;;
		esac
	done
	rm -f "$dir/.secrets-now"
	echo "  the old phone: if it can still start, do not let both run with the same tunnel token — requests and data would split"
	echo "  host.conf: values tied to the network (NIMWAKE_NET_GATEWAY, NIMWAKE_TAILNET_ALLOW) and DNS names that point to the old phone"
	echo "  the phone: battery unrestricted for Termux and Termux:Boot, Tailscale login if you use it. Then make restart, make doctor"
	if [ "$checked" -ne 0 ]; then
		echo "backup: some apps did not start — an app that needs a secret starts after you put it back (make logs APP=<name>)" >&2
		exit 1
	fi
}

case "${1:-backup}" in
backup) cmd_backup ;;
restore) cmd_restore ;;
restore-data) cmd_restore_data ;;
restore-all) cmd_restore_all ;;
*)
	echo "usage: backup.sh [backup | restore | restore-data | restore-all]" >&2
	exit 2
	;;
esac
