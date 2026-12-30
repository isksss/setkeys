#!/usr/bin/env bash
# GitHubに登録された公開鍵を、実行ユーザーの ~/.ssh/authorized_keys に同期する。
# 異常があれば authorized_keys を変更せずに終了する。
set -euo pipefail
umask 077
export LC_ALL=C

readonly BEGIN_MARK='# BEGIN setkeys'
readonly END_MARK='# END setkeys'
readonly KEY_PATTERN='^(ssh-ed25519|ssh-rsa|ecdsa-sha2-nistp(256|384|521)|sk-ssh-ed25519@openssh\.com|sk-ecdsa-sha2-nistp256@openssh\.com) [A-Za-z0-9+/]+=*( [[:print:]]*)?$'

die() {
  echo "ERROR: $*" >&2
  exit 1
}

[[ $# -eq 1 ]] || die "usage: ${0##*/} <github-user>"
readonly github_user=$1
[[ $github_user =~ ^[A-Za-z0-9][A-Za-z0-9_-]*$ ]] || die "invalid GitHub user name: $github_user"
# sudoがHOMEを引き継いだ場合に、他人のホームへ書き込むのを防ぐ。
[[ -O $HOME ]] || die "HOME ($HOME) is not owned by $(id -un)"

keys=$(curl -fsS --proto '=https' --connect-timeout 10 --max-time 30 --retry 3 \
  "https://github.com/$github_user.keys") || die "failed to fetch keys of $github_user"
[[ -n $keys ]] || die "$github_user has no keys on GitHub"

while IFS= read -r line; do
  [[ $line =~ $KEY_PATTERN ]] || die "unexpected line in GitHub response"
  ssh-keygen -l -f - <<<"$line" >/dev/null 2>&1 || die "invalid public key in GitHub response"
done <<<"$keys"

readonly ssh_dir=$HOME/.ssh
readonly auth_file=$ssh_dir/authorized_keys
mkdir -p "$ssh_dir"

exec 9<"$ssh_dir"
flock -w 60 9 || die "another setkeys process is running"

[[ ! -L $auth_file ]] || die "$auth_file is a symbolic link"
[[ ! -e $auth_file || -f $auth_file ]] || die "$auth_file is not a regular file"

# ロック取得後なので、残っている一時ファイルは強制終了した過去の実行のもの。
rm -f "$ssh_dir"/.authorized_keys.setkeys.*
tmp=$(mktemp "$ssh_dir/.authorized_keys.setkeys.XXXXXX")
trap 'rm -f "$tmp"' EXIT

current=/dev/null
[[ ! -e $auth_file ]] || current=$auth_file

# 管理ブロックをその場で置き換える。ブロックがなければ末尾に追加する。
KEYS=$keys awk -v begin="$BEGIN_MARK" -v end="$END_MARK" '
  function block() { print begin; print ENVIRON["KEYS"]; print end }
  $0 == begin { if (state != "") { bad = 1; exit }; state = "inside"; block(); next }
  $0 == end   { if (state != "inside") { bad = 1; exit }; state = "done"; next }
  state != "inside" { print }
  END {
    if (bad || state == "inside") exit 1
    if (state == "") block()
  }
' "$current" >"$tmp" || die "failed to rebuild $auth_file (check the setkeys markers)"

if cmp -s "$tmp" "$current"; then
  result="no change"
else
  chmod 600 "$tmp"
  mv -f "$tmp" "$auth_file"
  result="updated"
fi
echo "$result: $(wc -l <<<"$keys") key(s) of $github_user"

unmanaged=$(sed "/^$BEGIN_MARK\$/,/^$END_MARK\$/d; /^[[:space:]]*#/d" "$auth_file")
while read -r type blob _; do
  if [[ $unmanaged == *"$blob"* ]]; then
    echo "WARNING: a $type key is also listed outside the setkeys block;" \
      "removing it from GitHub will not revoke it: $(ssh-keygen -l -f - <<<"$type $blob")"
  fi
done <<<"$keys"
