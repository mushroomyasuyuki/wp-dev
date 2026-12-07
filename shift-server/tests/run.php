<?php
declare(strict_types=1);

// サーバーの通しテスト。PHPの組み込みサーバーを起動し、本物のHTTPリクエストで確かめる。
//   php tests/run.php
// 環境変数：SHIFT_TEST_DSN / SHIFT_TEST_USER / SHIFT_TEST_PASS（テスト用のMySQL。中身は消される）

$root = dirname(__DIR__);
$dsn = getenv('SHIFT_TEST_DSN') ?: 'mysql:unix_socket=/tmp/claude-0/mdb/sock;dbname=shifttest;charset=utf8mb4';
$user = getenv('SHIFT_TEST_USER') ?: 'shift';
$pass = getenv('SHIFT_TEST_PASS') ?: 'testpass';

// ---- 対象の切り替え ----
//   単体のサーバー：php tests/run.php
//   WordPressのプラグイン：SHIFT_TEST_TARGET=wp SHIFT_TEST_WPDIR=... SHIFT_TEST_WPURL=... SHIFT_TEST_KEY=... php tests/run.php
$wpMode = getenv('SHIFT_TEST_TARGET') === 'wp';
$urlPrefix = $wpMode ? '/shift-app' : '';
$tablePrefix = $wpMode ? (getenv('SHIFT_TEST_TABLE_PREFIX') ?: 'wp_shiftapp_') : '';

/** テスト用のPDO：SQLの中のテーブル名を、WordPress では接頭辞つきに置き換える。 */
class TestPdo extends PDO
{
    public static string $prefix = '';

    public static function rw(string $sql): string
    {
        if (self::$prefix === '') {
            return $sql;
        }
        return (string) preg_replace('/\b(FROM|JOIN|INTO|UPDATE|TABLE(?:\s+IF\s+NOT\s+EXISTS|\s+IF\s+EXISTS)?)(\s+)(stores|staff|periods|availability|submissions|rate_limits)\b/i', '$1$2`' . self::$prefix . '$3`', $sql);
    }

    public function query(string $query, ?int $fetchMode = null, mixed ...$fetchModeArgs): PDOStatement|false
    {
        return $fetchMode === null ? parent::query(self::rw($query)) : parent::query(self::rw($query), $fetchMode, ...$fetchModeArgs);
    }

    public function prepare(string $query, array $options = []): PDOStatement|false
    {
        return parent::prepare(self::rw($query), $options);
    }

    public function exec(string $statement): int|false
    {
        return parent::exec(self::rw($statement));
    }
}
TestPdo::$prefix = $tablePrefix;

$tmp = sys_get_temp_dir() . '/shift-test-' . bin2hex(random_bytes(4));
mkdir($tmp . '/app', 0700, true);
foreach (glob($root . '/app/*.{php,sql}', GLOB_BRACE) as $f) {
    copy($f, $tmp . '/app/' . basename($f));
}
$pepper = bin2hex(random_bytes(32));
$setupSecret = bin2hex(random_bytes(32));
file_put_contents($tmp . '/app/config.php', '<?php return ' . var_export([
    'db_dsn' => $dsn, 'db_user' => $user, 'db_pass' => $pass, 'pepper' => $pepper, 'setup_secret' => $setupSecret,
], true) . ';');

$pdo = new TestPdo($dsn, $user, $pass, [PDO::ATTR_ERRMODE => PDO::ERRMODE_EXCEPTION]);
if (!$wpMode) {
    $pdo->exec('SET FOREIGN_KEY_CHECKS=0');
    foreach (['punches', 'availability', 'submissions', 'periods', 'staff', 'stores', 'rate_limits'] as $t) {
        $pdo->exec("DROP TABLE IF EXISTS $t");
    }
    $pdo->exec('SET FOREIGN_KEY_CHECKS=1');
}

if ($wpMode) {
    $port = (int) parse_url((string) getenv('SHIFT_TEST_WPURL'), PHP_URL_PORT);
    $proc = null;
} else {
    $port = random_int(20000, 40000);
    $proc = proc_open(
        [PHP_BINARY, '-S', "127.0.0.1:$port", '-t', $root . '/public', $root . '/public/index.php'],
        [1 => ['file', $tmp . '/server.log', 'a'], 2 => ['file', $tmp . '/server.log', 'a']],
        $pipes,
        $root . '/public',
        ['SHIFT_APP_DIR' => $tmp . '/app', 'PATH' => getenv('PATH') ?: '/usr/bin']
    );
}
register_shutdown_function(function () use ($proc, $tmp) {
    if ($proc !== null) {
        proc_terminate($proc);
    }
    @exec('rm -rf ' . escapeshellarg($tmp));
});
usleep(600000);

$pass = 0;
$fail = 0;
function check(string $name, bool $ok, string $detail = ''): void
{
    global $pass, $fail;
    if ($ok) {
        $pass++;
        echo "  ok   $name\n";
    } else {
        $fail++;
        echo "  FAIL $name  $detail\n";
    }
}

/** @return array{status:int,body:string,json:?array,headers:array<string,string>} */
function http(string $method, string $path, ?array $json = null, array $headers = [], ?string $raw = null, string $ctype = 'application/json'): array
{
    global $port;
    $h = ['Accept: */*'];
    foreach ($headers as $k => $v) {
        $h[] = "$k: $v";
    }
    $body = $raw ?? ($json === null ? null : json_encode($json, JSON_UNESCAPED_UNICODE));
    if ($body !== null) {
        $h[] = 'Content-Type: ' . $ctype;
    }
    $ctx = stream_context_create(['http' => ['method' => $method, 'header' => implode("\r\n", $h), 'content' => $body ?? '', 'ignore_errors' => true, 'timeout' => 10]]);
    $res = @file_get_contents("http://127.0.0.1:$port" . $GLOBALS['urlPrefix'] . $path, false, $ctx);
    $status = 0;
    $rh = [];
    foreach ($http_response_header ?? [] as $line) {
        if (preg_match('#^HTTP/\S+ (\d+)#', $line, $m)) {
            $status = (int) $m[1];
        } elseif (str_contains($line, ':')) {
            [$k, $v] = explode(':', $line, 2);
            $rh[strtolower(trim($k))] = trim($v);
        }
    }
    $res = $res === false ? '' : $res;
    return ['status' => $status, 'body' => $res, 'json' => json_decode($res, true), 'headers' => $rh];
}

if ($wpMode) {
    // WordPress では、管理画面で接続キーを作る（その動作は tests/run-wp.php で別に確かめる）。ここでは、作ってあるキーを使う。
    $key = (string) getenv('SHIFT_TEST_KEY');
} else {
    echo "== 初期設定 ==\n";
    $r = http('GET', '/setup');
    check('/setup の画面が出る', $r['status'] === 200 && str_contains($r['body'], '初期設定'));
    $r = http('POST', '/setup', null, [], 'secret=wrong&store=x', 'application/x-www-form-urlencoded');
    check('まちがった合言葉は断られる', $r['status'] === 403);
    $r = http('POST', '/setup', null, [], 'secret=' . $setupSecret . '&store=' . urlencode('テスト食堂'), 'application/x-www-form-urlencoded');
    check('合言葉が合えば、テーブルと接続キーができる', $r['status'] === 200 && preg_match('#class="key" id="key">([A-Za-z0-9_-]{43})<#', $r['body'], $km) === 1);
    $key = $km[1] ?? '';
    $r = http('GET', '/setup');
    check('初期設定のあとは、/setup が使えない', $r['status'] === 404);
}
$stored = $pdo->query('SELECT key_hash FROM stores')->fetchColumn();
check('接続キーそのものは、保存されない', $stored !== $key && strlen((string) $stored) === 64);

$auth = ['Authorization' => 'Bearer ' . $key];

echo "== 店長のAPI：認証 ==\n";
check('キーなしは 401', http('POST', '/api/v1/connect')['status'] === 401);
check('まちがったキーは 401', http('POST', '/api/v1/connect', null, ['Authorization' => 'Bearer ' . str_repeat('a', 43)])['status'] === 401);
check('形式がちがうキーは 401', http('POST', '/api/v1/connect', null, ['Authorization' => 'Bearer short'])['status'] === 401);
$r = http('POST', '/api/v1/connect', null, $auth);
check('正しいキーで接続できる', $r['status'] === 200 && ($r['json']['storeName'] ?? '') === ($wpMode ? (getenv('SHIFT_TEST_STORE_NAME') ?: 'テストサイト') : 'テスト食堂'));
check('GETでconnectは使えない（404）', http('GET', '/api/v1/connect', null, $auth)['status'] === 404);

echo "== スタッフの登録 ==\n";
$r = http('PUT', '/api/v1/staff', ['staff' => [['id' => 's1', 'name' => 'やす', 'active' => true], ['id' => 's2', 'name' => 'ゆき', 'active' => true]]], $auth);
$t1 = $r['json']['tokens']['s1'] ?? '';
$t2 = $r['json']['tokens']['s2'] ?? '';
check('新しいスタッフに専用リンクのトークンが返る', $r['status'] === 200 && strlen($t1) === 43 && strlen($t2) === 43 && $t1 !== $t2);
$r = http('PUT', '/api/v1/staff', ['staff' => [['id' => 's1', 'name' => 'やす', 'active' => true], ['id' => 's2', 'name' => 'ゆき（変更）', 'active' => true]]], $auth);
check('2回目はトークンを返さない（更新のみ。空のオブジェクト {} で返す）', $r['status'] === 200 && ($r['json']['tokens'] ?? ['x']) === [] && str_contains($r['body'], '"tokens":{}'));
check('トークンはハッシュで保存される', (int) $pdo->query("SELECT COUNT(*) FROM staff WHERE token_hash = '$t1'")->fetchColumn() === 0);
check('不正なスタッフID（記号）は 400', http('PUT', '/api/v1/staff', ['staff' => [['id' => "s1';--", 'name' => 'x', 'active' => true]]], $auth)['status'] === 400);
check('名前が空は 400', http('PUT', '/api/v1/staff', ['staff' => [['id' => 's9', 'name' => '   ', 'active' => true]]], $auth)['status'] === 400);
check('IDの重なりは 400', http('PUT', '/api/v1/staff', ['staff' => [['id' => 's9', 'name' => 'a', 'active' => true], ['id' => 's9', 'name' => 'b', 'active' => true]]], $auth)['status'] === 400);
check('JSONでない送信は 415', http('PUT', '/api/v1/staff', null, $auth, 'x=1', 'text/plain')['status'] === 415);
check('こわれたJSONは 400', http('PUT', '/api/v1/staff', null, $auth, '{bad', 'application/json')['status'] === 400);
check('大きすぎる送信は 413', http('PUT', '/api/v1/staff', null, $auth, str_repeat('a', 300000), 'application/json')['status'] === 413);
check('名前の SQL インジェクションは、そのまま文字として保存される', (function () use ($auth, $pdo) {
    $evil = "x'); DROP TABLE staff;--";
    $r = http('PUT', '/api/v1/staff', ['staff' => [['id' => 's1', 'name' => 'やす', 'active' => true], ['id' => 's2', 'name' => 'ゆき', 'active' => true], ['id' => 's3', 'name' => $evil, 'active' => true]]], $auth);
    $n = $pdo->query("SELECT name FROM staff WHERE ext_id = 's3'")->fetchColumn();
    return $r['status'] === 200 && $n === mb_substr($evil, 0, 20) && (int) $pdo->query('SELECT COUNT(*) FROM staff')->fetchColumn() === 3;
})());

echo "== 月の登録 ==\n";
$days = [];
for ($d = 1; $d <= 31; $d++) {
    $wd = (int) date('w', strtotime(sprintf('2027-01-%02d', $d)));
    $days[] = ['d' => $d, 'closed' => $wd === 3, 'holiday' => $d === 1 ? '元日' : ($d === 11 ? '成人の日' : null)];
}
$period = ['year' => 2027, 'month' => 1, 'status' => 'collecting', 'deadline' => '2999-12-31', 'allowViewAll' => true, 'days' => $days];
$r = http('PUT', '/api/v1/periods/p1', $period, $auth);
check('月を登録できる', $r['status'] === 200);
check('不正な月は 400', http('PUT', '/api/v1/periods/p9', ['year' => 2027, 'month' => 13, 'status' => 'collecting', 'days' => []], $auth)['status'] === 400);
check('不正な状態は 400', http('PUT', '/api/v1/periods/p9', ['year' => 2027, 'month' => 1, 'status' => 'hack', 'days' => $days], $auth)['status'] === 400);
check('不正な締切（2/30）は 400', http('PUT', '/api/v1/periods/p9', array_merge($period, ['deadline' => '2027-02-30']), $auth)['status'] === 400);
check('不正な締切は、月を登録しない', (int) $pdo->query("SELECT COUNT(*) FROM periods WHERE ext_id = 'p9'")->fetchColumn() === 0);

echo "== スタッフのページ ==\n";
$r = http('GET', '/s/' . $t1);
check('専用リンクでページが開く', $r['status'] === 200 && str_contains($r['body'], 'やすさんのページ') && str_contains($r['body'], '1月分の希望を入力'));
check('休業日（水曜）は押せない', str_contains($r['body'], 'cell closed'));
check('祝日名が出る', str_contains($r['body'], '元日') && str_contains($r['body'], '成人の日'));
check('他のスタッフの名前は出ない', !str_contains($r['body'], 'ゆきさん'));
$hd = $r['headers'];
check('セキュリティヘッダー（CSP・no-referrer・nosniff・no-store・DENY）', str_contains($hd['content-security-policy'] ?? '', "default-src 'none'") && ($hd['referrer-policy'] ?? '') === 'no-referrer'
    && ($hd['x-content-type-options'] ?? '') === 'nosniff' && ($hd['cache-control'] ?? '') === 'no-store' && ($hd['x-frame-options'] ?? '') === 'DENY' && str_contains($hd['x-robots-tag'] ?? '', 'noindex'));
check('ページに、インラインのスクリプトがない（CSPで動かせる）', !preg_match('#<script(?![^>]*\bsrc=)#i', $r['body']) && !preg_match('# on(click|load|error)=#i', $r['body']));
check('他人のトークン（でたらめ）は 404', http('GET', '/s/' . str_repeat('A', 43))['status'] === 404);
check('形式がちがうトークンは 404', http('GET', '/s/abc')['status'] === 404);
check('SQL風のトークンも 404', http('GET', '/s/' . rawurlencode("' OR 1=1 --"))['status'] === 404);

echo "== 希望の提出 ==\n";
$submit = fn (string $t, array $body, array $h = []) => http('POST', '/s/' . $t . '/availability', $body, $h);
$r = $submit($t1, ['period' => 'p1', 'days' => ['1' => 1, '2' => 2, '4' => 3, '5' => 1, '6' => 1], 'note' => '1/15は18時まで']);
check('希望を提出できる', $r['status'] === 200 && ($r['json']['saved'] ?? -1) === 4); // 6日（水曜・休業）は無視される
$rows = $pdo->query('SELECT day, value FROM availability a JOIN staff s ON s.id = a.staff_id WHERE s.ext_id = "s1" ORDER BY day')->fetchAll(PDO::FETCH_KEY_PAIR);
check('保存内容が合う（休業日は保存されない）', $rows === [1 => 1, 2 => 2, 4 => 3, 5 => 1], json_encode($rows));
$r = $submit($t1, ['period' => 'p1', 'days' => ['1' => 3], 'note' => '']);
check('提出し直すと、前の内容は置き換わる', $r['status'] === 200 && $pdo->query('SELECT COUNT(*) FROM availability a JOIN staff s ON s.id=a.staff_id WHERE s.ext_id="s1"')->fetchColumn() == 1);
$submit($t1, ['period' => 'p1', 'days' => ['1' => 1, '2' => 2, '4' => 3, '5' => 1], 'note' => '1/15は18時まで<script>']);
$r = http('GET', '/s/' . $t1);
check('入力したメモは、エスケープして表示される', str_contains($r['body'], '1/15は18時まで&lt;script&gt;') && !str_contains($r['body'], '<script>1'));
check('提出済みの表示が出る', str_contains($r['body'], '提出済みです'));
check('提出済みなら、ボタンは「✓ 提出済み」（緑）', str_contains($r['body'], 'btn primary done') && str_contains($r['body'], '✓ 提出済み'));
$r2 = http('GET', '/s/' . $t2);
check('未提出なら、ボタンは「この内容で提出する」（青緑）', !str_contains($r2['body'], 'btn primary done') && str_contains($r2['body'], 'この内容で提出する'));
check('範囲外の日は 400', $submit($t1, ['period' => 'p1', 'days' => ['32' => 1]])['status'] === 400);
check('0日は 400', $submit($t1, ['period' => 'p1', 'days' => ['0' => 1]])['status'] === 400);
check('値が範囲外（4）は 400', $submit($t1, ['period' => 'p1', 'days' => ['3' => 4]])['status'] === 400);
check('値が文字列は 400', $submit($t1, ['period' => 'p1', 'days' => ['3' => '1']])['status'] === 400);
check('日のキーが数字でないと 400', $submit($t1, ['period' => 'p1', 'days' => ['1abc' => 1]])['status'] === 400);
check('存在しない月は 409', $submit($t1, ['period' => 'nope', 'days' => ['3' => 1]])['status'] === 409);
check('月の指定が不正（記号）は 400', $submit($t1, ['period' => "p1' OR '1", 'days' => ['3' => 1]])['status'] === 400);
check('でたらめなトークンでの提出は 404', $submit(str_repeat('B', 43), ['period' => 'p1', 'days' => ['3' => 1]])['status'] === 404);
check('他のサイトからの送信（Origin違い）は 403', $submit($t1, ['period' => 'p1', 'days' => ['3' => 1]], ['Origin' => 'https://evil.example'])['status'] === 403);
$r = $submit($t2, ['period' => 'p1', 'days' => ['1' => 1, '2' => 1, '4' => 1], 'note' => '']);
check('別のスタッフも提出できる', $r['status'] === 200);
check('他のスタッフの希望は、混ざらない', (int) $pdo->query('SELECT COUNT(*) FROM availability a JOIN staff s ON s.id=a.staff_id WHERE s.ext_id="s1"')->fetchColumn() === 4);

echo "== 締切 ==\n";
http('PUT', '/api/v1/periods/p2', ['year' => 2027, 'month' => 2, 'status' => 'collecting', 'deadline' => '2000-01-01', 'allowViewAll' => true, 'days' => array_map(fn ($d) => ['d' => $d, 'closed' => false, 'holiday' => null], range(1, 28))], $auth);
check('締切を過ぎた月は 409', $submit($t1, ['period' => 'p2', 'days' => ['3' => 1]])['status'] === 409);
$r = http('GET', '/s/' . $t1);
check('締切を過ぎた月は、入力できない表示になる', str_contains($r['body'], '締切を過ぎました'));
$pdo->exec("INSERT INTO submissions (period_id, staff_id, note, submitted_at) SELECT p.id, s.id, '', '2000-01-01 00:00:00' FROM periods p JOIN staff s ON s.store_id = p.store_id WHERE p.ext_id = 'p2' AND s.ext_id = 's1'");
$r = http('GET', '/s/' . $t1);
preg_match('#<section class="card" data-period="p2".*?</section>#s', $r['body'], $m2);
$sec2 = $m2[0] ?? '';
check('締切後は、提出済みでも「何度でも直せます」を出さない（2月の枠だけを見る）', str_contains($sec2, '提出済みです') && !str_contains($sec2, '何度でも直せます'), substr($sec2, 0, 200));

echo "== 希望の取り込み（店長） ==\n";
$r = http('GET', '/api/v1/periods/p1/availability', null, $auth);
$byStaff = [];
foreach ($r['json']['submissions'] ?? [] as $s) {
    $byStaff[$s['staff']] = $s;
}
check('提出した2人の希望を取り込める', $r['status'] === 200 && count($byStaff) === 2);
check('内容が合う（やす：1日○・2日△・4日×・5日○）', ($byStaff['s1']['days'] ?? []) === ['1' => 1, '2' => 2, '4' => 3, '5' => 1] && str_starts_with($byStaff['s1']['note'] ?? '', '1/15'));
check('認証なしでは取り込めない', http('GET', '/api/v1/periods/p1/availability')['status'] === 401);
check('存在しない月は 404', http('GET', '/api/v1/periods/zzz/availability', null, $auth)['status'] === 404);

echo "== 確定シフトの公開 ==\n";
$types = [['id' => 't1', 'name' => '早番', 'start' => 540, 'end' => 900, 'color' => 0], ['id' => 't2', 'name' => '遅番', 'start' => 900, 'end' => 1320, 'color' => 1]];
$asg = [['day' => 4, 'staff' => 's1', 'type' => 't1'], ['day' => 5, 'staff' => 's1', 'type' => 't2'], ['day' => 4, 'staff' => 's2', 'type' => 't2']];
check('不正な担当（存在しないスタッフ）は 400', http('PUT', '/api/v1/periods/p1/schedule', ['types' => $types, 'assignments' => [['day' => 4, 'staff' => 'zz', 'type' => 't1']]], $auth)['status'] === 400);
check('範囲外の日は 400', http('PUT', '/api/v1/periods/p1/schedule', ['types' => $types, 'assignments' => [['day' => 40, 'staff' => 's1', 'type' => 't1']]], $auth)['status'] === 400);
check('存在しない区分は 400', http('PUT', '/api/v1/periods/p1/schedule', ['types' => $types, 'assignments' => [['day' => 4, 'staff' => 's1', 'type' => 'zz']]], $auth)['status'] === 400);
$r = http('PUT', '/api/v1/periods/p1/schedule', ['types' => $types, 'assignments' => $asg], $auth);
check('確定シフトを公開できる', $r['status'] === 200);
$r = http('GET', '/s/' . $t1);
check('スタッフのページに確定シフトが出る', str_contains($r['body'], '1月のシフト（確定）') && str_contains($r['body'], '2日') && str_contains($r['body'], '早番 9:00〜15:00') && str_contains($r['body'], '遅番 15:00〜22:00'));
check('「全員の表」には、全員の名前が出る', str_contains($r['body'], '全員の表を見る') && str_contains($r['body'], 'ゆき'));
check('確定した月は、希望の入力欄がなくなる', !str_contains($r['body'], '1月分の希望を入力'), substr(preg_replace('/\s+/', ' ', strip_tags($r['body'])), 0, 300));
http('PUT', '/api/v1/periods/p1', array_merge($period, ['status' => 'published', 'allowViewAll' => false]), $auth);
$r = http('GET', '/s/' . $t1);
check('全員の表を見せない設定では、他の人の名前が出ない', !str_contains($r['body'], '全員の表を見る') && !str_contains($r['body'], 'ゆき'));
http('PUT', '/api/v1/periods/p1', array_merge($period, ['status' => 'draft']), $auth);
$r = http('GET', '/s/' . $t1);
check('確定を取り消す（下書きに戻す）と、シフトが見えなくなる', !str_contains($r['body'], '1月のシフト（確定）'));
check('下書きに戻すと、保存されていた確定内容も消える', $pdo->query("SELECT schedule_json FROM periods WHERE ext_id = 'p1'")->fetchColumn() === null);

echo "== 専用リンクの作り直し・削除 ==\n";
$r = http('POST', '/api/v1/staff/s1/token', null, $auth);
$t1new = $r['json']['token'] ?? '';
check('リンクを作り直せる', $r['status'] === 200 && strlen($t1new) === 43 && $t1new !== $t1);
check('古いリンクはすぐに使えなくなる', http('GET', '/s/' . $t1)['status'] === 404);
check('新しいリンクは使える', http('GET', '/s/' . $t1new)['status'] === 200);
check('存在しないスタッフのリンク作り直しは 404', http('POST', '/api/v1/staff/none/token', null, $auth)['status'] === 404);
$r = http('DELETE', '/api/v1/staff/s2', null, $auth);
check('スタッフを削除できる', $r['status'] === 200 && http('GET', '/s/' . $t2)['status'] === 404);
check('削除すると、その人の希望も消える', (int) $pdo->query('SELECT COUNT(*) FROM availability')->fetchColumn() === 4);

echo "== 回数制限・その他 ==\n";
check('/healthz は動く（中身を見せない）', ($r = http('GET', '/healthz'))['status'] === 200 && $r['json'] === ['ok' => true]);
check('存在しない道は 404', http('GET', '/nothing')['status'] === 404);
check('管理用の道は、キーなしで 401', http('GET', '/api/v1/unknown')['status'] === 401);
$limited = false;
for ($i = 0; $i < 35; $i++) {
    if (http('GET', '/s/' . str_repeat('C', 43))['status'] === 429) {
        $limited = true;
        break;
    }
}
check('存在しないリンクを何度も試すと、429 で止まる', $limited);
$limited = false;
for ($i = 0; $i < 30; $i++) {
    if (http('POST', '/api/v1/connect', null, ['Authorization' => 'Bearer ' . str_repeat('z', 43)])['status'] === 429) {
        $limited = true;
        break;
    }
}
check('まちがったキーを何度も試すと、429 で止まる', $limited);
check('エラー応答に、内部の情報（ファイル名・SQL）が出ない', (function () {
    $r = http('GET', '/s/' . str_repeat('D', 43));
    return !preg_match('#(\.php|PDO|SQLSTATE|Stack trace)#', $r['body']);
})());

echo "\n結果：成功 {$pass}、失敗 {$fail}\n";
exit($fail === 0 ? 0 : 1);
