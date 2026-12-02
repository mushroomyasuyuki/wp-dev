<?php
declare(strict_types=1);

// 店長のアプリから使うAPI（接続キーで認証）。

namespace ShiftServer;

/** @return array{id:int,name:string,maxStaff:?int} */
function authenticateManager(): array
{
    $ip = clientIp();
    // まちがったキーでの試行を、IPごとに制限する（総当たり対策）。
    if (rateLimited('mgr-fail-check:' . $ip, 120, 600)) {
        throw new HttpError(429, 'しばらくしてから、もう一度お試しください。', 'rate_limited');
    }
    // さくらのレンタルサーバー（CGI版PHP）などでは、Authorization ヘッダーがPHPに届かないことがある。
    // そのため、アプリは同じキーを X-Shift-Key にも入れて送る。どちらか届いたほうを使う。
    $hdr = (string) ($_SERVER['HTTP_AUTHORIZATION'] ?? $_SERVER['REDIRECT_HTTP_AUTHORIZATION'] ?? '');
    $alt = (string) ($_SERVER['HTTP_X_SHIFT_KEY'] ?? '');
    if (!preg_match('/^Bearer ([A-Za-z0-9_-]{43})$/', $hdr, $m) && !(preg_match('/^([A-Za-z0-9_-]{43})$/', $alt, $m2) && ($m = [1 => $m2[1]]))) {
        rateLimited('mgr-fail:' . $ip, 1000, 600);
        throw new HttpError(401, '接続キーがありません。', 'unauthorized');
    }
    if (multiTenant()) {
        $st = db()->prepare('SELECT s.id, s.name, s.key_hash, s.org_id, o.status AS org_status, o.valid_until, o.max_staff
                             FROM stores s LEFT JOIN organizations o ON o.id = s.org_id WHERE s.key_hash = ?');
    } else {
        $st = db()->prepare('SELECT id, name, key_hash FROM stores WHERE key_hash = ?');
    }
    $st->execute([hashToken($m[1])]);
    $row = $st->fetch();
    if (!$row || !hash_equals((string) $row['key_hash'], hashToken($m[1]))) {
        if (rateLimited('mgr-fail:' . $ip, 20, 600)) {
            throw new HttpError(429, 'しばらくしてから、もう一度お試しください。', 'rate_limited');
        }
        throw new HttpError(401, '接続キーがちがいます。', 'unauthorized');
    }
    $maxStaff = null;
    if (multiTenant()) {
        // 正しいキーでも、契約が止まっている組織は使えない（キーの試行失敗には数えない）。
        if (!orgIsActive($row)) {
            throw new HttpError(403, 'ご契約が有効ではありません。組織の管理者に確認してください。', 'subscription_inactive');
        }
        $maxStaff = (int) $row['max_staff'];
    }
    return ['id' => (int) $row['id'], 'name' => (string) $row['name'], 'maxStaff' => $maxStaff];
}

/** @param array<string,mixed> $store */
function handleManager(string $method, string $path): never
{
    $store = authenticateManager();
    $sid = $store['id'];

    // 接続の確認
    if ($method === 'POST' && $path === '/api/v1/connect') {
        json(200, ['ok' => true, 'storeName' => $store['name'], 'serverTime' => now()->format(DATE_ATOM)]);
    }

    // スタッフの登録・更新。新しいスタッフには、専用リンクのトークンを一度だけ返す。
    if ($method === 'PUT' && $path === '/api/v1/staff') {
        $body = readJsonBody();
        $list = $body['staff'] ?? null;
        if (!is_array($list) || count($list) > 100) {
            throw new HttpError(400, 'スタッフの一覧が正しくありません。', 'bad_request');
        }
        $pdo = db();
        $tokens = [];
        $pdo->beginTransaction();
        try {
            $seen = [];
            foreach ($list as $s) {
                if (!is_array($s) || !isValidExtId($s['id'] ?? null)) {
                    throw new HttpError(400, 'スタッフのIDが正しくありません。', 'bad_request');
                }
                $ext = (string) $s['id'];
                if (isset($seen[$ext])) {
                    throw new HttpError(400, 'スタッフのIDが重なっています。', 'bad_request');
                }
                $seen[$ext] = true;
                $name = cleanString($s['name'] ?? '', 20);
                if ($name === '') {
                    throw new HttpError(400, 'スタッフの名前が空です。', 'bad_request');
                }
                $active = !empty($s['active']) ? 1 : 0;
                $st = $pdo->prepare('SELECT id, revoked_at FROM staff WHERE store_id = ? AND ext_id = ?');
                $st->execute([$sid, $ext]);
                $cur = $st->fetch();
                if ($cur) {
                    $pdo->prepare('UPDATE staff SET name = ?, active = ? WHERE id = ?')->execute([$name, $active, $cur['id']]);
                } else {
                    $token = newToken();
                    $pdo->prepare('INSERT INTO staff (store_id, ext_id, name, token_hash, active, created_at) VALUES (?, ?, ?, ?, ?, ?)')
                        ->execute([$sid, $ext, $name, hashToken($token), $active, nowSql()]);
                    $tokens[$ext] = $token;
                }
            }
            if ($store['maxStaff'] !== null) {
                $cnt = $pdo->prepare('SELECT COUNT(*) FROM staff WHERE store_id = ? AND active = 1');
                $cnt->execute([$sid]);
                if ((int) $cnt->fetchColumn() > $store['maxStaff']) {
                    throw new HttpError(403, 'ご契約のスタッフ数の上限を超えます。', 'limit_exceeded');
                }
            }
            $pdo->commit();
        } catch (\Throwable $e) {
            $pdo->rollBack();
            throw $e;
        }
        json(200, ['ok' => true, 'tokens' => (object) $tokens]);
    }

    // スタッフの専用リンクの作り直し（古いリンクはすぐに使えなくなる）
    if ($method === 'POST' && preg_match('#^/api/v1/staff/([A-Za-z0-9_-]{1,40})/token$#', $path, $m)) {
        $token = newToken();
        $st = db()->prepare('UPDATE staff SET token_hash = ?, revoked_at = NULL WHERE store_id = ? AND ext_id = ?');
        $st->execute([hashToken($token), $sid, $m[1]]);
        if ($st->rowCount() < 1) {
            throw new HttpError(404, 'スタッフが見つかりません。', 'not_found');
        }
        json(200, ['ok' => true, 'token' => $token]);
    }

    // スタッフの削除（専用リンクも使えなくなる。希望などのデータも消える）
    if ($method === 'DELETE' && preg_match('#^/api/v1/staff/([A-Za-z0-9_-]{1,40})$#', $path, $m)) {
        db()->prepare('DELETE FROM staff WHERE store_id = ? AND ext_id = ?')->execute([$sid, $m[1]]);
        json(200, ['ok' => true]);
    }

    // 月（期）の登録・更新：スタッフのページに出す、月の情報
    if ($method === 'PUT' && preg_match('#^/api/v1/periods/([A-Za-z0-9_-]{1,40})$#', $path, $m)) {
        $b = readJsonBody();
        $year = (int) ($b['year'] ?? 0);
        $month = (int) ($b['month'] ?? 0);
        $status = (string) ($b['status'] ?? '');
        if ($year < 2020 || $year > 2100 || $month < 1 || $month > 12 || !in_array($status, ['collecting', 'draft', 'published'], true)) {
            throw new HttpError(400, '月の情報が正しくありません。', 'bad_request');
        }
        $dim = daysInMonth($year, $month);
        $days = [];
        $in = $b['days'] ?? null;
        if (!is_array($in) || count($in) > 31) {
            throw new HttpError(400, '日ごとの情報が正しくありません。', 'bad_request');
        }
        foreach ($in as $d) {
            $n = (int) ($d['d'] ?? 0);
            if (!is_array($d) || $n < 1 || $n > $dim) {
                throw new HttpError(400, '日ごとの情報が正しくありません。', 'bad_request');
            }
            $days[$n] = ['d' => $n, 'closed' => !empty($d['closed']), 'holiday' => ($hn = cleanString($d['holiday'] ?? '', 12)) === '' ? null : $hn];
        }
        ksort($days);
        $deadline = null;
        if (isset($b['deadline']) && $b['deadline'] !== null && $b['deadline'] !== '') {
            $dt = \DateTimeImmutable::createFromFormat('!Y-m-d', (string) $b['deadline']);
            if (!$dt || $dt->format('Y-m-d') !== $b['deadline']) {
                throw new HttpError(400, '締切の日付が正しくありません。', 'bad_request');
            }
            $deadline = $dt->format('Y-m-d');
        }
        $allowAll = !empty($b['allowViewAll']) ? 1 : 0;
        db()->prepare('INSERT INTO periods (store_id, ext_id, year, month, status, deadline, days_json, allow_view_all, updated_at)
                       VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
                       ON DUPLICATE KEY UPDATE year = VALUES(year), month = VALUES(month), status = VALUES(status), deadline = VALUES(deadline),
                         days_json = VALUES(days_json), allow_view_all = VALUES(allow_view_all), updated_at = VALUES(updated_at)')
            ->execute([$sid, $m[1], $year, $month, $status, $deadline, json_encode(array_values($days), JSON_UNESCAPED_UNICODE), $allowAll, nowSql()]);
        if ($status !== 'published') {
            db()->prepare('UPDATE periods SET schedule_json = NULL, published_at = NULL WHERE store_id = ? AND ext_id = ?')->execute([$sid, $m[1]]);
        }
        json(200, ['ok' => true]);
    }

    // スタッフが出した希望の取り込み
    if ($method === 'GET' && preg_match('#^/api/v1/periods/([A-Za-z0-9_-]{1,40})/availability$#', $path, $m)) {
        $p = findPeriod($sid, $m[1]);
        $pdo = db();
        $subs = $pdo->prepare('SELECT st.ext_id, s.note, s.submitted_at FROM submissions s JOIN staff st ON st.id = s.staff_id WHERE s.period_id = ?');
        $subs->execute([$p['id']]);
        $out = [];
        foreach ($subs->fetchAll() as $row) {
            $out[$row['ext_id']] = ['staff' => $row['ext_id'], 'note' => $row['note'], 'submittedAt' => $row['submitted_at'], 'days' => []];
        }
        $av = $pdo->prepare('SELECT st.ext_id, a.day, a.value FROM availability a JOIN staff st ON st.id = a.staff_id WHERE a.period_id = ?');
        $av->execute([$p['id']]);
        foreach ($av->fetchAll() as $row) {
            if (isset($out[$row['ext_id']])) {
                $out[$row['ext_id']]['days'][(string) $row['day']] = (int) $row['value'];
            }
        }
        json(200, ['ok' => true, 'submissions' => array_values(array_map(fn ($s) => $s + [], array_map(function ($s) { $s['days'] = (object) $s['days']; return $s; }, $out)))]);
    }

    // 確定したシフトの公開
    if ($method === 'PUT' && preg_match('#^/api/v1/periods/([A-Za-z0-9_-]{1,40})/schedule$#', $path, $m)) {
        $p = findPeriod($sid, $m[1]);
        $b = readJsonBody();
        $types = [];
        foreach (($b['types'] ?? []) as $t) {
            if (!is_array($t) || !isValidExtId($t['id'] ?? null)) {
                throw new HttpError(400, '区分の情報が正しくありません。', 'bad_request');
            }
            $types[(string) $t['id']] = [
                'id' => (string) $t['id'],
                'name' => cleanString($t['name'] ?? '', 10),
                'start' => max(0, min(1439, (int) ($t['start'] ?? 0))),
                'end' => max(0, min(1439, (int) ($t['end'] ?? 0))),
                'color' => max(0, min(3, (int) ($t['color'] ?? 0))),
            ];
        }
        if (count($types) < 1 || count($types) > 4) {
            throw new HttpError(400, '区分の数が正しくありません。', 'bad_request');
        }
        $dim = daysInMonth((int) $p['year'], (int) $p['month']);
        $st = db()->prepare('SELECT ext_id FROM staff WHERE store_id = ? AND active = 1');
        $st->execute([$sid]);
        $known = array_flip(array_column($st->fetchAll(), 'ext_id'));
        $assign = [];
        foreach (($b['assignments'] ?? []) as $a) {
            $day = (int) ($a['day'] ?? 0);
            $staff = $a['staff'] ?? null;
            $type = $a['type'] ?? null;
            if (!is_array($a) || $day < 1 || $day > $dim || !isValidExtId($staff) || !isset($known[$staff]) || !isValidExtId($type) || !isset($types[$type])) {
                throw new HttpError(400, 'シフトの内容が正しくありません。', 'bad_request');
            }
            $assign[] = ['day' => $day, 'staff' => $staff, 'type' => $type];
        }
        if (count($assign) > 3000) {
            throw new HttpError(400, 'シフトの数が多すぎます。', 'bad_request');
        }
        $snapshot = ['types' => array_values($types), 'assignments' => $assign];
        db()->prepare('UPDATE periods SET status = ?, schedule_json = ?, published_at = ?, updated_at = ? WHERE id = ?')
            ->execute(['published', json_encode($snapshot, JSON_UNESCAPED_UNICODE), nowSql(), nowSql(), $p['id']]);
        json(200, ['ok' => true]);
    }

    throw new HttpError(404, '見つかりません。', 'not_found');
}

/** @return array<string,mixed> */
function findPeriod(int $storeId, string $ext): array
{
    $st = db()->prepare('SELECT * FROM periods WHERE store_id = ? AND ext_id = ?');
    $st->execute([$storeId, $ext]);
    $p = $st->fetch();
    if (!$p) {
        throw new HttpError(404, 'その月は、まだ登録されていません。', 'not_found');
    }
    return $p;
}
