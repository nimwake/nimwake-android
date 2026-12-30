# shellcheck shell=sh
# 호스트 상태를 JSON으로 — `nimwake-host status --json`과, 앱이 읽는 /run/nimwake/host.json · history.jsonl. (#120)
# config.sh · supervisor.sh 다음에 source한다. 형식은 계약이다: docs/contract.md "Host status".
#
# 폰의 모든 앱이 읽는다. IP 주소 · Wi-Fi 이름 · URL · 비밀 · 로그 원문은 넣지 않는다 — run/ 파일의 '이유'를 옮기지 않는다.
# 문자열은 정해진 글자만 통과시키므로(json_word) 이스케이프가 필요 없다. 읽지 못한 값은 null이다.
#
# 원본은 앱에 보이지 않는 run/에 두고, 앱이 보는 run/core에는 새 파일로 만들어 바꿔 넣는다. 앱은 같은 uid라 run/core에
# 무엇이든 둘 수 있다 — 거기 있는 파일을 열거나 덧붙이면 symlink를 따라 격리 밖을 고친다 (위협 T1). 다시 읽지도 않는다

# supervisor가 30초마다 부른다. 폰에서는 프로세스 하나를 띄우는 데 수십 ms가 들므로 $( )와 외부 명령을 아낀다 —
# json_*는 출력하지 않고 J에 담고, 시각은 바뀐 때만 바꾼다 (처음 판은 한 번에 0.7초가 걸렸다)

json_num() {
	case "$1" in
	'' | *[!0-9.-]* | *.*.* | ?*-* | - | .* | *.) J=null ;;
	*) J="$1" ;;
	esac
}

json_word() {
	case "$1" in
	'' | NA | *[!A-Za-z0-9_.:+-]*) J=null ;;
	*) J="\"$1\"" ;;
	esac
}

epoch_to_utc() {
	date -u -d "@$1" +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || date -u -r "$1" +%Y-%m-%dT%H:%M:%SZ 2>/dev/null
}

# 이 기기의 시각 "YYYY-MM-DD HH:MM:SS" → J에 UTC "…T…Z". 읽지 못하면 null. GNU date, 없으면 BSD(macOS의 테스트)
json_time() {
	J=null
	[ -n "$1" ] || return 0
	_epoch="$(date -d "$1" +%s 2>/dev/null || date -j -f '%Y-%m-%d %H:%M:%S' "$1" +%s 2>/dev/null)"
	[ -n "$_epoch" ] || return 0
	json_word "$(epoch_to_utc "$_epoch")"
}

# 남은 · 전체 메모리(MB)를 mem_avail · mem_total에. Android도 /proc/meminfo는 막지 않는다
memory_read() {
	mem_avail=""
	mem_total=""
	[ -r "$NIMWAKE_MEMINFO" ] || return 0
	while read -r _name _kb _; do
		case "$_name" in
		MemTotal:) mem_total=$((_kb / 1024)) ;;
		MemAvailable:)
			mem_avail=$((_kb / 1024))
			break
			;;
		esac
	done <"$NIMWAKE_MEMINFO"
}

# run/battery의 한 줄을 st_*에 — check_battery가 정리 작업 주기마다 쓴다
battery_last() {
	st_level="" st_pct="" st_plugged="" st_status="" st_temp="" st_day="" st_time=""
	if [ -f "$NIMWAKE_RUN/battery" ]; then
		read -r st_level st_pct st_plugged st_status st_temp st_day st_time <"$NIMWAKE_RUN/battery"
	fi
}

# supervisor가 살아 있는가 — 상태 파일은 supervisor가 죽으면 RUNNING으로 남는다. supervisor 자신이 부르면 묻지 않는다
supervisor_alive() {
	[ "${st_supervising:-}" != 1 ] || return 0
	_spid=""
	if [ -f "$NIMWAKE_RUN/supervisor.pid" ]; then read -r _spid <"$NIMWAKE_RUN/supervisor.pid"; fi
	[ -n "$_spid" ] && kill -0 "$_spid" 2>/dev/null && ps -o args= -p "$_spid" 2>/dev/null | grep -q '__supervise'
}

host_status_json() {
	_state="" _s_day="" _s_time=""
	if [ -f "$NIMWAKE_RUN/state" ]; then
		read -r _state _s_day _s_time _ <"$NIMWAKE_RUN/state"
	fi
	_running=false
	case "$_state" in
	STOPPED | UNHEALTHY) ;;
	*) if supervisor_alive; then _running=true; fi ;;
	esac
	_u_day="" _u_time="" _u_cause=""
	if [ -f "$NIMWAKE_RUN/last-unclean" ]; then
		read -r _u_day _u_time _u_cause _ <"$NIMWAKE_RUN/last-unclean"
	fi
	_n_state="" _n_day="" _n_time=""
	if [ -f "$NIMWAKE_RUN/network" ]; then
		read -r _n_state _n_day _n_time _ <"$NIMWAKE_RUN/network"
	fi
	battery_last
	memory_read
	_free="$(storage_free_mb)"
	_level=""
	if [ -n "$_free" ]; then
		_level=ok
		if [ "$_free" -lt "$NIMWAKE_MIN_FREE_MB" ]; then _level=low; fi
	fi

	# 드물게 바뀌는 것 — 바뀌었을 때만 다시 만든다. 켠 시각과 버전은 supervisor가 사는 동안 그대로다
	if [ -z "${st_boot:-}" ]; then
		json_time "$(booted_at)"
		st_boot="$J"
		_version=""
		if [ -f "$NIMWAKE_HOST_HOME/VERSION" ]; then read -r _version <"$NIMWAKE_HOST_HOME/VERSION" || true; fi
		json_word "${_version#v}"
		st_version="$J"
	fi
	_key="$_s_day $_s_time|$_u_day $_u_time|$_n_day $_n_time|$st_day $st_time"
	if [ "$_key" != "${st_key:-}" ]; then
		json_time "${_s_day:+$_s_day $_s_time}"
		st_state_at="$J"
		json_time "${_u_day:+$_u_day $_u_time}"
		st_unclean_at="$J"
		json_time "${_n_day:+$_n_day $_n_time}"
		st_network_at="$J"
		json_time "${st_day:+$st_day $st_time}"
		st_battery_at="$J"
		st_key="$_key"
	fi

	json_word "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
	_out="{\"contract\":1,\"updated_at\":$J,\"host_version\":$st_version,\"booted_at\":$st_boot"
	json_word "$_state"
	_out="$_out,\"supervisor\":{\"running\":$_running,\"state\":$J,\"since\":$st_state_at}"
	json_word "$_u_cause"
	_out="$_out,\"last_unclean\":{\"at\":$st_unclean_at,\"cause\":$J}"
	json_word "$st_level"
	_out="$_out,\"battery\":{\"level\":$J"
	json_num "$st_pct"
	_out="$_out,\"percent\":$J"
	json_word "$st_plugged"
	_out="$_out,\"plugged\":$J"
	json_word "$st_status"
	_out="$_out,\"status\":$J"
	json_num "$st_temp"
	_out="$_out,\"temperature_c\":$J,\"checked_at\":$st_battery_at}"
	json_num "$mem_avail"
	_out="$_out,\"memory\":{\"available_mb\":$J"
	json_num "$mem_total"
	_out="$_out,\"total_mb\":$J}"
	json_word "$_level"
	_out="$_out,\"storage\":{\"level\":$J"
	json_num "$_free"
	_out="$_out,\"free_mb\":$J}"
	json_word "$_n_state"
	_out="$_out,\"network\":{\"state\":$J,\"since\":$st_network_at}}"
	printf '%s\n' "$_out"
}

# 정리 작업 주기마다 한 줄. 앱은 유휴 때 잠들어 스스로 기록하지 못한다. NIMWAKE_HISTORY_DAYS보다 오래된 줄은 지운다
record_history() {
	_hist="$NIMWAKE_RUN/history.jsonl"
	if [ "$NIMWAKE_HISTORY_DAYS" -le 0 ]; then
		rm -f "$_hist"
		if published_here; then (cd "$NIMWAKE_CONTROL_DIR" && rm -f ./history.jsonl); fi
		return 0
	fi
	battery_last
	memory_read
	json_num "$st_pct"
	_line="\"battery_percent\":$J"
	json_num "$st_temp"
	_line="$_line,\"temperature_c\":$J"
	json_word "$st_plugged"
	_line="$_line,\"plugged\":$J"
	json_num "$mem_avail"
	_line="$_line,\"memory_available_mb\":$J"
	json_num "$(storage_free_mb)"
	_line="$_line,\"storage_free_mb\":$J"
	_cutoff="$(epoch_to_utc "$(($(date +%s) - NIMWAKE_HISTORY_DAYS * 86400))")"
	{
		# 줄은 모두 {"at":"…로 시작한다 — 시각은 글자 순서가 시간 순서다
		if [ -f "$_hist" ]; then awk -F '"' -v cutoff="$_cutoff" '$4 >= cutoff' "$_hist"; fi
		printf '{"at":"%s",%s}\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$_line"
	} >"$_hist.new" && mv -f "$_hist.new" "$_hist"
	published_here || return 0
	_new="$(mktemp "$NIMWAKE_RUN/.publish.XXXXXX")" || return 0
	cp "$_hist" "$_new"
	publish_file "$_new" history.jsonl || return 0
}

# control socket을 끄면 그 디렉터리를 앱에 붙이지 않는다 — 넘길 곳이 없다
published_here() {
	[ "$NIMWAKE_CONTROL_SOCKET" = 1 ] && [ -d "$NIMWAKE_CONTROL_DIR" ]
}

# 새 파일 $1을 앱이 보는 디렉터리의 이름 $2로 — 그 자리에 무엇이 있든 열지 않고 이름만 바꾼다.
# -T(GNU) · -h(BSD): 그 자리가 디렉터리를 가리키는 symlink여도 그 안으로 들어가지 않는다.
# 디렉터리 자체가 symlink로 바뀌었으면 쓰지 않는다 (앱은 bind된 디렉터리의 이름도 바꿀 수 있다 — 기기에서 확인) — 들어간 뒤 실제 위치를 확인하므로 그 사이에 바뀌어도 안전하다
publish_file() {
	_want="$(cd "${NIMWAKE_CONTROL_DIR%/*}" 2>/dev/null && pwd -P)/${NIMWAKE_CONTROL_DIR##*/}"
	if (
		cd "$NIMWAKE_CONTROL_DIR" 2>/dev/null && [ "$(pwd -P)" = "$_want" ] || exit 1
		# 진짜 디렉터리는 바꿔 넣을 수 없다 — 치운다 (rm -rf는 symlink를 따라가지 않는다)
		if [ -d "./$2" ] && [ ! -L "./$2" ]; then rm -rf "./$2"; fi
		mv -fT "$1" "./$2" 2>/dev/null || mv -fh "$1" "./$2" 2>/dev/null
	); then
		return 0
	fi
	rm -f "$1"
	return 1
}

publish_status() {
	published_here || return 0
	_new="$(mktemp "$NIMWAKE_RUN/.publish.XXXXXX")" || return 0
	host_status_json >"$_new"
	publish_file "$_new" host.json || return 0
}
