#!/usr/bin/env bash
# コンテナ内でrootとして実行する。本物のsshdとcronに対して挙動を確認する。
set -euo pipefail

readonly AUTH=/home/alice/.ssh/authorized_keys
readonly BIN=/home/alice/.local/bin/setkeys.sh

ok() { echo "ok: $*"; }
fail() {
  echo "FAIL: $*" >&2
  exit 1
}
as_alice() { runuser -u alice -- env HOME=/home/alice "$@"; }
serve() {
  echo "$1" >/tmp/status
  cat >/tmp/keys
}
can_login() {
  ssh -i "/tmp/$1" -o IdentitiesOnly=yes -o BatchMode=yes -o StrictHostKeyChecking=no \
    -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR alice@127.0.0.1 true 2>/dev/null
}
must_login() { can_login "$1" || fail "$1 should be able to log in"; }
must_not_login() { ! can_login "$1" || fail "$1 should not be able to log in"; }
# 同期が失敗し、authorized_keysが1バイトも変わらないことを確認する。
must_reject() {
  local before after
  before=$(cksum "$AUTH")
  if as_alice "$BIN" "${2:-octo}" >/tmp/out 2>&1; then fail "$1: should have failed"; fi
  after=$(cksum "$AUTH")
  [[ $before == "$after" ]] || fail "$1: authorized_keys changed"
  [[ -z $(find /home/alice/.ssh -name '.authorized_keys.*') ]] || fail "$1: temporary file left"
  ok "rejected: $1 ($(tail -n1 /tmp/out))"
}

openssl req -x509 -newkey rsa:2048 -nodes -days 1 -subj /CN=github.com \
  -addext subjectAltName=DNS:github.com -keyout /tmp/tls.key -out /tmp/tls.crt 2>/dev/null
if command -v update-ca-certificates >/dev/null; then
  cp /tmp/tls.crt /usr/local/share/ca-certificates/fake.crt && update-ca-certificates >/dev/null 2>&1
else
  cp /tmp/tls.crt /etc/pki/ca-trust/source/anchors/fake.crt && update-ca-trust
fi
for k in manual one two three; do ssh-keygen -q -t ed25519 -N '' -C '' -f "/tmp/$k"; done
useradd -m -s /bin/bash alice
usermod -p '*' alice
ssh-keygen -A >/dev/null
mkdir -p /run/sshd
rm -f /run/nologin
"$(command -v sshd)"
serve 200 </tmp/one.pub
python3 /src/test/fake_services.py 2>/dev/null &
for _ in {1..50}; do curl -fs https://github.com/octo.keys >/dev/null && break; sleep 0.1; done

# --- 初回同期に失敗したらcronに登録しない
if as_alice /src/bootstrap.sh nobody >/dev/null 2>&1; then fail "unknown user accepted"; fi
if as_alice crontab -l >/dev/null 2>&1; then fail "crontab registered after failed sync"; fi
ok "bootstrap does not register cron when the first sync fails"

# --- ~/.sshがない状態からのbootstrap
echo '5 4 * * * /bin/true # mine' | as_alice crontab -
as_alice /src/bootstrap.sh octo >/dev/null 2>/tmp/err
grep -q 'cron daemon' /tmp/err || fail "no warning about stopped cron"
must_login one
[[ $(stat -c %a "$AUTH") == 600 && $(stat -c %a "${AUTH%/*}") == 700 ]] || fail "permissions"
ok "bootstrap from scratch enables login"
first=$(as_alice crontab -l)
as_alice /src/bootstrap.sh octo >/dev/null 2>&1
[[ $(as_alice crontab -l) == "$first" ]] || fail "crontab changed on second bootstrap"
[[ $(grep -c 'managed by setkeys' <<<"$first") == 1 ]] || fail "cron entry count"
grep -qF '/bin/true # mine' <<<"$first" || fail "existing cron entry lost"
ok "bootstrap is idempotent and keeps existing cron entries"

# --- 手動の鍵（末尾改行なし）を残したまま追加・削除
{ cat "$AUTH"; printf '%s' "$(cat /tmp/manual.pub)"; } >/tmp/new && cat /tmp/new >"$AUTH"
cat /tmp/one.pub /tmp/two.pub | serve 200
as_alice "$BIN" octo >/dev/null
must_login one; must_login two; must_login manual
serve 200 </tmp/two.pub
as_alice "$BIN" octo >/dev/null
must_not_login one; must_login two; must_login manual
ok "keys are added and revoked; manual key survives"

inode=$(stat -c %i "$AUTH")
[[ $(as_alice "$BIN" octo) == "no change"* ]] || fail "should report no change"
[[ $(stat -c %i "$AUTH") == "$inode" ]] || fail "file rewritten without a change"
ok "no rewrite when nothing changed"

cp -p "$AUTH" /tmp/backup
cat /tmp/two.pub >>"$AUTH"
[[ $(as_alice "$BIN" octo) == *WARNING* ]] || fail "duplicate key not reported"
cp -p /tmp/backup "$AUTH"
[[ $(as_alice "$BIN" octo) != *WARNING* ]] || fail "false duplicate warning"
ok "warns about a key that is also outside the block"

# --- 異常系
: | serve 200;                                             must_reject "empty response"
serve 404 </tmp/one.pub;                                   must_reject "HTTP 404"
echo '<html>oops</html>' | serve 200;                      must_reject "HTML body"
{ cat /tmp/one.pub; echo 'ssh-ed25519 AAAA'; } | serve 200; must_reject "corrupt key among valid ones"
sed 's/^/command="id" /' /tmp/one.pub | serve 200;         must_reject "key with options"
serve 200 </tmp/one.pub
must_reject "bad user name" '../evil'
for marks in '# BEGIN setkeys' '# END setkeys'; do
  { cat /tmp/backup; echo "$marks"; } >"$AUTH"
  must_reject "extra marker '$marks'"
done
sed '/^# END setkeys$/d' /tmp/backup >"$AUTH";             must_reject "missing END marker"
cp -p /tmp/backup "$AUTH"
mv "$AUTH" "$AUTH.real" && ln -s "$AUTH.real" "$AUTH";     must_reject "symbolic link"
rm "$AUTH" && mv "$AUTH.real" "$AUTH"
if HOME=/home/alice "$BIN" octo >/dev/null 2>&1; then fail "root wrote into alice's home"; fi
ok "rejected: HOME owned by another user"
must_login two; must_login manual

# --- 登録された行を毎分実行に変え、本物のcronに実行させる
serve 200 </tmp/three.pub
as_alice crontab -l | sed -E '/managed by setkeys$/s/^[0-9]+ /* /' | as_alice crontab -
"$(command -v cron || command -v crond)"
for _ in {1..75}; do can_login three && break; sleep 1; done
must_login three; must_not_login two; must_login manual
sleep 1
grep -q 'setkeys.*updated: 1 key' /tmp/syslog || fail "nothing in syslog"
ok "cron runs the registered entry and logs to syslog"

echo "ALL PASSED"
