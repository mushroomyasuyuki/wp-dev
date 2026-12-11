<?php
declare(strict_types=1);

// 管理用コマンド（複数の組織を預かるモード用）。サーバーの中だけで使う。ウェブからは動かない。
//   php bin/admin.php migrate
//   php bin/admin.php org:create "組織名" [--max-stores=1] [--max-staff=100] [--until=2027-03-31] [--plan=standard]
//   php bin/admin.php org:list
//   php bin/admin.php org:update <組織ID> [--status=active|suspended] [--until=日付|none] [--max-stores=N] [--max-staff=N] [--plan=名前]
//   php bin/admin.php org:delete <組織ID> --yes
//   php bin/admin.php store:add <組織ID> "お店の名前"        接続キーを表示（このときだけ）
//   php bin/admin.php store:rotate <お店ID>                  接続キーを作り直す
//   php bin/admin.php store:delete <お店ID> --yes
//   php bin/admin.php cleanup                                90日つながっていないお店（と、スタッフのいない古いお店）を消す。毎日、cron で動かす

if (PHP_SAPI !== 'cli') {
    http_response_code(404);
    exit;
}

require dirname(__DIR__) . '/app/bootstrap.php';

use function ShiftServer\{cleanString, db, hashToken, newToken, nowSql};

$appDir = getenv('SHIFT_APP_DIR') ?: dirname(__DIR__) . '/app';
date_default_timezone_set(ShiftServer\TZ);
mb_internal_encoding('UTF-8');
ShiftServer\loadConfig($appDir);

function fail(string $msg): never
{
    fwrite(STDERR, "エラー: $msg\n");
    exit(1);
}

/** @return array{0:list<string>,1:array<string,string>} */
function parseArgs(array $argv): array
{
    $pos = [];
    $opt = [];
    foreach (array_slice($argv, 2) as $a) {
        if (preg_match('/^--([a-z-]+)(?:=(.*))?$/s', $a, $m)) {
            $opt[$m[1]] = $m[2] ?? '1';
        } else {
            $pos[] = $a;
        }
    }
    return [$pos, $opt];
}

function intOpt(array $opt, string $k, int $min, int $max): ?int
{
    if (!isset($opt[$k])) {
        return null;
    }
    if (!preg_match('/^\d{1,5}$/', $opt[$k]) || (int) $opt[$k] < $min || (int) $opt[$k] > $max) {
        fail("--$k は {$min}〜{$max} の整数にしてください。");
    }
    return (int) $opt[$k];
}

function dateOpt(string $v): ?string
{
    if ($v === 'none') {
        return null;
    }
    $d = DateTimeImmutable::createFromFormat('!Y-m-d', $v);
    if (!$d || $d->format('Y-m-d') !== $v) {
        fail('日付は 2027-03-31 の形で書いてください（期限なしは none）。');
    }
    return $v;
}

function requireOrg(int $id): array
{
    $st = db()->prepare('SELECT * FROM organizations WHERE id = ?');
    $st->execute([$id]);
    $o = $st->fetch();
    return $o ?: fail("組織 $id が見つかりません。");
}

$cmd = $argv[1] ?? '';
[$pos, $opt] = parseArgs($argv);
$pdo = db();

switch ($cmd) {
    case 'migrate':
        ShiftServer\createSchema($appDir);
        foreach (array_filter(array_map('trim', explode(';', (string) preg_replace('/^\s*--.*$/m', '', (string) file_get_contents($appDir . '/schema-multi.sql')))) ) as $stmt) {
            $pdo->exec($stmt);
        }
        $has = $pdo->query("SELECT COUNT(*) FROM information_schema.COLUMNS WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'stores' AND COLUMN_NAME = 'org_id'")->fetchColumn();
        if ((int) $has === 0) {
            $pdo->exec('ALTER TABLE stores ADD COLUMN org_id INT UNSIGNED NULL AFTER id');
            $pdo->exec('ALTER TABLE stores ADD KEY ix_stores_org (org_id)');
            $pdo->exec('ALTER TABLE stores ADD CONSTRAINT fk_stores_org FOREIGN KEY (org_id) REFERENCES organizations(id) ON DELETE CASCADE');
        }
        foreach ([['stores', 'last_seen_at', 'ALTER TABLE stores ADD COLUMN last_seen_at DATETIME NULL AFTER created_at'],
                  ['stores', 'punch_lat', 'ALTER TABLE stores ADD COLUMN punch_lat DOUBLE NULL'],
                  ['stores', 'punch_lng', 'ALTER TABLE stores ADD COLUMN punch_lng DOUBLE NULL'],
                  ['stores', 'punch_radius', 'ALTER TABLE stores ADD COLUMN punch_radius SMALLINT UNSIGNED NULL'],
                  ['stores', 'qr_hash', 'ALTER TABLE stores ADD COLUMN qr_hash CHAR(64) NULL'],
                  ['periods', 'start_date', 'ALTER TABLE periods ADD COLUMN start_date DATE NULL AFTER month'],
                  ['periods', 'end_date', 'ALTER TABLE periods ADD COLUMN end_date DATE NULL AFTER start_date'],
                  ['periods', 'label', 'ALTER TABLE periods ADD COLUMN label VARCHAR(30) NULL'],
                  ['periods', 'open_min', 'ALTER TABLE periods ADD COLUMN open_min SMALLINT UNSIGNED NULL'],
                  ['periods', 'close_min', 'ALTER TABLE periods ADD COLUMN close_min SMALLINT UNSIGNED NULL'],
                  ['availability', 'from_min', 'ALTER TABLE availability ADD COLUMN from_min SMALLINT UNSIGNED NULL'],
                  ['availability', 'to_min', 'ALTER TABLE availability ADD COLUMN to_min SMALLINT UNSIGNED NULL']] as [$tbl, $col, $ddl]) {
            $c = $pdo->prepare('SELECT COUNT(*) FROM information_schema.COLUMNS WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = ? AND COLUMN_NAME = ?');
            $c->execute([$tbl, $col]);
            if ((int) $c->fetchColumn() === 0) {
                $pdo->exec($ddl);
            }
        }
        echo "テーブルを用意しました。config.php に 'multi_tenant' => true を入れてください。\n";
        break;

    case 'org:create':
        $name = cleanString($pos[0] ?? '', 60);
        if ($name === '') {
            fail('組織名を指定してください。');
        }
        $ms = intOpt($opt, 'max-stores', 1, 5) ?? 1;
        $mf = intOpt($opt, 'max-staff', 1, 100) ?? 100;
        $until = isset($opt['until']) ? dateOpt($opt['until']) : null;
        $plan = cleanString($opt['plan'] ?? 'standard', 20) ?: 'standard';
        $pdo->prepare('INSERT INTO organizations (name, status, plan, max_stores, max_staff, valid_until, created_at) VALUES (?, ?, ?, ?, ?, ?, ?)')
            ->execute([$name, 'active', $plan, $ms, $mf, $until, nowSql()]);
        echo '組織を作りました。ID: ' . $pdo->lastInsertId() . "\n";
        break;

    case 'org:list':
        $rows = $pdo->query('SELECT o.*, (SELECT COUNT(*) FROM stores s WHERE s.org_id = o.id) AS stores FROM organizations o ORDER BY o.id')->fetchAll();
        foreach ($rows as $o) {
            printf("#%d %s  状態=%s プラン=%s 店=%d/%d スタッフ上限=%d 期限=%s\n", $o['id'], $o['name'], $o['status'], $o['plan'], $o['stores'], $o['max_stores'], $o['max_staff'], $o['valid_until'] ?? 'なし');
        }
        if (!$rows) {
            echo "組織はありません。\n";
        }
        break;

    case 'org:update':
        $o = requireOrg((int) ($pos[0] ?? 0));
        $set = [];
        $args = [];
        if (isset($opt['status'])) {
            if (!in_array($opt['status'], ['active', 'suspended'], true)) {
                fail('--status は active か suspended にしてください。');
            }
            $set[] = 'status = ?';
            $args[] = $opt['status'];
        }
        if (isset($opt['until'])) {
            $set[] = 'valid_until = ?';
            $args[] = dateOpt($opt['until']);
        }
        if (($v = intOpt($opt, 'max-stores', 1, 5)) !== null) {
            $set[] = 'max_stores = ?';
            $args[] = $v;
        }
        if (($v = intOpt($opt, 'max-staff', 1, 100)) !== null) {
            $set[] = 'max_staff = ?';
            $args[] = $v;
        }
        if (isset($opt['plan'])) {
            $set[] = 'plan = ?';
            $args[] = cleanString($opt['plan'], 20);
        }
        if (!$set) {
            fail('変える項目を指定してください。');
        }
        $args[] = (int) $o['id'];
        $pdo->prepare('UPDATE organizations SET ' . implode(', ', $set) . ' WHERE id = ?')->execute($args);
        echo "更新しました。\n";
        break;

    case 'org:delete':
        $o = requireOrg((int) ($pos[0] ?? 0));
        if (!isset($opt['yes'])) {
            fail("組織 {$o['name']} と、そのお店・スタッフ・希望・シフトをすべて消します。元に戻せません。--yes を付けてください。");
        }
        $pdo->prepare('DELETE FROM organizations WHERE id = ?')->execute([(int) $o['id']]);
        echo "組織と、そのデータを消しました。\n";
        break;

    case 'store:add':
        $o = requireOrg((int) ($pos[0] ?? 0));
        $name = cleanString($pos[1] ?? '', 60);
        if ($name === '') {
            fail('お店の名前を指定してください。');
        }
        $pdo->beginTransaction();
        $cnt = $pdo->prepare('SELECT COUNT(*) FROM stores WHERE org_id = ? FOR UPDATE');
        $cnt->execute([(int) $o['id']]);
        if ((int) $cnt->fetchColumn() >= (int) $o['max_stores']) {
            $pdo->rollBack();
            fail('この組織は、お店の数の上限に達しています。');
        }
        $key = newToken();
        $pdo->prepare('INSERT INTO stores (org_id, name, key_hash, created_at) VALUES (?, ?, ?, ?)')
            ->execute([(int) $o['id'], $name, hashToken($key), nowSql()]);
        $id = $pdo->lastInsertId();
        $pdo->commit();
        echo "お店を作りました。ID: $id\n接続キー（このときだけ表示されます。安全な方法で、店長に渡してください）:\n$key\n";
        break;

    case 'store:rotate':
        $id = (int) ($pos[0] ?? 0);
        $key = newToken();
        $st = $pdo->prepare('UPDATE stores SET key_hash = ? WHERE id = ?');
        $st->execute([hashToken($key), $id]);
        $chk = $pdo->prepare('SELECT COUNT(*) FROM stores WHERE id = ?');
        $chk->execute([$id]);
        if ((int) $chk->fetchColumn() === 0) {
            fail("お店 $id が見つかりません。");
        }
        echo "新しい接続キー（古いキーは、すぐ使えなくなります）:\n$key\n";
        break;

    case 'cleanup':
        $n = ShiftServer\purgeInactiveStores();
        $m = ShiftServer\purgePulledPunches();
        $a = ShiftServer\purgeOldAttendance();
        echo "つながっていないお店を $n 件、取り込み済みの打刻を $m 件、1年たった勤怠の実績を $a 件、消しました。\n";
        break;

    case 'store:delete':
        $id = (int) ($pos[0] ?? 0);
        if (!isset($opt['yes'])) {
            fail('お店と、そのスタッフ・希望・シフトをすべて消します。元に戻せません。--yes を付けてください。');
        }
        $pdo->prepare('DELETE FROM stores WHERE id = ?')->execute([$id]);
        echo "お店のデータを消しました。\n";
        break;

    default:
        fwrite(STDERR, "使い方は、このファイルの先頭のコメントを見てください。\n");
        exit(2);
}
