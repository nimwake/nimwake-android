#!/bin/sh
# 기기의 supervisor를 다시 띄운다 — nimwake-host stop · start. host.conf 변경(ingress · 임계값 등)이 반영된다.
# daemon과 앱도 다시 뜬다 (앱 하나만 바꿀 때는 make deploy-app — SIGHUP 재적재라 다른 앱은 그대로).
# soak 중이면 거부한다 — FORCE=1
# 예약 작업이 돌고 있거나 60초 안에 시작하면 알리고 5초를 기다린다 — 놓친 예약은 다시 돌지 않는다 (Core §89).
# FORCE=1이면 기다리지 않는다. Core v0.1.7까지는 예정 시각을 알려 주지 않아 확인하지 않는다
#   NIMWAKE_DEVICE  ssh 대상 (기본 nimwake-phone)
set -eu

root="$(cd "$(dirname "$0")/.." && pwd -P)"
device="${NIMWAKE_DEVICE:-nimwake-phone}"

if [ "${FORCE:-}" != 1 ] && why="$("$root/scripts/device-status.sh" --soak-running)"; then
	echo "restart: a soak is running ($why) — restarting the daemon would break it. FORCE=1" >&2
	exit 1
fi

jobs="$(ssh "$device" sh -s <<'EOF'
{
sock="$HOME/.nimwake-host/run/core/nimwake.sock"
cli="$PREFIX/var/lib/proot-distro/containers/ubuntu/rootfs/opt/nimwake/bin/nimwake"
[ -S "$sock" ] && [ -x "$cli" ] || exit 0
soon="$(date -u -d '+60 seconds' +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || date -u -v+60S +%Y-%m-%dT%H:%M:%SZ)" # portable-ok: 두 형식을 차례로 해 본다
"$cli" status --json --socket "$sock" 2>/dev/null | tr '{' '\n' | awk -v soon="$soon" '
	/^"name":"/ { split($0, q, "\""); name = q[4] }
	/^"next_at":"/ { split($0, q, "\""); if (q[4] <= soon) print "  " name " — next at " q[4] }
	/^"due_at":/ && /"result":null/ { print "  " name " — running now" }'
} </dev/null
EOF
)" || jobs=""
if [ -n "$jobs" ]; then
	echo "restart: scheduled jobs that this restart may cut off or skip (a skipped run is not repeated):" >&2
	printf '%s\n' "$jobs" >&2
	if [ "${FORCE:-}" != 1 ]; then
		echo "restart: continuing in 5s — Ctrl-C to stop" >&2
		sleep 5
	fi
fi

ssh "$device" sh -s <<'EOF'
{
set -eu
nimwake-host stop
nimwake-host start
i=0
until grep -q '^RUNNING' "$HOME/.nimwake-host/run/state" 2>/dev/null; do
	i=$((i + 1))
	[ "$i" -le 60 ] || { echo "restart: not RUNNING after 60s" >&2; nimwake-host status; exit 1; }
	sleep 1
done
sleep 2
nimwake-host status
} </dev/null
EOF
