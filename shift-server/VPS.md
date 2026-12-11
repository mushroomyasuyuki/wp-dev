# VPS に置く手順（複数の組織を預かる形）

さくらのVPS などに置いて、**複数の組織（お客さん）のデータを分けて預かる**ための手順です。
中身は、レンタルサーバー版と同じ PHP と MySQL です。違いは、管理コマンド `bin/admin.php` で、組織とお店を作ることです。

> **動作確認の範囲**：さくらのVPS（Ubuntu 26.04 / nginx 1.28 / PHP 8.5 / MariaDB 11.8）で、https 経由のアプリ接続（「つながりました」）、バックアップの作成・別サーバーへの保管・復元までを、実際に確かめました。**確かめていないもの**：自動実行（cron）の翌日以降の動作、SSH の鍵のみログイン、バックアップ失敗時の通知、スタッフの申告リンクを使った通し操作。

## 1. サーバーの準備（Ubuntu LTS）
```bash
sudo apt update && sudo apt -y upgrade
sudo apt -y install nginx php-fpm php-mysql php-mbstring mariadb-server certbot python3-certbot-nginx ufw unattended-upgrades
```
- **ファイアウォール**：SSH（22）と https（80/443）だけを開けます。**さくらのVPSは、OS の ufw とは別に、コントロールパネルの「パケットフィルター」でも、TCP 22/80/443 を許可する必要があります**（忘れると、証明書の取得が「Timeout during connect」で失敗します）。
```bash
sudo ufw allow OpenSSH && sudo ufw allow 'Nginx Full' && sudo ufw enable
```
- **SSH**：パスワードでのログインをやめ、鍵だけにします。**手順**（入れなくならないよう、必ずこの順番で）：
  1. 手元のパソコンで、`ssh-keygen -t ed25519`（パスフレーズを付ける）
  2. `ssh-copy-id -i ~/.ssh/id_ed25519.pub ubuntu@（ドメイン）`
  3. 鍵だけで入れることを確認：`ssh -o PasswordAuthentication=no -o PreferredAuthentications=publickey ubuntu@（ドメイン） 'echo ok'`
  4. **今のログインを開いたまま**、`/etc/ssh/sshd_config.d/00-keyonly.conf` に `PasswordAuthentication no`、`KbdInteractiveAuthentication no`、`PermitRootLogin no` を書く（本体の設定ではなく、このディレクトリに置く。先に読んだ値が優先されるため、ファイル名は `00-` で始める）
  5. `sudo sshd -t && sudo sshd -T | grep -i passwordauth` で `no` を確認 → `sudo systemctl reload ssh`
  6. **別のタブ**で、パスワードでは拒否され、鍵では入れることを確認
  - 鍵を失った時は、さくらの VPS コントロールパネルの「コンソール」から入る（`ubuntu` のパスワードが必要）。
- **umask に注意**：作業中に `umask 077` を使った場合は、ファイルを置く前に `umask 022` に戻します（戻さないと、`/var/www/shift` が root 専用になり、nginx や PHP から読めません）。
- **自動更新**：`unattended-upgrades` を有効にします（セキュリティ更新が自動で入ります）。

## 2. データベース
```bash
sudo mysql_secure_installation
sudo mysql -e "CREATE DATABASE shift CHARACTER SET utf8mb4; CREATE USER 'shift'@'localhost' IDENTIFIED BY '（長いランダムなパスワード）'; GRANT ALL ON shift.* TO 'shift'@'localhost';"
```
- データベースは、このサーバーの中だけで使います（外から接続できない設定のまま）。

## 3. ファイルを置く
| このリポジトリ | サーバー | 見える？ |
|---|---|---|
| `public/` の中身 | `/var/www/shift/public/` | 見える |
| `app/`、`bin/` | `/var/www/shift/app/`、`/var/www/shift/bin/` | **見えない** |

`/var/www/shift/app/config.php` を、`config.sample.php` から作ります。`pepper` は、`openssl rand -hex 32` で作り、**一度決めたら変えません**。
```php
'db_dsn' => 'mysql:unix_socket=/run/mysqld/mysqld.sock;dbname=shift;charset=utf8mb4',
'multi_tenant' => true,
```
```bash
sudo chown -R root:www-data /var/www/shift/app && sudo chmod 750 /var/www/shift/app && sudo chmod 640 /var/www/shift/app/config.php
```
`public/index.php` は書き換えません。`app` の場所は、次の nginx 設定の `fastcgi_param SHIFT_APP_DIR` で渡します。

## 4. nginx
`/etc/nginx/sites-available/shift`（`shift.example.jp` は、自分のドメインに）：
```nginx
server {
    listen 80;
    server_name shift.example.jp;
    root /var/www/shift/public;
    client_max_body_size 512k;
    server_tokens off;

    location /assets/ { try_files $uri =404; expires 1h; }
    location ~ /\. { deny all; }
    location / { rewrite ^ /index.php last; }
    location = /index.php {
        include snippets/fastcgi-php.conf;
        fastcgi_pass unix:/run/php/php8.5-fpm.sock;   # 入れた PHP の版に合わせる（ls /run/php/）
        fastcgi_param SCRIPT_FILENAME $document_root/index.php;
        fastcgi_param SHIFT_APP_DIR /var/www/shift/app;
    }
}
```
```bash
sudo ln -s /etc/nginx/sites-available/shift /etc/nginx/sites-enabled/ && sudo nginx -t && sudo systemctl reload nginx
sudo certbot --nginx -d shift.example.jp
```
**注意**：`try_files /index.php …` と書くと、PHP が動かず、index.php の中身がそのまま返ります。必ず `rewrite ^ /index.php last;` を使います。
**証明書**：さくらの共有ドメイン（`*.vs.sakura.ne.jp`）は、Let's Encrypt の発行回数の上限に当たりやすいので、**自分のドメインのサブドメイン**（DNS の A レコードを VPS に向ける）を使います。
PHP の設定（`/etc/php/<版>/fpm/php.ini`）：`expose_php = Off`、`display_errors = Off`。

## 5. 組織とお店を作る
```bash
cd /var/www/shift && sudo -u www-data php bin/admin.php migrate
sudo -u www-data php bin/admin.php org:create "株式会社〇〇" --max-stores=3 --max-staff=50 --until=2027-03-31
sudo -u www-data php bin/admin.php store:add 1 "渋谷店"
```
`store:add` が出す **接続キー（43文字）は、そのときしか見られません**。安全な方法で、店長に渡してください（チャットに貼るなら、読んだら消してもらう）。

| コマンド | 内容 |
|---|---|
| `org:list` | 組織の一覧 |
| `org:update 1 --status=suspended` | 契約を止める（キーもリンクも使えなくなる。データは残る） |
| `org:update 1 --status=active --until=2027-03-31` | 再開・期限の更新 |
| `store:rotate 1` | 接続キーの作り直し（古いキーはすぐ無効） |
| `org:delete 1 --yes` | 組織と、お店・スタッフ・希望・シフトをすべて消す（元に戻せない） |

## 6. 確認
- `https://shift.example.jp/healthz` → `{"ok":true}`
- `/setup` は、複数組織モードでは使えません（404）。
- アプリの設定に、URL と接続キーを入れて「つなぐ」。

## 7. 運用
- **バックアップ**：下の「8. バックアップ」のとおりです。**戻せることを、一度は実際に試してください。**
- **更新**：OS と PHP の更新は、自動更新に任せ、月に一度は、再起動が必要な更新が残っていないかを確認します。
- **ログ**：URL にトークンが入るため、`/var/log/nginx/` は、管理者だけが読める設定のままにします。ログは、一定期間で消します（logrotate）。
- **監視**：`/healthz` を、外部の死活監視（無料のものでよい）で見ます。
- **個人情報**：スタッフの表示名・希望・確定シフトを預かります。利用規約・プライバシーポリシーに書き、データの削除の依頼（`org:delete`）に応じられる手順を決めておきます。

## 8. バックアップ（実際に使った構成）
毎日 3:17 に、`/usr/local/sbin/shift-backup.sh` を cron（`/etc/cron.d/shift-backup`）で実行します。
1. `mariadb-dump --single-transaction` → gzip → 中身の確認（`CREATE TABLE stores` があるか）
2. `gpg --symmetric`（AES256）で暗号化。**パスフレーズは `/root/.backup-pass`（root のみ読める）**
3. 3か所に保存：VPS の `/var/backups/shift`、パソコン取り込み用の `~/backups`、別のサーバー（レンタルサーバーの `shift-backup/`、scp）
4. 別サーバー側のサイズが一致するか確認し、古いもの（VPS 14日／取り込み用 30日／別サーバー 60日）を消す
5. 成功は `logger -t shift-backup` で記録（`journalctl -t shift-backup` で見る）

**別サーバーへの送り先の準備**：専用の ed25519 鍵を作り、送り先の `authorized_keys` に `from="VPSのIP"` を付けて登録します。送り先が FreeBSD などで csh の場合、リモートで実行するコマンドに `2>&1` は使えません。IPv6 でつながらない時は `-4` を付けます。

**失敗の通知**（`ops/` の2つの script）：
- `shift-backup-notify.sh`：cron がこれを呼び、中で `shift-backup.sh` を実行。**失敗したら**、別サーバーの `sendmail` 経由で、メールを送る。
- `shift-backup-report.sh`：毎週月曜 9:03 に、最新のバックアップの日付・ディスクの使用量を、メールで送る。**このメールが届かない週は、VPS かバックアップに異常がある**。
- 通知先は `/etc/shift-backup.mail`（1行、root だけが読める。**リポジトリには置かない**）。`/usr/local/sbin/` に置いて、`/etc/cron.d/shift-backup` を `17 3 * * * root …notify.sh` と `3 9 * * 1 root …report.sh` にする。
- 限界：VPS が止まった時、別サーバーにつながらない時は、失敗の通知が届かない（週次レポートが届かないことで、気づく）。

**復元テスト**（本番に触れない）：
```bash
sudo mariadb -e "CREATE DATABASE shiftrestore CHARACTER SET utf8mb4"
sudo bash -c 'zcat "$(ls -t /var/backups/shift/shift-*.sql.gz | head -1)" | mariadb shiftrestore'
# shift と shiftrestore の stores / staff / organizations の件数を比べる
sudo mariadb -e "DROP DATABASE shiftrestore"
```
**必ず保管するもの**（パスワード管理アプリなど、サーバーの外へ）：暗号化パスフレーズ、`config.php` の `pepper`、データベースのパスワード。**パスフレーズを失うと、バックアップは開けません。`pepper` を失うと、接続キーとスタッフのリンクが、すべて無効になります。**

## 9. 復旧の手順（サーバーが消えた場合）
1. 新しい VPS に、1〜4 を行う（`config.php` は、保管した `pepper` で作る）
2. 別サーバーから、最新の `shift-*.sql.gz.gpg` を取り出し、`gpg -d` で復号（パスフレーズが必要）
3. `zcat … | mariadb shift` で復元
4. ドメインの A レコードを、新しい IP に向ける


## 追加：月をまたぐ期間・お店の自動登録・90日の自動削除（v0.3.0）

アプリ v0.3.8 以降の、締め日（末日以外）と、自動連携のための機能です。

**入れ替えの手順**（先にバックアップ。`/usr/local/sbin/shift-backup.sh` を手で1回実行して、できあがりを確認）
1. 新しい `app/`、`bin/`、`public/` を置き換える（`config.php` は、そのまま残す）。
2. `php /var/www/shift/bin/admin.php migrate` を実行（テーブルに、最終接続日と、期間の開始日・終了日を足す。何度実行しても壊れない）。
3. 古いアプリ（v0.3.7 まで）は、これまでどおり動く（`startDate` を送らないと、ふつうの月として扱う）。

**お店の自動登録**（アプリが、はじめてスタッフにリンクを送るときに、同意を得て、自動でお店を作る）
1. 受け皿の組織を作る：`php bin/admin.php org:create "自動登録" --max-stores=1 --max-staff=100`（自動登録は、お店の数の上限を見ないので、1でよい）（出てきた組織IDを控える）
2. `config.php` に `'self_register_org_id' => （その組織ID）,` を足す。
3. 悪用の対策：同じIPからは、1日5件まで。全体では、1日300件まで（`self_register_per_day` で変えられる）。受け皿の組織を止める（`org:update <ID> --status=suspended`）と、新しい登録は止まる。
4. 作ったお店のキーは、サーバーに保存されない（ハッシュだけ）。キーは、アプリの端末の中だけにある。

**90日の自動削除**
- 店長のアプリが、90日つながらないお店は、スタッフ・希望・シフトも含めて、すべて消える。スタッフが1人もいないまま、14日たったお店も消える。
- `/etc/cron.d/shift-cleanup` に、`23 4 * * * www-data php /var/www/shift/bin/admin.php cleanup` を書く（1日1回）。実行ユーザーは、`config.php` を読める人にする。
- 消すだけで、元には戻せない。バックアップ（毎日）には、消す前のデータが残る。
- **確かめていないもの**：本番での cron の自動実行（テストでは、手でコマンドを実行して、消えることを確認）。

## 追加：スタッフのページでの打刻（GPS／QR）（v0.4.0）
1. バックアップ：`sudo cp -a /var/www/shift /var/www/shift.bak-0.3.0`
2. 新しいzipを展開して、`app/` `public/` `bin/` を上書き（config.php・.installed は触らない）。所有者は `chown -R www-data:www-data`。
3. `cd /var/www/shift && sudo -u www-data php bin/admin.php migrate`（stores に punch_* と qr_hash、punches テーブルが増えます。何度実行しても安全）
4. 設定ファイルの変更は、ありません。取り込み済みの打刻は、`cleanup`（毎日のcron）で3日後に消えます。

## 変更：QRコードのページに、スタッフの名前の一覧（v0.4.1）
- QRコードを読み込むと、そのお店のスタッフの表示名が並び、名前を押して打刻できる（GPSなし。専用リンクを先に開く必要はない）。
- 入れ替えは、v0.4.0 と同じ手順（`app/` `public/` `bin/` を上書き）。`migrate` は不要（テーブルの変更なし）。

## 変更：お店の名前を変えるAPI（v0.4.2）
- アプリ v0.7.0 で、お店の名前を変えると、スタッフのページ・QRのページの名前も変わる（`PUT /api/v1/store`）。
- 入れ替えは、v0.4.0 と同じ手順（`app/` `public/` `bin/` を上書き）。`migrate` は不要。

## 追加：勤怠の実績をスタッフのページに出す（v0.5.0）
- アプリ v0.8.0 が、日付・出勤・退勤・実働時間（直近1年分）を、月ごとに送る（`PUT /api/v1/attendance`）。スタッフは、自分のページで、自分の分だけ見られる（時給は、含まない）。
- 1年（366日）たった実績は、アプリからの送信のときと、`cleanup`（毎日の cron）で、消える。お店が90日つながらなければ、ほかのデータと一緒に、すべて消える。
- 入れ替え：バックアップ → `app/` `public/` `bin/` を上書き → **`php bin/admin.php migrate`**（`attendance` テーブルができる。何度実行しても安全）。

## 変更：スタッフのページ（v0.5.1）
- 出勤日の一覧は、はじめは折りたたまれる。過去の確定シフトへ、「前の月」「次の月」で移動できる（最大36か月分）。
- 入れ替え：バックアップ → `app/` `public/` `bin/` を上書きするだけ（`migrate` は不要）。

## 変更：打刻をすぐ表示・CSS の更新（v0.5.2）
- スタッフのページの勤怠の実績に、店長のアプリがまだ取り込んでいない打刻も出る（「店長の確認待ち」）。
- CSS の URL にバージョンを付け、更新後に古い CSS が残らないようにした。
- 入れ替え：バックアップ → `app/` `public/` `bin/` を上書きするだけ（`migrate` は不要）。

## 追加：月を消すAPI（v0.5.3）
- `DELETE /api/v1/periods/{id}`：アプリが、見本などの月を、サーバーから消すために使う。
- 入れ替え：バックアップ → `app/` `public/` `bin/` を上書きするだけ（`migrate` は不要）。

## 追加：希望の時間帯（v0.6.0）
- スタッフが、○・△の日に、出られる時間（終日・午前・午後・時間指定）を入れられる。アプリが取り込んで、自動作成に使う。
- お店の営業時間も、月の情報として預かる（時間を選ぶ範囲）。
- 入れ替え：バックアップ → `app/` `public/` `bin/` を上書き → **`php bin/admin.php migrate`**（`availability` と `periods` に列が増える。何度実行しても安全）。

## 追加：シフトの区切り（週・10日・日数指定）（v0.7.0）
- アプリ v0.11.0 で、1か月ごと以外（1週間・10日・15日など）の期間を作れる。スタッフのページには、「1/4〜1/10」のように期間の名前が出る（`periods.label`）。
- 入れ替え：バックアップ → `app/` `public/` `bin/` を上書き → **`php bin/admin.php migrate`**（`periods` に `label` 列が増える。何度実行しても安全）。
