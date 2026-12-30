# setkeys

GitHubのキーを定期的にチェックして、Linuxのログインキーを更新する。

`https://github.com/<user>.keys` の公開鍵を、1時間ごとに `~/.ssh/authorized_keys` へ同期します。

## 使い方

ログイン対象のユーザーで実行します。rootは不要です。

```bash
git clone https://github.com/isksss/setkeys.git
cd setkeys
./bootstrap.sh <github-user>
```

`bootstrap.sh` は `setkeys.sh` を `~/.local/bin` に配置して一度実行し、成功した場合だけcrontabに登録します。更新時やGitHubユーザー名の変更時は、もう一度実行してください。

**初回は、今のSSH接続を閉じる前に、別の端末からログインできることを確認してください。**

必要なコマンドは `awk` `cmp` `crontab` `curl` `flock` `logger` `ssh-keygen` です。cronデーモンが起動している必要があります。

## 動作

`authorized_keys` のうち、次の行に挟まれた部分だけを書き換えます。それ以外の行は残ります。

```
# BEGIN setkeys
ssh-ed25519 AAAA...
# END setkeys
```

次の場合は `authorized_keys` を変更せず、エラーで終了します。

- 取得に失敗した、または応答が空だった
- 公開鍵として正しくない行が1行でもあった
- 上記のマーカー行が壊れている
- `authorized_keys` がシンボリックリンクである

結果はsyslogに `setkeys` タグで記録されます。

```bash
journalctl -t setkeys
```

## 注意

- **GitHubアカウントがサーバーの入口になります。** 乗っ取られるとサーバーへのログインも許します。GitHubで2要素認証を有効にしてください。
- **GitHubのユーザー名を変えるときは、先に全サーバーのcronを止めてください。** 旧名を他人が取得すると、その人の鍵が登録されます。
- **GitHubの鍵をすべて消しても、サーバーの鍵は消えません。** 空の応答を無視するためです。全失効は `authorized_keys` を手で編集してください。
- **マーカーの外にある鍵は、GitHubから消しても有効なままです。** 同じ鍵が両方にあると警告が出ます。
- 復旧用に、GitHubに依存しない鍵をマーカーの外に1つ残すことを勧めます。
- sshdの `AuthorizedKeysFile` を既定の場所から変更している環境には対応していません。

## 停止

```bash
crontab -l | sed '/ # managed by setkeys$/d' | crontab -
rm ~/.local/bin/setkeys.sh
```

同期済みの鍵は `authorized_keys` に残ります。不要ならマーカーごと削除してください。

## テスト

Dockerが必要です。

```bash
test/run.sh
```
