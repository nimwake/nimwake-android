#!/bin/sh
# 서버 앱 — make new-app KIND=server가 만든 앱을 build-app.sh로 묶고 띄워 본다. 기기 없이 돈다 (examples.yml, 네트워크 필요).
#
#   응답 · 비밀 없이는 닫힘 · 저장이 다시 뜬 뒤에도 남음 · SIGTERM 때 하던 요청을 마침 · 깨진 묶음은 거절
#
# Node는 guest/node.lock의 버전이 PATH에 있어야 한다
set -eu

root="$(cd "$(dirname "$0")/../.." && pwd -P)"
build="$root/scripts/build-app.sh"
t="$(mktemp -d)"
port=3190
server=""
cleanup() {
	[ -z "$server" ] || kill "$server" 2>/dev/null || true
	rm -rf "$t"
}
trap cleanup EXIT
fail() {
	echo "FAIL $*" >&2
	[ ! -f "$t/server.log" ] || cat "$t/server.log" >&2
	exit 1
}
git init -q "$t"
mkdir -p "$t/apps" "$t/data" "$t/secrets"

echo "== new-app, build, contract"
"$root/scripts/new-app.sh" "$t/apps" notes server
app="$t/apps/notes"
# 템플릿의 make build와 같은 방법으로 build.env를 읽는다
(
	set -a
	# shellcheck source=/dev/null
	. "$app/build.env"
	set +a
	"$build" "$app/app" "$app/bundle"
) >"$t/build.log" 2>&1 || { cat "$t/build.log"; exit 1; }
grep 'build-app:' "$t/build.log"
"$root/scripts/app-manifest.sh" check "$app"
script="$(sed -n 's/^command = .*, "\(.*\)"\]$/\1/p' "$app/nimwake.toml")"
[ -f "$app/bundle/$script" ] || fail "the manifest runs $script, which the bundle does not have"

start() {
	(cd "$app/bundle" && exec env PORT="$port" HOSTNAME=127.0.0.1 NODE_ENV=production \
		NIMWAKE_DATA_DIR="$t/data" NIMWAKE_SECRETS_DIR="$t/secrets" node "$script") >"$t/server.log" 2>&1 &
	server=$!
	_i=0
	until curl -s -o /dev/null "http://127.0.0.1:$port/"; do
		_i=$((_i + 1))
		[ "$_i" -lt 75 ] || fail "the server did not start"
		sleep 0.2
	done
}
# SIGTERM → 0으로 끝난다
stop() {
	kill -TERM "$server"
	_code=0
	wait "$server" || _code=$?
	server=""
	[ "$_code" -eq 0 ] || fail "exit $_code on SIGTERM"
}
expect() { # CODE CURL-ARG…
	_want="$1"
	shift
	_got="$(curl -s -m 10 -o "$t/body" -w '%{http_code}' "$@")"
	[ "$_got" = "$_want" ] || fail "$* → $_got, want $_want: $(cat "$t/body")"
	echo "  $_got $(cat "$t/body")"
}
url="http://127.0.0.1:$port"
auth="Authorization: Bearer test-token"

echo "== answers, and stays closed without its secret"
start
expect 200 "$url/"
expect 503 -d '{"text":"a"}' "$url/notes"
stop

echo "== with the secret"
echo test-token >"$t/secrets/API_TOKEN"
start
expect 401 "$url/notes"
expect 401 -H "Authorization: Bearer wrong" "$url/notes"
expect 400 -H "$auth" -d 'not json' "$url/notes"
expect 201 -H "$auth" -d '{"text":"first"}' "$url/notes"

echo "== SIGTERM while a request is half sent — it still gets its answer"
{
	printf '{"text":'
	sleep 2
	printf '"slow"}'
} | curl -s -m 10 -o "$t/slow" -w '%{http_code}' -X POST -H "$auth" -T . "$url/notes" >"$t/slow.code" 2>/dev/null &
slow=$!
sleep 1
stop
wait "$slow" || fail "the request in flight was cut"
[ "$(cat "$t/slow.code")" = 201 ] || fail "the request in flight got $(cat "$t/slow.code")"
echo "  201 $(cat "$t/slow")"

echo "== the data is there after a restart"
start
expect 200 -H "$auth" "$url/notes"
for text in first slow; do
	grep -q "\"$text\"" "$t/body" || fail "note '$text' was lost: $(cat "$t/body")"
done
stop

echo "== broken bundles are refused, and the previous bundle stays"
# 의존성이 없는 앱 — 빌드 결과만 바꿔 본다
fake() { # NAME BUILD-SCRIPT MESSAGE
	_d="$t/$1"
	mkdir -p "$_d" "$t/out-$1"
	echo previous >"$t/out-$1/kept"
	printf '{ "name": "f", "private": true, "scripts": { "build": "%s" } }\n' "$2" >"$_d/package.json"
	printf '{ "name": "f", "lockfileVersion": 3, "requires": true, "packages": { "": { "name": "f" } } }\n' >"$_d/package-lock.json"
	if SERVER_DIR=dist NIMWAKE_AUDIT=off "$build" "$_d" "$t/out-$1" >"$t/build.log" 2>&1; then
		cat "$t/build.log"
		fail "$1 passed"
	fi
	grep -q "$3" "$t/build.log" || { cat "$t/build.log"; fail "$1: no '$3'"; }
	[ -f "$t/out-$1/kept" ] || fail "$1: the previous bundle is gone"
	echo "  $1: refused"
}
fake native 'mkdir -p dist/node_modules/x && echo 1 > dist/server.js && echo 1 > dist/node_modules/x/addon.node' 'node_modules/x/addon.node'
fake no-server 'mkdir -p dist && echo 1 > dist/main.js' 'no server.mjs or server.js in dist/'

echo "PASS server app"
