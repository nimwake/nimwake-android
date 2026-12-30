# shellcheck shell=sh
# shellcheck disable=SC2016,SC2034 # 작은따옴표 안 $는 모두 기기에서 푼다 · 변수는 source한 쪽이 쓴다
# 서버 하나를 통째로 옮기는 데 쓰는, 기기에서 도는 조각들. backup.sh(백업 · restore-all)와
# migrate.sh(이식)가 source한다. (#118)
#
# 표준 입력을 tar가 쓰는 명령이 있어 스크립트를 ssh의 인자(문자열)로 넘긴다. 값은 여기서 끼워 넣지 않는다.
# 받는 쪽은 stage(~/.nimwake-host/incoming)에 모두 받은 뒤 제자리로 옮긴다 — 끊겨도 반쯤 놓인 앱이 없다

# 경로. r은 proot Ubuntu 안 /home/nimwake를 Termux에서 본 것이다
on_phone_env='h="$HOME/.nimwake-host"
r="$PREFIX/var/lib/proot-distro/containers/ubuntu/rootfs/home/nimwake"
stage="$h/incoming"
'

# 배포된 앱(make deploy-app이 current를 남긴 것)의 파일 목록을 "$@"에 — $r에서 본 상대 경로.
# manifest · current · previous · 노출 선언 · 그것들이 가리키는 release. 오래된 release와 뺀 앱(manifest가 없다)은 두고 간다.
# echo · blog처럼 make install이 놓는 예시 앱은 current가 없어 여기 들지 않는다
on_phone_app_files='set --
for c in apps/*/current; do
	[ -f "$c" ] || continue
	n="${c#apps/}"
	n="${n%/current}"
	m=".nimwake/apps/$n/nimwake.toml"
	[ -f "$m" ] || continue
	set -- "$@" "$m" "$c"
	for f in previous exposure host-settings; do
		if [ -f "apps/$n/$f" ]; then set -- "$@" "apps/$n/$f"; fi
	done
	for id in $({ cat "$c" "apps/$n/previous" 2>/dev/null; sed -n "s#^working_dir = \".*/releases/\([^/\"]*\)\"#\1#p" "$m"; } | sort -u); do
		if [ -d "apps/$n/releases/$id" ]; then set -- "$@" "apps/$n/releases/$id"; fi
	done
done
'

# 비밀의 이름만 — "app 이름 KEY" · "host 파일". 값은 읽지 않는다
on_phone_secret_names='for f in "$r"/secrets/*/*; do
	if [ -f "$f" ]; then n="${f%/*}"; echo "app ${n##*/} ${f##*/}"; fi
done
for f in "$h"/secrets/*; do
	if [ -f "$f" ]; then echo "host ${f##*/}"; fi
done
'

# 이미 쓰고 있는 기기면 0과 이유 — 배포된 앱이나 앱 데이터가 있다
on_phone_in_use='for f in "$r"/apps/*/current; do
	if [ -f "$f" ]; then n="${f%/current}"; echo "app ${n##*/} is deployed"; exit 0; fi
done
for d in "$r"/data/*; do
	if [ -e "$d" ]; then echo "app data in /home/nimwake/data/${d##*/}"; exit 0; fi
done
exit 1
'

# stage/home의 것을 제자리로. 같은 이름이 있으면 지우지 않고 replaced-<시각>/으로 옮긴다. 서버가 멈춘 상태에서 부른다
on_phone_place='set -eu
[ -d "$stage/home" ] || { echo "transfer: nothing was received" >&2; exit 1; }
aside="$r/replaced-$(date -u +%Y%m%dT%H%M%SZ)"
for k in data secrets apps .nimwake/apps; do
	for from in "$stage/home/$k"/*; do
		[ -e "$from" ] || continue
		n="${from##*/}"
		mkdir -p "$r/$k"
		if [ -e "$r/$k/$n" ]; then
			mkdir -p "$aside/$k"
			mv "$r/$k/$n" "$aside/$k/$n"
		fi
		mv "$from" "$r/$k/$n"
	done
	case "$k" in data | secrets) if [ -d "$r/$k" ]; then chmod 700 "$r/$k"; fi ;; esac
done
rm -rf "$stage"
if [ -d "$aside" ]; then echo "  what was on the phone is kept in /home/nimwake/${aside##*/}"; fi
'

# 이 폰의 서버를 멈추고 재부팅해도 다시 뜨지 않게 한다. 내용은 지우지 않는다. 이유는 표준 입력으로 받는다.
# 표시(retired)는 nimwake-host start가 읽는다. 그것을 모르는 옛 버전을 위해 부팅 스크립트도 치운다 —
# 실행 비트를 떼는 것으로는 모자란다: Termux:Boot가 실행 비트를 다시 켠다
on_phone_retire='set -eu
mkdir -p "$h/boot-disabled"
cat >"$h/retired"
if [ -f "$HOME/.termux/boot/10-nimwake" ]; then mv "$HOME/.termux/boot/10-nimwake" "$h/boot-disabled/10-nimwake"; fi
nimwake-host stop </dev/null
if pgrep -f "^/opt/nimwake/bin/nimwaked|nimwake-host [_]_supervise" >/dev/null; then
	echo "transfer: the server is still running" >&2
	exit 1
fi
'

# 표시를 지우고 부팅 스크립트를 되돌린다 (시작은 하지 않는다)
on_phone_unretire='rm -f "$h/retired"
if [ -f "$h/boot-disabled/10-nimwake" ]; then
	mkdir -p "$HOME/.termux/boot"
	mv "$h/boot-disabled/10-nimwake" "$HOME/.termux/boot/10-nimwake"
fi
'

# 서버를 띄우고 RUNNING까지 기다린다
on_phone_start='nimwake-host start || exit 1
i=0
until grep -q "^RUNNING" "$h/run/state" 2>/dev/null; do
	i=$((i + 1))
	if [ "$i" -gt 90 ] || grep -q "^UNHEALTHY" "$h/run/state" 2>/dev/null; then
		echo "transfer: the server did not reach RUNNING" >&2
		nimwake-host status >&2
		exit 1
	fi
	sleep 1
done
'

# 배포된 앱을 하나씩 깨워 본다. 판정은 apps.sh deploy와 같다: Core가 RUNNING이라고 하면 떴다. 하나라도 못 뜨면 1.
# 폰 안에서 보낸 요청의 peer는 127.0.0.1 — allow에 없으면 403이고 앱을 깨우지 않으므로 확인할 수 없다고만 한다
on_phone_check_apps='port="$(sed -n "s/^NIMWAKE_LISTEN=.*:\([0-9][0-9]*\)\$/\1/p" "$h/host.conf" 2>/dev/null | tail -n 1)"
sock="$h/run/core/nimwake.sock"
cli="${r%/home/nimwake}/opt/nimwake/bin/nimwake"
bad=0
for m in "$r"/.nimwake/apps/*/nimwake.toml; do
	n="${m%/nimwake.toml}"
	n="${n##*/}"
	[ -f "$r/apps/$n/current" ] || continue
	host="$(sed -n "s/^host = \"\(.*\)\"/\1/p" "$m" | head -n 1)"
	startup="$(sed -n "s/^startup_timeout_seconds = \([0-9][0-9]*\).*/\1/p" "$m" | head -n 1)"
	code="$(curl -s -o /dev/null -m $((${startup:-30} + 10)) -w "%{http_code}" -H "Host: $host" "http://127.0.0.1:${port:-8080}/" 2>/dev/null)" || true
	state=""
	if [ -S "$sock" ] && [ -x "$cli" ]; then
		state="$("$cli" status --json --socket "$sock" 2>/dev/null | tr "{" "\n" | grep "\"name\":\"$n\"" | head -n 1 | sed -n "s/.*\"state\":\"\([A-Z_]*\)\".*/\1/p")"
	fi
	case "$state:$code" in
	RUNNING:*) echo "  [ok]    $n — $host answered $code" ;;
	FAILED:* | BACKOFF:* | *:000 | *:5??) echo "  [FAIL]  $n — $host: http $code, state ${state:-unknown}"; bad=1 ;;
	*:403) echo "  [check] $n — allow does not include 127.0.0.1, so the phone cannot ask it. Open $host from your LAN" ;;
	*) echo "  [ok]    $n — $host answered $code" ;;
	esac
done
exit "$bad"
'

# macOS의 tar는 확장 속성을 ._파일로 함께 묶는다 — 폰에 없던 파일이 생긴다. 폰으로 보내는 것은 모두 이것으로 묶는다
# (deploy.sh · apps.sh도 이것 때문에 source한다)
pack() {
	COPYFILE_DISABLE=1 tar --no-xattrs -cf - "$@"
}
