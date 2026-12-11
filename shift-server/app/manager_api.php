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
    // 最後に接続した日時を残す（90日つながらないお店は、自動で消える）。1時間に1回だけ書く。
    try {
        db()->prepare('UPDATE stores SET last_seen_at = ? WHERE id = ? AND (last_seen_at IS NULL OR last_seen_at < ?)')
            ->execute([nowSql(), (int) $row['id'], now()->modify('-1 hour')->format('Y-m-d H:i:s')]);
    } catch (\Throwable) {
        // 古いテーブル（last_seen_at なし）でも、接続は止めない
    }
    return ['id' => (int) $row['id'], 'name' => (string) $row['name'], 'maxStaff' => $maxStaff];
}

/**
 * アプリが、はじめてスタッフにリンクを送るときに、お店を自動で作る（接続キーを返す）。
 * 複数組織モードで、config.php に self_register_org_id（受け皿の組織のID）があるときだけ動く。
 * 悪用を防ぐため、IPごと・全体の、1日の回数を制限する。
 */
function handleRegister(): never
{
    $orgId = (int) Config::get('self_register_org_id', 0);
    if (!multiTenant() || $orgId < 1) {
        throw new HttpError(404, '見つかりません。', 'not_found');
    }
    $ip = clientIp();
    if (rateLimited('register-ip:' . $ip, 5, 86400) || rateLimited('register-all', (int) Config::get('self_register_per_day', 300), 86400)) {
        throw new HttpError(429, '今日は、これ以上、新しく連携できません。明日、もう一度お試しください。', 'rate_limited');
    }
    $b = readJsonBody();
    $name = cleanString($b['name'] ?? '', 60);
    if ($name === '') {
        $name = 'お店';
    }
    $st = db()->prepare('SELECT id, status, valid_until, id AS org_id, status AS org_status FROM organizations WHERE id = ?');
    $st->execute([$orgId]);
    $org = $st->fetch();
    if (!$org || !orgIsActive($org)) {
        throw new HttpError(503, 'いまは、新しく連携できません。', 'unavailable');
    }
    $key = newToken();
    db()->prepare('INSERT INTO stores (org_id, name, key_hash, created_at, last_seen_at) VALUES (?, ?, ?, ?, ?)')
        ->execute([$orgId, $name, hashToken($key), nowSql(), nowSql()]);
    json(200, ['ok' => true, 'key' => $key, 'storeName' => $name, 'retentionDays' => RETENTION_DAYS]);
}

/** @param array<string,mixed> $store */
function handleManager(string $method, string $path): never
{
    if ($method === 'POST' && $path === '/api/v1/register') {
        handleRegister();
    }
    $store = authenticateManager();
    $sid = $store['id'];

    // 接続の確認
    if ($method === 'POST' && $path === '/api/v1/connect') {
        json(200, ['ok' => true, 'storeName' => $store['name'], 'serverTime' => now()->format(DATE_ATOM), 'retentionDays' => RETENTION_DAYS]);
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

    // 勤怠の実績（スタッフが自分のページで見る）。月ごとに、まとめて置き換える。
    if ($method === 'PUT' && $path === '/api/v1/attendance') {
        $b = readJsonBody();
        $month = $b['month'] ?? '';
        if (!is_string($month) || !preg_match('/^(\d{4})-(0[1-9]|1[0-2])$/', $month)) {
            throw new HttpError(400, '月の指定が正しくありません。', 'bad_request');
        }
        $first = $month . '-01';
        $nowD = now();
        if ($first < $nowD->modify('-14 months')->format('Y-m-01') || $first > $nowD->modify('+1 month')->format('Y-m-01')) {
            throw new HttpError(400, 'その月は、受け付けていません。', 'bad_request');
        }
        $records = $b['records'] ?? null;
        if (!is_array($records) || count($records) > 3000) {
            throw new HttpError(400, '記録の数が正しくありません。', 'bad_request');
        }
        $map = [];
        $q = db()->prepare('SELECT id, ext_id FROM staff WHERE store_id = ?');
        $q->execute([$sid]);
        foreach ($q->fetchAll() as $r) {
            $map[(string) $r['ext_id']] = (int) $r['id'];
        }
        $rows = [];
        foreach ($records as $r) {
            if (!is_array($r)) {
                throw new HttpError(400, '記録が正しくありません。', 'bad_request');
            }
            $id = cleanString($r['id'] ?? '', 40);
            $stf = $map[(string) ($r['staff'] ?? '')] ?? null;
            $in = $r['in'] ?? null;
            $out = $r['out'] ?? null;
            $wm = $r['workMin'] ?? null;
            $state = $r['state'] ?? 'ok';
            $okFmt = fn($v) => is_string($v) && preg_match('/^\d{4}-\d{2}-\d{2} \d{2}:\d{2}$/', $v) && strtotime($v) !== false;
            if ($id === '' || !$okFmt($in) || substr($in, 0, 7) !== $month || ($out !== null && !$okFmt($out)) || !is_int($wm) || $wm < 0 || $wm > 1440 || !in_array($state, ['ok', 'forgot', 'working'], true)) {
                throw new HttpError(400, '記録が正しくありません。', 'bad_request');
            }
            if ($stf === null) {
                continue; // サーバーにいないスタッフは、飛ばす
            }
            $rows[] = [$stf, $id, substr($in, 0, 10), $in . ':00', $out === null ? null : $out . ':00', $wm, $state];
        }
        $pdo = db();
        $pdo->beginTransaction();
        try {
            $del = $pdo->prepare('DELETE a FROM attendance a JOIN staff s ON s.id = a.staff_id WHERE s.store_id = ? AND a.work_date >= ? AND a.work_date <= LAST_DAY(?)');
            $del->execute([$sid, $first, $first]);
            $ins = $pdo->prepare('INSERT INTO attendance (staff_id, rec_id, work_date, in_at, out_at, work_min, state) VALUES (?, ?, ?, ?, ?, ?, ?)
                                  ON DUPLICATE KEY UPDATE work_date = VALUES(work_date), in_at = VALUES(in_at), out_at = VALUES(out_at), work_min = VALUES(work_min), state = VALUES(state)');
            foreach ($rows as $r) {
                $ins->execute($r);
            }
            $pdo->commit();
        } catch (\Throwable $e) {
            $pdo->rollBack();
            throw $e;
        }
        purgeOldAttendance();
        json(200, ['ok' => true, 'count' => count($rows)]);
    }
    // 勤怠の実績を、すべて消す（スタッフのページに出さなくする）
    if ($method === 'DELETE' && $path === '/api/v1/attendance') {
        db()->prepare('DELETE a FROM attendance a JOIN staff s ON s.id = a.staff_id WHERE s.store_id = ?')->execute([$sid]);
        json(200, ['ok' => true]);
    }

    // お店の名前を変える（スタッフのページ・QRのページの表示が変わる）
    if ($method === 'PUT' && $path === '/api/v1/store') {
        $b = readJsonBody();
        $name = cleanString($b['name'] ?? '', 60);
        if ($name === '') {
            throw new HttpError(400, 'お店の名前が正しくありません。', 'bad_request');
        }
        db()->prepare('UPDATE stores SET name = ? WHERE id = ?')->execute([$name, $sid]);
        json(200, ['ok' => true, 'storeName' => $name]);
    }

    // 打刻の設定：GPS（お店の場所と、打刻できる距離）。enabled=false で、GPSでの打刻をやめる。
    if ($method === 'PUT' && $path === '/api/v1/store/punch') {
        $b = readJsonBody();
        if (isset($b['enabled']) && $b['enabled'] === false) {
            db()->prepare('UPDATE stores SET punch_lat = NULL, punch_lng = NULL, punch_radius = NULL WHERE id = ?')->execute([$sid]);
            json(200, ['ok' => true]);
        }
        $lat = $b['lat'] ?? null;
        $lng = $b['lng'] ?? null;
        $radius = $b['radius'] ?? null;
        if (!(is_int($lat) || is_float($lat)) || !(is_int($lng) || is_float($lng)) || $lat < -90 || $lat > 90 || $lng < -180 || $lng > 180
            || !is_int($radius) || $radius < 20 || $radius > 2000) {
            throw new HttpError(400, 'お店の場所か、距離が正しくありません。', 'bad_request');
        }
        db()->prepare('UPDATE stores SET punch_lat = ?, punch_lng = ?, punch_radius = ? WHERE id = ?')->execute([(float) $lat, (float) $lng, $radius, $sid]);
        json(200, ['ok' => true]);
    }

    // お店に貼るQRコードの秘密の文字列を作る（作り直すと、古いQRはすぐ使えなくなる）。enabled=false で、QRでの打刻をやめる。
    if ($method === 'POST' && $path === '/api/v1/store/qr') {
        $b = readJsonBody();
        if (isset($b['enabled']) && $b['enabled'] === false) {
            db()->prepare('UPDATE stores SET qr_hash = NULL WHERE id = ?')->execute([$sid]);
            json(200, ['ok' => true]);
        }
        $t = newToken();
        db()->prepare('UPDATE stores SET qr_hash = ? WHERE id = ?')->execute([hashToken($t), $sid]);
        json(200, ['ok' => true, 'token' => $t]);
    }

    // スタッフのページで押された打刻の取り込み（まだ取り込んでいないもの）
    if ($method === 'GET' && $path === '/api/v1/punches') {
        $st = db()->prepare('SELECT p.id, s.ext_id, p.kind, p.at FROM punches p JOIN staff s ON s.id = p.staff_id
                             WHERE s.store_id = ? AND p.pulled_at IS NULL ORDER BY p.id LIMIT 500');
        $st->execute([$sid]);
        $out = [];
        foreach ($st->fetchAll() as $r) {
            $out[] = ['id' => (int) $r['id'], 'staff' => $r['ext_id'], 'kind' => $r['kind'], 'at' => (new \DateTimeImmutable((string) $r['at'], new \DateTimeZone(TZ)))->format(DATE_ATOM)];
        }
        json(200, ['ok' => true, 'punches' => $out]);
    }
    if ($method === 'POST' && $path === '/api/v1/punches/ack') {
        $b = readJsonBody();
        $ids = $b['ids'] ?? null;
        if (!is_array($ids) || count($ids) > 500) {
            throw new HttpError(400, '打刻の指定が正しくありません。', 'bad_request');
        }
        $upd = db()->prepare('UPDATE punches p JOIN staff s ON s.id = p.staff_id SET p.pulled_at = ? WHERE p.id = ? AND s.store_id = ? AND p.pulled_at IS NULL');
        foreach ($ids as $id) {
            if (is_int($id)) {
                $upd->execute([nowSql(), $id, $sid]);
            }
        }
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
        // 月をまたぐ期間（締め日が末日でない店）は、最初の日と最後の日を、日付で受け取る。
        $startDate = null;
        $endDate = null;
        if (($b['startDate'] ?? null) !== null) {
            $s0 = \DateTimeImmutable::createFromFormat('!Y-m-d', (string) $b['startDate']);
            $e0 = \DateTimeImmutable::createFromFormat('!Y-m-d', (string) ($b['endDate'] ?? ''));
            if (!$s0 || !$e0 || $s0->format('Y-m-d') !== $b['startDate'] || $e0->format('Y-m-d') !== $b['endDate']) {
                throw new HttpError(400, '期間の日付が正しくありません。', 'bad_request');
            }
            $len = (int) $s0->diff($e0)->days + 1;
            if ($e0 < $s0 || $len < 7 || $len > 31 || (int) $e0->format('Y') !== $year || (int) $e0->format('n') !== $month) {
                throw new HttpError(400, '期間の日付が正しくありません。', 'bad_request');
            }
            $startDate = $s0->format('Y-m-d');
            $endDate = $e0->format('Y-m-d');
        }
        $dim = $startDate !== null ? $len : daysInMonth($year, $month);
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
        $label = cleanString($b['label'] ?? '', 30);
        $label = $label === '' ? null : $label;
        $openMin = isset($b['openMin']) && is_int($b['openMin']) && $b['openMin'] >= 0 && $b['openMin'] < 1440 ? $b['openMin'] : null;
        $closeMin = isset($b['closeMin']) && is_int($b['closeMin']) && $b['closeMin'] > 0 && $b['closeMin'] <= 2880 ? $b['closeMin'] : null;
        if ($openMin === null || $closeMin === null || $closeMin <= $openMin) {
            $openMin = null;
            $closeMin = null;
        }
        db()->prepare('INSERT INTO periods (store_id, ext_id, year, month, start_date, end_date, status, deadline, days_json, allow_view_all, label, open_min, close_min, updated_at)
                       VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                       ON DUPLICATE KEY UPDATE year = VALUES(year), month = VALUES(month), start_date = VALUES(start_date), end_date = VALUES(end_date),
                         status = VALUES(status), deadline = VALUES(deadline),
                         days_json = VALUES(days_json), allow_view_all = VALUES(allow_view_all), label = VALUES(label), open_min = VALUES(open_min), close_min = VALUES(close_min), updated_at = VALUES(updated_at)')
            ->execute([$sid, $m[1], $year, $month, $startDate, $endDate, $status, $deadline, json_encode(array_values($days), JSON_UNESCAPED_UNICODE), $allowAll, $label, $openMin, $closeMin, nowSql()]);
        if ($status !== 'published') {
            db()->prepare('UPDATE periods SET schedule_json = NULL, published_at = NULL WHERE store_id = ? AND ext_id = ?')->execute([$sid, $m[1]]);
        }
        json(200, ['ok' => true]);
    }

    // スタッフが出した希望の取り込み
    if ($method === 'DELETE' && preg_match('#^/api/v1/periods/([A-Za-z0-9_-]{1,40})$#', $path, $m)) {
        $st = db()->prepare('DELETE FROM periods WHERE store_id = ? AND ext_id = ?');
        $st->execute([$sid, $m[1]]);
        if ($st->rowCount() === 0) {
            throw new HttpError(404, '月が見つかりません。', 'not_found');
        }
        json(200, ['ok' => true]);
    }
    if ($method === 'GET' && preg_match('#^/api/v1/periods/([A-Za-z0-9_-]{1,40})/availability$#', $path, $m)) {
        $p = findPeriod($sid, $m[1]);
        $pdo = db();
        $subs = $pdo->prepare('SELECT st.ext_id, s.note, s.submitted_at FROM submissions s JOIN staff st ON st.id = s.staff_id WHERE s.period_id = ?');
        $subs->execute([$p['id']]);
        $out = [];
        foreach ($subs->fetchAll() as $row) {
            $out[$row['ext_id']] = ['staff' => $row['ext_id'], 'note' => $row['note'], 'submittedAt' => $row['submitted_at'], 'days' => [], 'times' => []];
        }
        $av = $pdo->prepare('SELECT st.ext_id, a.day, a.value, a.from_min, a.to_min FROM availability a JOIN staff st ON st.id = a.staff_id WHERE a.period_id = ?');
        $av->execute([$p['id']]);
        foreach ($av->fetchAll() as $row) {
            if (isset($out[$row['ext_id']])) {
                $out[$row['ext_id']]['days'][(string) $row['day']] = (int) $row['value'];
                if ($row['from_min'] !== null && $row['to_min'] !== null) {
                    $out[$row['ext_id']]['times'][(string) $row['day']] = [(int) $row['from_min'], (int) $row['to_min']];
                }
            }
        }
        json(200, ['ok' => true, 'submissions' => array_values(array_map(fn ($s) => $s + [], array_map(function ($s) { $s['days'] = (object) $s['days']; $s['times'] = (object) $s['times']; return $s; }, $out)))]);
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
        $dim = periodLength($p);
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
