<?php
declare(strict_types=1);

// スタッフが開くページ（専用リンク）。希望の入力（W01）と、確定シフトの閲覧（W03）。
// ログインや登録は要らない。URLの中の長いトークンが、本人であることの証明になる。

namespace ShiftServer;

const WEEK_LABELS = ['日', '月', '火', '水', '木', '金', '土'];
const TYPE_PALETTE_CLASS = ['t0', 't1', 't2', 't3'];

/** @return array<string,mixed>|null */
function findStaffByToken(string $token): ?array
{
    if (!isValidToken($token)) {
        return null;
    }
    if (multiTenant()) {
        $st = db()->prepare('SELECT s.id, s.store_id, s.ext_id, s.name, st.name AS store_name, st.org_id, o.status AS org_status, o.valid_until
                             FROM staff s JOIN stores st ON st.id = s.store_id LEFT JOIN organizations o ON o.id = st.org_id
                             WHERE s.token_hash = ? AND s.active = 1');
    } else {
        $st = db()->prepare('SELECT s.id, s.store_id, s.ext_id, s.name, st.name AS store_name
                             FROM staff s JOIN stores st ON st.id = s.store_id
                             WHERE s.token_hash = ? AND s.active = 1');
    }
    $st->execute([hashToken($token)]);
    $row = $st->fetch();
    if (!$row) {
        return null;
    }
    // 契約が止まっている組織のスタッフは、リンクがないときと同じ画面にする（理由は見せない）。
    if (multiTenant() && !orgIsActive($row)) {
        return null;
    }
    return $row;
}

function notFoundPage(): never
{
    http_response_code(404);
    securityHeaders(true);
    header('Content-Type: text/html; charset=utf-8');
    echo pageShell('ページが見つかりません', '<main class="wrap"><h1>ページが見つかりません</h1><p>このリンクは、使えなくなっています。お店の人に、新しいリンクをもらってください。</p></main>');
    exit;
}

function pageShell(string $title, string $body, string $storeName = ''): string
{
    return '<!doctype html><html lang="ja"><head><meta charset="utf-8">'
        . '<meta name="viewport" content="width=device-width, initial-scale=1, viewport-fit=cover">'
        . '<meta name="robots" content="noindex,nofollow"><meta name="referrer" content="no-referrer">'
        . '<title>' . h($title) . '</title>'
        . '<link rel="stylesheet" href="' . h(assetBase()) . '/style.css?v=' . h(SERVER_VERSION) . '"></head><body>' . $body
        . '<script src="' . h(assetBase()) . '/staff.js" defer></script></body></html>';
}

/** @return list<array{d:int,closed:bool,holiday:?string}> */
function decodeDays(string $json): array
{
    $a = json_decode($json, true);
    return is_array($a) ? $a : [];
}

function dayInfo(array $days, int $d): array
{
    foreach ($days as $x) {
        if ((int) $x['d'] === $d) {
            return $x;
        }
    }
    return ['d' => $d, 'closed' => false, 'holiday' => null];
}

/** 日曜はじまりのカレンダーの並び（空欄は null）。値は「期間の何日目か」。 */
function periodCells(array $p): array
{
    $first = (int) periodStart($p)->format('w');
    $cells = array_fill(0, $first, null);
    for ($d = 1; $d <= periodLength($p); $d++) {
        $cells[] = $d;
    }
    while (count($cells) % 7 !== 0) {
        $cells[] = null;
    }
    return $cells;
}

function periodWeekday(array $p, int $d): int
{
    return (int) periodDate($p, $d)->format('w');
}

/** カレンダーに出す日の文字。月の最初の日と、期間の最初の日は「月/日」、ほかは日だけ。 */
function dayLabel(array $p, int $d): string
{
    $dt = periodDate($p, $d);
    return ($d === 1 || (int) $dt->format('j') === 1) && !empty($p['start_date']) ? $dt->format('n/j') : $dt->format('j');
}

/** 「月/日」の文字（リストなどに使う）。 */
function dateText(array $p, int $d): string
{
    return periodDate($p, $d)->format('n/j');
}

function dateClass(int $wd, ?string $holiday): string
{
    if ($holiday !== null || $wd === 0) {
        return 'sun';
    }
    return $wd === 6 ? 'sat' : '';
}

function hhmm(int $m): string
{
    return intdiv($m, 60) . ':' . str_pad((string) ($m % 60), 2, '0', STR_PAD_LEFT);
}

function weekHeader(): string
{
    $h = '<div class="week-head">';
    foreach (WEEK_LABELS as $i => $w) {
        $h .= '<div class="' . ($i === 0 ? 'sun' : ($i === 6 ? 'sat' : '')) . '">' . $w . '</div>';
    }
    return $h . '</div>';
}

/** 希望の入力（W01）。 */
function renderAvailability(array $staff, array $p): string
{
    $year = (int) $p['year'];
    $month = (int) $p['month'];
    $days = decodeDays((string) $p['days_json']);
    $pdo = db();
    $av = $pdo->prepare('SELECT day, value, from_min, to_min FROM availability WHERE period_id = ? AND staff_id = ?');
    $av->execute([$p['id'], $staff['id']]);
    $cur = [];
    $curT = [];
    foreach ($av->fetchAll() as $r) {
        $cur[(int) $r['day']] = (int) $r['value'];
        if ($r['from_min'] !== null && $r['to_min'] !== null) {
            $curT[(int) $r['day']] = [(int) $r['from_min'], (int) $r['to_min']];
        }
    }
    $sub = $pdo->prepare('SELECT note, submitted_at FROM submissions WHERE period_id = ? AND staff_id = ?');
    $sub->execute([$p['id'], $staff['id']]);
    $submitted = $sub->fetch();

    $deadline = $p['deadline'] ? (string) $p['deadline'] : null;
    $over = $deadline !== null && now()->format('Y-m-d') > $deadline;
    $marks = [0 => '–', 1 => '○', 2 => '△', 3 => '×'];
    $labels = [0 => '未入力', 1 => '出られる', 2 => '迷う', 3 => '出られない'];

    $html = '<section class="card" data-period="' . h((string) $p['ext_id']) . '" data-year="' . $year . '" data-month="' . $month . '"'
        . ($p['open_min'] !== null && $p['close_min'] !== null ? ' data-open="' . (int) $p['open_min'] . '" data-close="' . (int) $p['close_min'] . '"' : '') . '>';
    $what = ($p['label'] ?? '') !== '' ? h((string) $p['label']) : $month . '月';
    $html .= '<h2>' . $what . '分の希望を入力</h2>';
    if ($deadline !== null) {
        $html .= '<p class="muted">締切：' . (int) substr($deadline, 5, 2) . '/' . (int) substr($deadline, 8, 2) . ' の終わりまで' . ($over ? '（締切を過ぎました）' : '') . '</p>';
    }
    if ($submitted) {
        $html .= '<p class="ok" role="status">提出済みです（' . h(substr((string) $submitted['submitted_at'], 5, 11)) . '）。' . ($over ? '' : '締切までは、何度でも直せます。') . '</p>';
    }
    if ($over) {
        $html .= '<p class="warn">締切を過ぎたので、入力できません。変えたいときは、お店の人に伝えてください。</p>';
    }
    $html .= '<div class="quick">';
    $html .= '<button type="button" class="btn ghost" data-action="all-ok"' . ($over ? ' disabled' : '') . '>全部 ○</button>';
    $html .= '<button type="button" class="btn ghost" data-action="weekend-ng"' . ($over ? ' disabled' : '') . '>土日だけ ×</button>';
    $html .= '</div>';
    $html .= '<div class="cal" role="group" aria-label="' . $what . 'のカレンダー">' . weekHeader() . '<div class="week-grid">';
    foreach (periodCells($p) as $d) {
        if ($d === null) {
            $html .= '<div class="cell blank"></div>';
            continue;
        }
        $info = dayInfo($days, $d);
        $wd = periodWeekday($p, $d);
        $cls = dateClass($wd, $info['holiday'] ?? null);
        if (!empty($info['closed'])) {
            $html .= '<div class="cell closed"><span class="n ' . $cls . '">' . h(dayLabel($p, $d)) . '</span><span class="mk">休</span></div>';
            continue;
        }
        $v = $cur[$d] ?? 0;
        $html .= '<button type="button" class="cell day v' . $v . '" data-day="' . $d . '" data-wd="' . $wd . '" data-v="' . $v . '"'
            . (isset($curT[$d]) ? ' data-from="' . $curT[$d][0] . '" data-to="' . $curT[$d][1] . '"' : '')
            . ' data-label="' . h(dateText($p, $d)) . '"'
            . ($over ? ' disabled' : '') . ' aria-label="' . h(dateText($p, $d)) . ' ' . $labels[$v] . '">'
            . '<span class="n ' . $cls . '">' . h(dayLabel($p, $d)) . '</span><span class="mk">' . $marks[$v] . '</span>'
            . (($info['holiday'] ?? null) ? '<span class="hol">' . h((string) $info['holiday']) . '</span>' : '')
            . '</button>';
    }
    $html .= '</div></div>';
    $html .= '<p class="legend"><b>○</b> 出られる　<b>△</b> 迷う・条件つき　<b>×</b> 出られない</p>';
    $html .= '<p class="muted small">日付をタップするたびに ○ → △ → × → 未入力 と切り替わります。未入力の日は「△」として扱われます。</p>';
    $html .= '<div id="times" class="times" hidden><h3>出られる時間（任意）</h3>'
        . '<p class="muted small">○・△の日は、出られる時間を選べます。選ばなければ「終日」です。</p><div id="time-rows"></div></div>';
    $html .= '<label class="field">ひとこと（任意）<textarea id="note" rows="2" maxlength="200" placeholder="例：1/15は18時まで"' . ($over ? ' disabled' : '') . '>'
        . h((string) ($submitted['note'] ?? '')) . '</textarea></label>';
    $html .= '<button type="button" class="btn primary' . ($submitted ? ' done' : '') . '" data-action="submit"' . ($over ? ' disabled' : '') . '>'
        . ($submitted ? '✓ 提出済み' : 'この内容で提出する') . '</button>';
    $html .= '<p id="msg" class="msg" role="status" aria-live="polite"></p>';
    return $html . '</section>';
}

/** 確定シフトの閲覧（W03）。 */
function renderSchedule(array $staff, array $p, ?int $prevId = null, ?int $nextId = null): string
{
    $year = (int) $p['year'];
    $month = (int) $p['month'];
    $days = decodeDays((string) $p['days_json']);
    $what = ($p['label'] ?? '') !== '' ? h((string) $p['label']) : $month . '月';
    $unit = ($p['label'] ?? '') !== '' ? '期間' : '月';
    $snap = json_decode((string) ($p['schedule_json'] ?? ''), true);
    if (!is_array($snap)) {
        return '';
    }
    $types = [];
    foreach ($snap['types'] as $t) {
        $types[$t['id']] = $t;
    }
    $mine = [];
    foreach ($snap['assignments'] as $a) {
        if ($a['staff'] === $staff['ext_id']) {
            $mine[(int) $a['day']][] = $a;
        }
    }
    $html = '<section class="card" id="schedule"><h2>' . $what . 'のシフト（確定）</h2>';
    if ($prevId !== null || $nextId !== null) {
        $html .= '<div class="att-nav">'
            . ($prevId !== null ? '<a class="btn" href="?sp=' . $prevId . '#schedule" aria-label="前の' . $unit . 'のシフト">◀ 前の' . $unit . '</a>' : '<span></span>')
            . '<span class="muted small">過去のシフトを見る</span>'
            . ($nextId !== null ? '<a class="btn" href="?sp=' . $nextId . '#schedule" aria-label="次の' . $unit . 'のシフト">次の' . $unit . ' ▶</a>' : '<span></span>')
            . '</div>';
    }
    $html .= '<p class="stat"><b>' . count($mine) . '日</b> 出勤</p>';
    $html .= '<div class="cal" role="group" aria-label="' . $what . 'の自分のシフト">' . weekHeader() . '<div class="week-grid">';
    foreach (periodCells($p) as $d) {
        if ($d === null) {
            $html .= '<div class="cell blank"></div>';
            continue;
        }
        $info = dayInfo($days, $d);
        $wd = periodWeekday($p, $d);
        $cls = dateClass($wd, $info['holiday'] ?? null);
        if (!empty($info['closed'])) {
            $html .= '<div class="cell closed"><span class="n ' . $cls . '">' . h(dayLabel($p, $d)) . '</span><span class="mk">休</span></div>';
            continue;
        }
        if (isset($mine[$d])) {
            $a = $mine[$d][0];
            $t = $types[$a['type']];
            $mark = mb_substr((string) $t['name'], 0, 1, 'UTF-8');
            $html .= '<div class="cell work ' . TYPE_PALETTE_CLASS[(int) $t['color']] . '"><span class="n ' . $cls . '">' . h(dayLabel($p, $d)) . '</span><span class="mk">' . h($mark) . '</span></div>';
        } else {
            $html .= '<div class="cell off"><span class="n ' . $cls . '">' . h(dayLabel($p, $d)) . '</span>'
                . (($info['holiday'] ?? null) ? '<span class="hol">' . h((string) $info['holiday']) . '</span>' : '') . '</div>';
        }
    }
    $html .= '</div></div>';
    $html .= '<p class="legend">';
    foreach ($types as $t) {
        $html .= '<span class="chip ' . TYPE_PALETTE_CLASS[(int) $t['color']] . '">' . h(mb_substr((string) $t['name'], 0, 1, 'UTF-8')) . '</span> '
            . h((string) $t['name']) . ' ' . hhmm((int) $t['start']) . '〜' . hhmm((int) $t['end']) . '　';
    }
    $html .= '</p>';

    if ($mine) {
        $html .= '<details class="fold"><summary>出勤日（' . count($mine) . '日）</summary><ul class="list">';
        ksort($mine);
        foreach ($mine as $d => $list) {
            $wd = periodWeekday($p, (int) $d);
            $info = dayInfo($days, (int) $d);
            foreach ($list as $a) {
                $t = $types[$a['type']];
                $html .= '<li><span class="' . dateClass($wd, $info['holiday'] ?? null) . '">' . h(dateText($p, (int) $d)) . '（' . WEEK_LABELS[$wd] . '）</span> '
                    . h((string) $t['name']) . ' ' . hhmm((int) $t['start']) . '〜' . hhmm((int) $t['end']) . '</li>';
            }
        }
        $html .= '</ul></details>';
    } else {
        $html .= '<p class="muted">この月は、出勤の予定がありません。</p>';
    }

    if ((int) $p['allow_view_all'] === 1) {
        $st = db()->prepare('SELECT ext_id, name FROM staff WHERE store_id = ? AND active = 1 ORDER BY id');
        $st->execute([$staff['store_id']]);
        $names = [];
        foreach ($st->fetchAll() as $r) {
            $names[$r['ext_id']] = $r['name'];
        }
        $byStaff = [];
        foreach ($snap['assignments'] as $a) {
            $byStaff[$a['staff']][(int) $a['day']] = $a['type'];
        }
        $dim = periodLength($p);
        $html .= '<details class="all"><summary>全員の表を見る</summary><div class="table-scroll"><table><thead><tr><th>名前</th>';
        for ($d = 1; $d <= $dim; $d++) {
            $wd = periodWeekday($p, $d);
            $info = dayInfo($days, $d);
            $html .= '<th class="' . dateClass($wd, $info['holiday'] ?? null) . '">' . h(dayLabel($p, $d)) . '<br>' . WEEK_LABELS[$wd] . '</th>';
        }
        $html .= '</tr></thead><tbody>';
        foreach ($names as $ext => $name) {
            $html .= '<tr' . ($ext === $staff['ext_id'] ? ' class="me"' : '') . '><th scope="row">' . h((string) $name) . '</th>';
            for ($d = 1; $d <= $dim; $d++) {
                $info = dayInfo($days, $d);
                if (!empty($info['closed'])) {
                    $html .= '<td class="closed"></td>';
                    continue;
                }
                $tid = $byStaff[$ext][$d] ?? null;
                if ($tid === null || !isset($types[$tid])) {
                    $html .= '<td></td>';
                } else {
                    $html .= '<td class="' . TYPE_PALETTE_CLASS[(int) $types[$tid]['color']] . '">' . h(mb_substr((string) $types[$tid]['name'], 0, 1, 'UTF-8')) . '</td>';
                }
            }
            $html .= '</tr>';
        }
        $html .= '</tbody></table></div></details>';
    }
    return $html . '</section>';
}

function handleStaffPage(string $token): never
{
    $ip = clientIp();
    if (rateLimited('page:' . $ip, 300, 600)) {
        http_response_code(429);
        securityHeaders(true);
        echo pageShell('しばらくお待ちください', '<main class="wrap"><p>アクセスが多すぎます。少したってから、もう一度開いてください。</p></main>');
        exit;
    }
    $staff = findStaffByToken($token);
    if (!$staff) {
        if (rateLimited('page-miss:' . $ip, 30, 600)) {
            http_response_code(429);
            exit;
        }
        notFoundPage();
    }
    $pdo = db();
    $coll = $pdo->prepare("SELECT * FROM periods WHERE store_id = ? AND status = 'collecting' ORDER BY year, month, start_date, id LIMIT 6");
    $coll->execute([$staff['store_id']]);
    $pub = $pdo->prepare("SELECT * FROM periods WHERE store_id = ? AND status = 'published' ORDER BY year DESC, month DESC, start_date DESC, id DESC LIMIT 60");
    $pub->execute([$staff['store_id']]);

    $body = '<main class="wrap"><header><p class="muted">' . h((string) $staff['store_name']) . '</p><h1>' . h((string) $staff['name']) . 'さんのページ</h1></header>';
    $any = false;
    $body .= renderPunchCard($staff);
    // 確定したシフトを、いちばん上に出す（希望の入力は、その下）。
    // 確定したシフトは、1か月分だけ出す（いちばん新しい月。前の月・次の月のボタンで動かす）。
    $pubs = $pub->fetchAll();
    if ($pubs) {
        $idx = 0;
        $want = (int) ($_GET['sp'] ?? 0);
        if ($want > 0) {
            foreach ($pubs as $i => $row) {
                if ((int) $row['id'] === $want) {
                    $idx = $i;
                    break;
                }
            }
        }
        $older = $pubs[$idx + 1]['id'] ?? null;
        $newer = $idx > 0 ? ($pubs[$idx - 1]['id'] ?? null) : null;
        $body .= renderSchedule($staff, $pubs[$idx], $older === null ? null : (int) $older, $newer === null ? null : (int) $newer);
        $any = true;
    }
    $body .= renderAttendance($staff);
    foreach ($coll->fetchAll() as $p) {
        $body .= renderAvailability($staff, $p);
        $any = true;
    }
    if (!$any) {
        $body .= '<section class="card"><p>いまは、入力できる月も、確定したシフトもありません。お店から連絡があるまで、お待ちください。</p></section>';
    }
    $body .= '<p class="muted small foot">このページは、あなた専用です。リンクを他の人に教えないでください。</p></main>';
    securityHeaders(true);
    header('Content-Type: text/html; charset=utf-8');
    echo pageShell((string) $staff['name'] . 'さんのページ', $body);
    exit;
}

/** 希望の提出。 */
function handleStaffSubmit(string $token): never
{
    $ip = clientIp();
    if (rateLimited('submit:' . $ip, 120, 600)) {
        throw new HttpError(429, '少したってから、もう一度お試しください。', 'rate_limited');
    }
    $staff = findStaffByToken($token);
    if (!$staff) {
        rateLimited('page-miss:' . $ip, 1000, 600);
        throw new HttpError(404, 'このリンクは使えなくなっています。', 'not_found');
    }
    if (rateLimited('submit-token:' . $token, 60, 600)) {
        throw new HttpError(429, '少したってから、もう一度お試しください。', 'rate_limited');
    }
    // 他のサイトのページから勝手に送られないよう、同じサイトからの送信だけを受け付ける。
    $origin = (string) ($_SERVER['HTTP_ORIGIN'] ?? '');
    if ($origin !== '') {
        $host = (string) ($_SERVER['HTTP_HOST'] ?? '');
        if (parse_url($origin, PHP_URL_HOST) !== preg_replace('/:\d+$/', '', $host)) {
            throw new HttpError(403, '送信元がちがいます。', 'forbidden');
        }
    }
    $b = readJsonBody();
    $ext = $b['period'] ?? null;
    if (!isValidExtId($ext)) {
        throw new HttpError(400, '月の指定が正しくありません。', 'bad_request');
    }
    $st = db()->prepare("SELECT * FROM periods WHERE store_id = ? AND ext_id = ? AND status = 'collecting'");
    $st->execute([$staff['store_id'], $ext]);
    $p = $st->fetch();
    if (!$p) {
        throw new HttpError(409, 'この月は、いま希望を受け付けていません。', 'closed');
    }
    if ($p['deadline'] && now()->format('Y-m-d') > (string) $p['deadline']) {
        throw new HttpError(409, '締切を過ぎたので、入力できません。', 'deadline');
    }
    $days = decodeDays((string) $p['days_json']);
    $dim = periodLength($p);
    $in = $b['days'] ?? null;
    if (!is_array($in) || count($in) > 31) {
        throw new HttpError(400, '日ごとの希望が正しくありません。', 'bad_request');
    }
    $rows = [];
    foreach ($in as $k => $v) {
        $d = (int) $k;
        if ((string) $d !== (string) $k || $d < 1 || $d > $dim || !is_int($v) || $v < 1 || $v > 3) {
            throw new HttpError(400, '日ごとの希望が正しくありません。', 'bad_request');
        }
        if (!empty(dayInfo($days, $d)['closed'])) {
            continue; // 休みの日は無視する
        }
        $rows[$d] = $v;
    }
    // 出られる時間帯（○・△の日だけ。0時からの分。終了は、翌日にまたがるときだけ 1440 を超える）
    $times = [];
    $tin = $b['times'] ?? [];
    if (!is_array($tin) || count($tin) > 31) {
        throw new HttpError(400, '時間帯が正しくありません。', 'bad_request');
    }
    foreach ($tin as $k => $t) {
        $d = (int) $k;
        if ((string) $d !== (string) $k || !is_array($t) || count($t) !== 2 || !is_int($t[0] ?? null) || !is_int($t[1] ?? null)
            || $t[0] < 0 || $t[0] >= 1440 || $t[1] <= $t[0] || $t[1] > 2880) {
            throw new HttpError(400, '時間帯が正しくありません。', 'bad_request');
        }
        if (isset($rows[$d]) && $rows[$d] !== 3) {
            $times[$d] = [$t[0], $t[1]];
        }
    }
    $note = cleanString($b['note'] ?? '', 200);
    $pdo = db();
    $pdo->beginTransaction();
    try {
        $pdo->prepare('DELETE FROM availability WHERE period_id = ? AND staff_id = ?')->execute([$p['id'], $staff['id']]);
        $ins = $pdo->prepare('INSERT INTO availability (period_id, staff_id, day, value, from_min, to_min) VALUES (?, ?, ?, ?, ?, ?)');
        foreach ($rows as $d => $v) {
            $ins->execute([$p['id'], $staff['id'], $d, $v, $times[$d][0] ?? null, $times[$d][1] ?? null]);
        }
        $pdo->prepare('INSERT INTO submissions (period_id, staff_id, note, submitted_at) VALUES (?, ?, ?, ?)
                       ON DUPLICATE KEY UPDATE note = VALUES(note), submitted_at = VALUES(submitted_at)')
            ->execute([$p['id'], $staff['id'], $note, nowSql()]);
        $pdo->commit();
    } catch (\Throwable $e) {
        $pdo->rollBack();
        throw $e;
    }
    json(200, ['ok' => true, 'saved' => count($rows)]);
}


/** @return array<string,mixed> お店の、打刻の設定 */
function storePunchSettings(int $storeId): array
{
    $st = db()->prepare('SELECT name, punch_lat, punch_lng, punch_radius, qr_hash FROM stores WHERE id = ?');
    $st->execute([$storeId]);
    return $st->fetch() ?: [];
}

/** そのスタッフの、いちばん新しい打刻（なければ null）。 @return array{kind:string,at:string}|null */
function lastPunch(int $staffId): ?array
{
    $st = db()->prepare('SELECT kind, at FROM punches WHERE staff_id = ? ORDER BY id DESC LIMIT 1');
    $st->execute([$staffId]);
    $r = $st->fetch();
    return $r ?: null;
}

/** タイムカード（GPSでの打刻）。お店が、GPSの打刻を使っているときだけ出す。 */
function renderPunchCard(array $staff): string
{
    $s = storePunchSettings((int) $staff['store_id']);
    if (($s['punch_radius'] ?? null) === null) {
        return '';
    }
    $last = lastPunch((int) $staff['id']);
    $working = $last !== null && $last['kind'] === 'in';
    $html = '<section class="card" id="punch" data-mode="gps" data-working="' . ($working ? '1' : '0') . '">';
    $html .= '<h2>タイムカード</h2>';
    $html .= '<p class="muted" id="punch-state">' . ($working ? '出勤中です（' . h(substr((string) $last['at'], 11, 5)) . '〜）' : 'いまは、退勤しています。') . '</p>';
    $html .= '<button type="button" class="btn primary" data-action="punch">' . ($working ? '退勤する' : '出勤する') . '</button>';
    $html .= '<p class="muted small">お店の近くで押してください。位置情報の許可を聞かれたら「許可」を選んでください（位置は保存しません。お店の近くかを調べるだけです）。</p>';
    $html .= '<p id="punch-msg" class="msg" role="status" aria-live="polite"></p></section>';
    return $html;
}

/** 勤怠の実績（本人の分だけ）。月を前後に動かせる（今の月から、12か月前まで）。お店のアプリが送っていなければ、出さない。 */
function renderAttendance(array $staff): string
{
    $any = db()->prepare('SELECT 1 FROM attendance a JOIN staff s ON s.id = a.staff_id WHERE s.store_id = ? LIMIT 1');
    $any->execute([(int) $staff['store_id']]);
    $pq = db()->prepare('SELECT kind, at FROM punches WHERE staff_id = ? AND pulled_at IS NULL ORDER BY id');
    $pq->execute([(int) $staff['id']]);
    $pending = $pq->fetchAll();
    if (!$any->fetchColumn() && !$pending) {
        return '';
    }
    $cur = now()->format('Y-m');
    $min = now()->modify('first day of this month')->modify('-12 months')->format('Y-m');
    $m = (string) ($_GET['m'] ?? $cur);
    if (!preg_match('/^\d{4}-(0[1-9]|1[0-2])$/', $m) || $m > $cur || $m < $min) {
        $m = $cur;
    }
    $first = $m . '-01';
    $q = db()->prepare('SELECT work_date, in_at, out_at, work_min, state FROM attendance WHERE staff_id = ? AND work_date >= ? AND work_date <= LAST_DAY(?) ORDER BY in_at');
    $q->execute([(int) $staff['id'], $first, $first]);
    $rows = $q->fetchAll();
    // 店長のアプリが、まだ取り込んでいない打刻は、すぐに見えるように、ここで混ぜる（時間の計算は、取り込んだあと）
    if ($m === $cur) {
        foreach ($pending as $pu) {
            $at = (string) $pu['at'];
            if (substr($at, 0, 7) !== $cur) {
                continue;
            }
            if ($pu['kind'] === 'in') {
                $rows[] = ['work_date' => substr($at, 0, 10), 'in_at' => $at, 'out_at' => null, 'work_min' => 0, 'state' => 'working', 'pending' => true];
            } else {
                for ($i = count($rows) - 1; $i >= 0; $i--) {
                    if ($rows[$i]['out_at'] === null && $rows[$i]['state'] === 'working') {
                        $rows[$i]['out_at'] = $at;
                        $rows[$i]['state'] = 'pending-out';
                        $rows[$i]['pending'] = true;
                        break;
                    }
                }
            }
        }
    }
    $prev = (new \DateTimeImmutable($first))->modify('-1 month')->format('Y-m');
    $next = (new \DateTimeImmutable($first))->modify('+1 month')->format('Y-m');
    $label = (int) substr($m, 0, 4) . '年' . (int) substr($m, 5, 2) . '月';
    $hm = static fn(int $min): string => intdiv($min, 60) . ':' . str_pad((string) ($min % 60), 2, '0', STR_PAD_LEFT);
    $total = 0;
    foreach ($rows as $r) {
        $total += (int) $r['work_min'];
    }
    $html = '<section class="card" id="attendance"><h2>勤怠の実績</h2><div class="att-nav">';
    $html .= $m > $min ? '<a class="btn" href="?m=' . h($prev) . '#attendance" aria-label="前の月">◀ 前の月</a>' : '<span></span>';
    $html .= '<strong>' . h($label) . '</strong>';
    $html .= $m < $cur ? '<a class="btn" href="?m=' . h($next) . '#attendance" aria-label="次の月">次の月 ▶</a>' : '<span></span>';
    $html .= '</div>';
    if (!$rows) {
        $html .= '<p class="muted">この月の記録は、ありません。</p></section>';
        return $html;
    }
    $html .= '<p class="muted">' . count($rows) . '日　実働 ' . h($hm($total)) . '</p><ul class="att-list">';
    foreach ($rows as $r) {
        $d = new \DateTimeImmutable((string) $r['work_date']);
        $in = substr((string) $r['in_at'], 11, 5);
        $out = $r['out_at'] === null ? '' : substr((string) $r['out_at'], 11, 5);
        $day = (int) $d->format('n') . '/' . (int) $d->format('j') . '（' . WEEK_LABELS[(int) $d->format('w')] . '）';
        if ($r['state'] === 'forgot') {
            $mid = h($in) . '〜 <span class="att-warn">退勤の打刻忘れ</span>';
            $work = '－';
        } elseif ($r['state'] === 'pending-out') {
            $mid = h($in) . '〜' . h($out) . ' <span class="muted">（店長の確認待ち）</span>';
            $work = '－';
        } elseif ($r['state'] === 'working') {
            $mid = h($in) . '〜 <span class="muted">出勤中</span>';
            $work = '－';
        } else {
            $mid = h($in) . '〜' . h($out);
            $work = h($hm((int) $r['work_min']));
        }
        $html .= '<li class="att-row"><span class="att-day">' . h($day) . '</span><span class="att-mid">' . $mid . '</span><strong class="att-work">' . $work . '</strong></li>';
    }
    $html .= '</ul><p class="muted small">時間は、店長が確認・修正したあとの記録です。休憩は引いてあります。まちがいは、店長に伝えてください。</p></section>';
    return $html;
}

/** 打刻の状態（QRコードのページが、本人を確かめるのに使う）。 */
function handleStaffPunchState(string $token): never
{
    $ip = clientIp();
    if (rateLimited('punch-state:' . $ip, 200, 600)) {
        throw new HttpError(429, '少したってから、もう一度お試しください。', 'rate_limited');
    }
    $staff = findStaffByToken($token);
    if (!$staff) {
        rateLimited('page-miss:' . $ip, 1000, 600);
        throw new HttpError(404, 'このリンクは使えなくなっています。', 'not_found');
    }
    $last = lastPunch((int) $staff['id']);
    json(200, ['ok' => true, 'name' => (string) $staff['name'], 'working' => $last !== null && $last['kind'] === 'in', 'since' => $last !== null && $last['kind'] === 'in' ? substr((string) $last['at'], 11, 5) : null]);
}

/** スタッフのページからの打刻（GPS、または、お店のQRコード）。 */
function handleStaffPunch(string $token): never
{
    $ip = clientIp();
    if (rateLimited('punch:' . $ip, 120, 600)) {
        throw new HttpError(429, '少したってから、もう一度お試しください。', 'rate_limited');
    }
    $staff = findStaffByToken($token);
    if (!$staff) {
        rateLimited('page-miss:' . $ip, 1000, 600);
        throw new HttpError(404, 'このリンクは使えなくなっています。', 'not_found');
    }
    if (rateLimited('punch-token:' . $token, 30, 600)) {
        throw new HttpError(429, '少したってから、もう一度お試しください。', 'rate_limited');
    }
    $origin = (string) ($_SERVER['HTTP_ORIGIN'] ?? '');
    if ($origin !== '') {
        $host = (string) ($_SERVER['HTTP_HOST'] ?? '');
        if (parse_url($origin, PHP_URL_HOST) !== preg_replace('/:\d+$/', '', $host)) {
            throw new HttpError(403, '送信元がちがいます。', 'forbidden');
        }
    }
    $b = readJsonBody();
    $kind = $b['kind'] ?? null;
    if ($kind !== 'in' && $kind !== 'out') {
        throw new HttpError(400, '出勤か退勤かが、正しくありません。', 'bad_request');
    }
    $s = storePunchSettings((int) $staff['store_id']);
    $via = 'gps';
    $qr = $b['qr'] ?? null;
    if ($qr !== null) {
        // お店のQRコード：GPSは、見ない。
        if (!is_string($qr) || !isValidToken($qr) || ($s['qr_hash'] ?? null) === null || !hash_equals((string) $s['qr_hash'], hashToken($qr))) {
            rateLimited('qr-miss:' . $ip, 20, 600);
            throw new HttpError(403, 'このQRコードは、使えなくなっています。お店の人に、確認してください。', 'qr_invalid');
        }
        $via = 'qr';
    } else {
        if (($s['punch_radius'] ?? null) === null) {
            throw new HttpError(403, 'このお店は、スタッフのページでの打刻を使っていません。', 'punch_disabled');
        }
        $lat = $b['lat'] ?? null;
        $lng = $b['lng'] ?? null;
        $acc = $b['accuracy'] ?? null;
        if (!(is_int($lat) || is_float($lat)) || !(is_int($lng) || is_float($lng)) || $lat < -90 || $lat > 90 || $lng < -180 || $lng > 180) {
            throw new HttpError(400, '位置情報が、受け取れませんでした。位置情報の許可を、確かめてください。', 'no_location');
        }
        if (!(is_int($acc) || is_float($acc)) || $acc < 0 || $acc > 500) {
            throw new HttpError(409, '位置の精度が低くて、場所を確かめられません。窓の近くなどで、もう一度お試しください。', 'low_accuracy');
        }
        $d = distanceMeters((float) $lat, (float) $lng, (float) $s['punch_lat'], (float) $s['punch_lng']);
        if ($d > (int) $s['punch_radius']) {
            throw new HttpError(403, 'お店から離れているため、打刻できません。お店の近くで、もう一度押してください。', 'too_far');
        }
    }
    recordPunch($staff, $kind, $via);
}

/** 打刻を1件、記録する（出勤中の二重の出勤・出勤していない退勤は断る）。成功の返事を返して終わる。 */
function recordPunch(array $staff, string $kind, string $via): never
{
    $last = lastPunch((int) $staff['id']);
    $working = $last !== null && $last['kind'] === 'in';
    $stale = $working && strtotime((string) $last['at'] . ' ' . TZ) < time() - 16 * 3600; // 退勤を押し忘れたまま、翌日になった
    if ($kind === 'in' && $working && !$stale) {
        throw new HttpError(409, 'すでに出勤中です。', 'already_in');
    }
    if ($kind === 'out' && !$working) {
        throw new HttpError(409, 'まだ出勤していません。', 'not_in');
    }
    db()->prepare('INSERT INTO punches (staff_id, kind, via, at) VALUES (?, ?, ?, ?)')->execute([(int) $staff['id'], $kind, $via, nowSql()]);
    json(200, ['ok' => true, 'kind' => $kind, 'time' => now()->format('H:i'), 'name' => (string) $staff['name']]);
}

/** お店に貼るQRコードを読み込んだときのページ。スタッフの名前の一覧が出て、自分の名前を押して打刻する（GPSなし・事前のリンクも要らない）。 */
function handleQrPage(string $qr): never
{
    $ip = clientIp();
    if (rateLimited('qr-page:' . $ip, 200, 600)) {
        http_response_code(429);
        securityHeaders(true);
        echo pageShell('しばらくお待ちください', '<main class="wrap"><p>アクセスが多すぎます。少したってから、もう一度開いてください。</p></main>');
        exit;
    }
    $st = db()->prepare('SELECT id, name FROM stores WHERE qr_hash = ?');
    $st->execute([hashToken($qr)]);
    $store = isValidToken($qr) ? $st->fetch() : false;
    if (!$store) {
        if (rateLimited('qr-miss:' . $ip, 20, 600)) {
            http_response_code(429);
            exit;
        }
        notFoundPage();
    }
    $rows = db()->prepare('SELECT id, name FROM staff WHERE store_id = ? AND active = 1 ORDER BY id');
    $rows->execute([(int) $store['id']]);
    $list = '';
    foreach ($rows->fetchAll() as $r) {
        $last = lastPunch((int) $r['id']);
        $working = $last !== null && $last['kind'] === 'in';
        $since = $working ? substr((string) $last['at'], 11, 5) : '';
        $list .= '<li class="qr-row" data-staff="' . (int) $r['id'] . '" data-working="' . ($working ? '1' : '0') . '">'
            . '<div><strong>' . h((string) $r['name']) . '</strong><br><span class="muted small qr-status">' . ($working ? '出勤中です（' . h($since) . '〜）' : 'いまは、退勤しています。') . '</span></div>'
            . '<button type="button" class="btn primary" data-action="qr-punch">' . ($working ? '退勤する' : '出勤する') . '</button></li>';
    }
    if ($list === '') {
        $list = '<li class="muted">スタッフが、まだ登録されていません。</li>';
    }
    $body = '<main class="wrap"><header><p class="muted">' . h((string) $store['name']) . '</p><h1>タイムカード</h1></header>'
        . '<section class="card" id="qr" data-qr="' . h($qr) . '">'
        . '<p class="muted">自分の名前の、ボタンを押してください。</p>'
        . '<ul class="qr-list">' . $list . '</ul>'
        . '<p id="punch-msg" class="msg" role="status" aria-live="polite"></p></section></main>';
    securityHeaders(true);
    header('Content-Type: text/html; charset=utf-8');
    echo pageShell('タイムカード', $body);
    exit;
}

/** お店のQRコードのページからの打刻（名前を選ぶ。GPSなし）。 */
function handleQrPunch(string $qr): never
{
    $ip = clientIp();
    if (rateLimited('qr-punch:' . $ip, 120, 600)) {
        throw new HttpError(429, '少したってから、もう一度お試しください。', 'rate_limited');
    }
    $origin = (string) ($_SERVER['HTTP_ORIGIN'] ?? '');
    if ($origin !== '') {
        $host = (string) ($_SERVER['HTTP_HOST'] ?? '');
        if (parse_url($origin, PHP_URL_HOST) !== preg_replace('/:\d+$/', '', $host)) {
            throw new HttpError(403, '送信元がちがいます。', 'forbidden');
        }
    }
    $st = db()->prepare('SELECT id FROM stores WHERE qr_hash = ?');
    $st->execute([hashToken($qr)]);
    $store = isValidToken($qr) ? $st->fetch() : false;
    if (!$store) {
        rateLimited('qr-miss:' . $ip, 20, 600);
        throw new HttpError(403, 'このQRコードは、使えなくなっています。お店の人に、確認してください。', 'qr_invalid');
    }
    if (rateLimited('qr-punch-store:' . hashToken($qr), 600, 600)) {
        throw new HttpError(429, '少したってから、もう一度お試しください。', 'rate_limited');
    }
    $b = readJsonBody();
    $kind = $b['kind'] ?? null;
    $sid = $b['staffId'] ?? null;
    if (($kind !== 'in' && $kind !== 'out') || !is_int($sid)) {
        throw new HttpError(400, '出勤か退勤かが、正しくありません。', 'bad_request');
    }
    $q = db()->prepare('SELECT id, name FROM staff WHERE id = ? AND store_id = ? AND active = 1');
    $q->execute([$sid, (int) $store['id']]);
    $staff = $q->fetch();
    if (!$staff) {
        throw new HttpError(404, 'この名前は、使えなくなっています。ページを開き直してください。', 'not_found');
    }
    recordPunch($staff, $kind, 'qr');
}
