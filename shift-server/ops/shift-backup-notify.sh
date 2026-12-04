#!/bin/bash
# バックアップを実行し、失敗したら、レンタルサーバー経由でメールを送る。
# 通知先は /etc/shift-backup.mail（1行。root だけが読める）。リポジトリには、アドレスを置かない。
# cron は、shift-backup.sh の代わりに、これを呼ぶ。
set -u
REMOTE="graydingo38@graydingo38.sakura.ne.jp"
FROM="graydingo38@graydingo38.sakura.ne.jp"
KEY=/root/.ssh/shift_backup
MAILFILE=/etc/shift-backup.mail

send_mail() { # $1=件名  $2=本文
  local to subj
  [ -r "$MAILFILE" ] || { logger -t shift-backup -p user.err "通知先ファイルがありません"; return 1; }
  to=$(head -n1 "$MAILFILE")
  subj="=?UTF-8?B?$(printf '%s' "$1" | base64 -w0)?="
  printf 'To: %s\nFrom: %s\nSubject: %s\nMIME-Version: 1.0\nContent-Type: text/plain; charset=UTF-8\nContent-Transfer-Encoding: 8bit\n\n%s\n' \
    "$to" "$FROM" "$subj" "$2" |
    timeout 60 ssh -4 -i "$KEY" -o IdentitiesOnly=yes -o BatchMode=yes -o ConnectTimeout=20 "$REMOTE" "/usr/sbin/sendmail -t"
}

/usr/local/sbin/shift-backup.sh
rc=$?
if [ "$rc" -ne 0 ]; then
  logger -t shift-backup -p user.err "FAILED rc=$rc"
  body="シフトサーバーのバックアップが、失敗しました（終了コード $rc）。
時刻：$(date '+%Y-%m-%d %H:%M:%S')

VPS に入って、次を確認してください。
  sudo journalctl -t shift-backup --since yesterday --no-pager | tail -20
  ls -l ~/backups/

最近のログ：
$(journalctl -t shift-backup -n 8 --no-pager 2>/dev/null)"
  send_mail "【要確認】シフトサーバーのバックアップが失敗しました" "$body" || logger -t shift-backup -p user.err "通知メールも送れませんでした"
fi
exit "$rc"
