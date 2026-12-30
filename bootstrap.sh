#!/usr/bin/env bash
# setkeys.sh を配置し、初回同期に成功したら実行ユーザーのcrontabに登録する。
# 何度実行してもcrontabの登録は1行に保たれる。
set -euo pipefail
export LC_ALL=C

readonly CRON_MARK='# managed by setkeys'

die() {
  echo "ERROR: $*" >&2
  exit 1
}

[[ $# -eq 1 ]] || die "usage: ${0##*/} <github-user>"
readonly github_user=$1
[[ -O $HOME ]] || die "HOME ($HOME) is not owned by $(id -un)"

for cmd in awk cmp crontab curl flock logger ssh-keygen; do
  command -v "$cmd" >/dev/null || die "required command not found: $cmd"
done

source_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
readonly target=$HOME/.local/bin/setkeys.sh
mkdir -p "${target%/*}"
install -m 755 "$source_dir/setkeys.sh" "$target"

# github_user の形式は setkeys.sh が検証するので、成功後はcrontabに安全に書ける。
"$target" "$github_user" || die "initial sync failed; crontab was not changed"

# crontabがない場合と、読み取りに失敗した場合を区別する。後者で上書きすると既存の登録が消える。
if ! existing=$(crontab -l 2>&1); then
  [[ $existing == *"no crontab for"* ]] || die "cannot read crontab: $existing"
  existing=
fi

# 分はホストとユーザーから決める。再実行で変わらず、サーバー間では分散する。
checksum=$(printf '%s' "$HOSTNAME:$(id -u)" | cksum)
minute=$((${checksum%% *} % 60))
# $HOME は cron が実行時に展開する。
entry="$minute * * * * \"\$HOME/.local/bin/setkeys.sh\" $github_user 2>&1 | logger -t setkeys $CRON_MARK"

{
  [[ -z $existing ]] || sed "/ $CRON_MARK\$/d" <<<"$existing"
  echo "$entry"
} | crontab -

echo "registered: $entry"
if command -v pgrep >/dev/null && ! pgrep -x 'cron|crond' >/dev/null; then
  echo "WARNING: cron daemon does not seem to be running" >&2
fi
