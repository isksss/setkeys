#!/usr/bin/env bash
# 静的解析と、Debian系・RHEL系コンテナでのE2Eテストを並列に実行する。
set -euo pipefail
cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.."

lint() {
  docker run --rm -e LC_ALL=C.UTF-8 -v "$PWD:/mnt:ro" koalaman/shellcheck:stable \
    setkeys.sh bootstrap.sh test/run.sh test/e2e.sh
}
e2e() {
  local image=setkeys-test:${1%%:*}
  docker build -q --build-arg "BASE=$1" -t "$image" -f test/Dockerfile . >/dev/null &&
    # github.com をコンテナ内の偽サーバーに向ける。
    docker run --rm --init --add-host github.com:127.0.0.1 "$image"
}

logs=$(mktemp -d)
trap 'rm -rf "$logs"' EXIT
names=(shellcheck debian almalinux)
lint >"$logs/shellcheck" 2>&1 & pids=($!)
e2e debian:stable-slim >"$logs/debian" 2>&1 & pids+=($!)
e2e almalinux:9 >"$logs/almalinux" 2>&1 & pids+=($!)

status=0
for i in "${!names[@]}"; do
  result=PASS
  wait "${pids[$i]}" || { result=FAIL; status=1; }
  echo "== ${names[$i]}: $result"
  cat "$logs/${names[$i]}"
done
exit "$status"
