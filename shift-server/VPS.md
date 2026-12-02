# VPS に置く手順（複数の組織を預かる形）

さくらのVPS などに置いて、**複数の組織（お客さん）のデータを分けて預かる**ための手順です。
中身は、レンタルサーバー版と同じ PHP と MySQL です。違いは、管理コマンド `bin/admin.php` で、組織とお店を作ることです。

> **まだ本物のVPSでは動かしていません。** 私の環境（PHP 8.3、MariaDB 10.11、PHP内蔵サーバー）で、組織どうしが混ざらないことのテストまでを行いました。nginx の設定と、OS の設定は、手順の例です。最初の1台で、必ず通しで確かめてください。

## 1. サーバーの準備（Ubuntu 24.04 LTS を想定）
```bash
sudo apt update && sudo apt -y upgrade
sudo apt -y install nginx php8.3-fpm php8.3-mysql php8.3-mbstring mariadb-server certbot python3-certbot-nginx ufw unattended-upgrades
```
- **ファイアウォール**：SSH（22）と https（80/443）だけを開けます。
```bash
sudo ufw allow OpenSSH && sudo ufw allow 'Nginx Full' && sudo ufw enable
```
- **SSH**：パスワードでのログインをやめ、鍵だけにします（`/etc/ssh/sshd_config` の `PasswordAuthentication no`、`PermitRootLogin no`）。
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
`public/index.php` の `$appDir` は、`/var/www/shift/app` に書き換えます。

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
    location / { try_files /index.php$is_args$args =404; }
    location = /index.php {
        include snippets/fastcgi-php.conf;
        fastcgi_pass unix:/run/php/php8.3-fpm.sock;
        fastcgi_param SCRIPT_FILENAME $document_root/index.php;
        fastcgi_param HTTP_X_SHIFT_KEY $http_x_shift_key;
    }
}
```
```bash
sudo ln -s /etc/nginx/sites-available/shift /etc/nginx/sites-enabled/ && sudo nginx -t && sudo systemctl reload nginx
sudo certbot --nginx -d shift.example.jp
```
PHP の設定（`/etc/php/8.3/fpm/php.ini`）：`expose_php = Off`、`display_errors = Off`。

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
- **バックアップ**：毎日、データベースをダンプして、**別の場所**に保存します（例：`mysqldump shift | gzip` を、別サーバーかオブジェクトストレージへ）。**戻せることを、一度は実際に試してください。**
- **更新**：OS と PHP の更新は、自動更新に任せ、月に一度は、再起動が必要な更新が残っていないかを確認します。
- **ログ**：URL にトークンが入るため、`/var/log/nginx/` は、管理者だけが読める設定のままにします。ログは、一定期間で消します（logrotate）。
- **監視**：`/healthz` を、外部の死活監視（無料のものでよい）で見ます。
- **個人情報**：スタッフの表示名・希望・確定シフトを預かります。利用規約・プライバシーポリシーに書き、データの削除の依頼（`org:delete`）に応じられる手順を決めておきます。
