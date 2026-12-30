#!/bin/sh
# dist/ · guest/ · host/ 를 ssh로 기기의 Termux에 올리고,
# binary와 manifest는 proot Ubuntu 안에, Termux:Boot 스크립트는 ~/.termux/boot/ 에 배치한다.
#   NIMWAKE_DEVICE  ssh 대상 (기본 nimwake-phone, ~/.ssh/config에 정의)
#   FORCE=1         soak이 진행 중이어도 배포한다
set -eu

root="$(cd "$(dirname "$0")/.." && pwd -P)"
device="${NIMWAKE_DEVICE:-nimwake-phone}"
stage='.nimwake-host/stage'
# shellcheck source=scripts/transfer.sh
. "$root/scripts/transfer.sh"

if [ ! -x "$root/dist/aarch64/nimwaked" ]; then
	echo "deploy: dist/aarch64/nimwaked 가 없다. 먼저 make fetch-core" >&2
	exit 1
fi

# dist/는 git에 없다 — git pull로 core.lock이 올라가도 옛 binary가 남아, 그대로 놓으면 폰의 Core가 내려간다
want="$(sed -n 's/^rev=//p' "$root/core.lock")"
have="$(sed -n 's/^commit=//p' "$root/dist/aarch64/BUILD_INFO" 2>/dev/null || true)"
if [ "$have" != "$want" ]; then
	echo "deploy: dist/aarch64 is Core $(sed -n 's/^ref=//p' "$root/dist/aarch64/BUILD_INFO" 2>/dev/null) (${have:-unknown commit}), core.lock pins $(sed -n 's/^tag=//p' "$root/core.lock") ($want) — make fetch-core, then deploy again" >&2
	exit 1
fi

# soak 중에는 배포하지 않는다 — binary가 바뀌면 그 soak이 무엇을 쟀는지 알 수 없다.
# 이 기기는 여러 작업이 같이 쓴다. 주석으로만 두었을 때 실제로 겹쳤다 (2026-10-12, validation/09)
if [ "${FORCE:-}" != 1 ] && why="$("$root/scripts/device-status.sh" --soak-running)"; then
	echo "deploy: a soak is running on the device ($why) — deploying would change what it measures." >&2
	echo "        make device-status · make soak-stop, or FORCE=1" >&2
	exit 1
fi

# rsync는 쓰지 않는다 (macOS openrsync와 옵션이 다르다).
# dist/apps: 예시 앱 묶음(make app-blog). 없으면 그 앱의 manifest는 setup-ubuntu.sh가 건너뛴다
apps_dir=""
[ -d "$root/dist/apps" ] && apps_dir="dist/apps"
# shellcheck disable=SC2086 # apps_dir은 비어 있으면 인자가 아니다
(cd "$root" && pack dist/aarch64 $apps_dir guest host) |
	ssh "$device" "rm -rf $stage && mkdir -p $stage && tar -xf - -C $stage"

# Termux $HOME은 proot 안에서 보이지 않으므로 stage를 bind한다.
ssh "$device" "proot-distro login ubuntu --bind \$HOME/$stage:/mnt/nimwake-stage \
	-- sh /mnt/nimwake-stage/guest/setup-ubuntu.sh /mnt/nimwake-stage"

# Host Layer: nimwake-host (supervisor)와 lib. 설정 host.conf는 이미 있으면 덮지 않는다.
# 떠 있는 supervisor는 건드리지 않는다. 새 코드는 다음 nimwake-host start부터 쓰인다.
# `{ … } </dev/null`: 안의 명령이 표준 입력(=이 스크립트)을 삼키지 못하게 한다 (doctor 작업 중 실제로 겪었다)
# 어느 버전을 놓았는가 — status --json의 host_version (#120). git이 아니면 비운다
version="$(git -C "$root" describe --tags --always 2>/dev/null || true)"
ssh "$device" sh -s "$stage" "$version" <<'EOF'
{
set -eu
stage="$HOME/$1"
version="${2:-}"
host="$HOME/.nimwake-host"
mkdir -p "$host/bin" "$host/lib"
install -m 700 "$stage"/host/bin/* "$host/bin/"
install -m 600 "$stage"/host/lib/*.sh "$host/lib/"
# #!/bin/sh는 Termux에 없다. termux-exec 없이도 돌도록 shebang을 Termux 경로로 바꾼다.
termux-fix-shebang "$host"/bin/*
ln -sf "$host/bin/nimwake-host" "$PREFIX/bin/nimwake-host"
# Core CLI(§86)를 socket 경로 없이 — nimwake status
ln -sf "$host/bin/nimwake" "$PREFIX/bin/nimwake"
# ingress provider — 켜는 것은 host.conf의 NIMWAKE_INGRESS (make ingress-enable). 놓는 것은 늘 한다
for provider in "$stage"/host/ingress/*/; do
	[ -d "$provider" ] || continue
	name="$(basename "$provider")"
	mkdir -p "$host/ingress/$name"
	install -m 700 "$provider"* "$host/ingress/$name/"
	termux-fix-shebang "$host/ingress/$name"/*
done
printf '%s\n' "$version" >"$host/VERSION"
if [ ! -f "$host/host.conf" ]; then
	install -m 600 "$stage/host/host.conf.example" "$host/host.conf"
fi
echo "deploy: nimwake-host installed ($(command -v nimwake-host))"
} </dev/null
EOF

# Termux:Boot는 이 디렉터리의 실행 파일을 이름 순으로 시작한다. 앞 스크립트를 기다리지는 않는다. (validation/02)
# 다음 재부팅부터 10-nimwake가 supervisor를 띄운다.
ssh "$device" "mkdir -p \$HOME/.termux/boot && install -m 700 $stage/host/boot/* \$HOME/.termux/boot/ \
	&& echo 'deploy: boot scripts installed' && ls \$HOME/.termux/boot"

# stage는 설치가 끝나면 쓰지 않는다. 남겨 두면 이전 binary가 쌓이고 공간을 쓴다 (PRD §18)
ssh "$device" "rm -rf \$HOME/$stage" && echo "deploy: stage removed"
