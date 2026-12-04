#!/bin/bash
# 週に1回、最新のバックアップの状態を、メールで知らせる。
# このメールが、ある月曜に届かなければ、VPS かバックアップに、何か起きている。
set -u
REMOTE="graydingo38@graydingo38.sakura.ne.jp"
FROM="graydingo38@graydingo38.sakura.ne.jp"
KEY=/root/.ssh/shift_backup
MAILFILE=/etc/shift-backup.mail
DIR=/var/backups/shift

[ -r "$MAILFILE" ] || exit 1
to=$(head -n1 "$MAILFILE")
latest=$(ls -t "$DIR"/shift-*.sql.gz.gpg 2>/dev/null | head -n1)
if [ -n "$latest" ]; then
  age_h=$(( ( $(date +%s) - $(stat -c %Y "$latest") ) / 3600 ))
  state="最新：$(basename "$latest")（$(stat -c %s "$latest") バイト、${age_h} 時間前）"
  [ "$age_h" -gt 36 ] && state="【古い】$state"
else
  state="【バックアップが見つかりません】"
fi
subject="シフトサーバー 週次レポート"
case "$state" in 【*) subject="【要確認】$subject";; esac
body="$state

直近のバックアップのログ：
$(journalctl -t shift-backup -n 5 --no-pager 2>/dev/null)

ディスク：$(df -h / | awk 'NR==2{print $3 " 使用 / " $2 "（" $5 "）"}')
稼働時間：$(uptime -p)
時刻：$(date '+%Y-%m-%d %H:%M:%S')"
subj="=?UTF-8?B?$(printf '%s' "$subject" | base64 -w0)?="
printf 'To: %s\nFrom: %s\nSubject: %s\nMIME-Version: 1.0\nContent-Type: text/plain; charset=UTF-8\nContent-Transfer-Encoding: 8bit\n\n%s\n' \
  "$to" "$FROM" "$subj" "$body" |
  timeout 60 ssh -4 -i "$KEY" -o IdentitiesOnly=yes -o BatchMode=yes -o ConnectTimeout=20 "$REMOTE" "/usr/sbin/sendmail -t" \
  || { logger -t shift-backup -p user.err "週次レポートを送れませんでした"; exit 1; }
