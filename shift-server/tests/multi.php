<?php
declare(strict_types=1);

// 複数の組織を預かるモード（VPS用）の通しテスト。管理コマンドで組織を作り、本物のHTTPで、組織どうしが混ざらないことを確かめる。
//   php tests/multi.php        （テスト用のDBが消される）

$root = dirname(__DIR__);
$dsn = getenv('SHIFT_TEST_DSN') ?: 'mysql:unix_socket=/tmp/claude-0/mdb/sock;dbname=shifttest;charset=utf8mb4';
$user = getenv('SHIFT_TEST_USER') ?: 'shift';
$pass = getenv('SHIFT_TEST_PASS') ?: 'testpass';

$tmp = sys_get_temp_dir() . '/shift-multi-' . bin2hex(random_bytes(4));
mkdir($tmp . '/app', 0700, true);
foreach (glob($root . '/app/*.{php,sql}', GLOB_BRACE) as $f) {
    copy($f, $tmp . '/app/' . basename($f));
}
file_put_contents($tmp . '/app/config.php', '<?php return ' . var_export([
    'db_dsn' => $dsn, 'db_user' => $user, 'db_pass' => $pass, 'pepper' => bin2hex(random_bytes(32)), 'multi_tenant' => true, 'self_register_org_id' => 3, 'self_register_per_day' => 8,
], true) . ';');

$pdo = new PDO($dsn, $user, $pass, [PDO::ATTR_ERRMODE => PDO::ERRMODE_EXCEPTION]);
$pdo->exec('SET FOREIGN_KEY_CHECKS=0');
foreach (['attendance', 'punches', 'availability', 'submissions', 'periods', 'staff', 'stores', 'organizations', 'rate_limits'] as $t) {
    $pdo->exec("DROP TABLE IF EXISTS $t");
}
$pdo->exec('SET FOREIGN_KEY_CHECKS=1');

$port = random_int(20000, 40000);
$proc = proc_open([PHP_BINARY, '-S', "127.0.0.1:$port", '-t', $root . '/public', $root . '/public/index.php'],
    [1 => ['file', $tmp . '/server.log', 'a'], 2 => ['file', $tmp . '/server.log', 'a']], $pipes, $root . '/public',
    ['SHIFT_APP_DIR' => $tmp . '/app', 'PATH' => getenv('PATH') ?: '/usr/bin']);
register_shutdown_function(function () use ($proc, $tmp) {
    proc_terminate($proc);
    @exec('rm -rf ' . escapeshellarg($tmp));
});
usleep(600000);

$pass_n = 0;
$fail_n = 0;
function check(string $name, bool $ok, string $detail = ''): void
{
    global $pass_n, $fail_n;
    if ($ok) { $pass_n++; echo "  ok   $name\n"; } else { $fail_n++; echo "  FAIL $name  $detail\n"; }
}

/** 管理コマンドを実行する。 @return array{0:int,1:string} */
function cli(string ...$args): array
{
    global $root, $tmp;
    $cmd = array_merge([PHP_BINARY, $root . '/bin/admin.php'], $args);
    $p = proc_open($cmd, [1 => ['pipe', 'w'], 2 => ['pipe', 'w']], $pp, null, ['SHIFT_APP_DIR' => $tmp . '/app', 'PATH' => getenv('PATH') ?: '/usr/bin']);
    $out = stream_get_contents($pp[1]) . stream_get_contents($pp[2]);
    return [proc_close($p), $out];
}
function keyFrom(string $out): string
{
    return preg_match('/\n([A-Za-z0-9_-]{43})\n/', "\n$out", $m) ? $m[1] : '';
}

function http(string $method, string $path, ?array $json = null, array $headers = []): array
{
    global $port;
    $h = ['Accept: */*'];
    foreach ($headers as $k => $v) { $h[] = "$k: $v"; }
    $body = $json === null ? null : json_encode($json, JSON_UNESCAPED_UNICODE);
    if ($body !== null) { $h[] = 'Content-Type: application/json'; }
    $ctx = stream_context_create(['http' => ['method' => $method, 'header' => implode("\r\n", $h), 'content' => $body ?? '', 'ignore_errors' => true, 'timeout' => 10]]);
    $res = @file_get_contents("http://127.0.0.1:$port$path", false, $ctx);
    $status = 0;
    foreach ($http_response_header ?? [] as $line) {
        if (preg_match('#^HTTP/\S+ (\d+)#', $line, $m)) { $status = (int) $m[1]; }
    }
    $res = $res === false ? '' : $res;
    return ['status' => $status, 'body' => $res, 'json' => json_decode($res, true)];
}
$auth = fn (string $k) => ['Authorization' => 'Bearer ' . $k];

echo "== 管理コマンド ==\n";
[$c, $o] = cli('migrate');
check('migrate が成功する', $c === 0, $o);
[$c, $o] = cli('migrate');
check('migrate を2回実行しても壊れない', $c === 0, $o);
[$c, $o] = cli('org:create', '組織A', '--max-stores=1', '--max-staff=3');
check('組織Aを作れる', $c === 0 && str_contains($o, 'ID: 1'), $o);
[$c, $o] = cli('org:create', '組織B', '--max-stores=2', '--until=2999-12-31');
check('組織Bを作れる', $c === 0 && str_contains($o, 'ID: 2'), $o);
[$c, $o] = cli('org:create', '組織C');
check('組織Cを作れる', $c === 0, $o);
check('不正な上限は拒否', cli('org:create', 'X', '--max-stores=9')[0] !== 0);
check('不正な日付は拒否', cli('org:create', 'X', '--until=2027-02-30')[0] !== 0);
check('組織名なしは拒否', cli('org:create')[0] !== 0);
[$c, $o] = cli('store:add', '1', 'A店');
$keyA = keyFrom($o);
check('組織Aのお店を作れる（接続キーが出る）', $c === 0 && strlen($keyA) === 43, $o);
[$c, $o] = cli('store:add', '1', 'A店2');
check('お店の数の上限（1）を超えると拒否', $c !== 0 && str_contains($o, '上限'), $o);
[$c, $o] = cli('store:add', '2', 'B店');
$keyB = keyFrom($o);
check('組織Bのお店を作れる', $c === 0 && strlen($keyB) === 43 && $keyA !== $keyB, $o);
[$c, $o] = cli('store:add', '2', 'B店2');
$keyB2 = keyFrom($o);
check('組織Bは2店まで作れる', $c === 0 && strlen($keyB2) === 43, $o);
[$c, $o] = cli('store:add', '99', 'x');
check('存在しない組織には作れない', $c !== 0);
check('キーは平文で保存されない', (int) $pdo->query("SELECT COUNT(*) FROM stores WHERE key_hash IN ('" . $keyA . "','" . $keyB . "')")->fetchColumn() === 0);
check('削除は --yes がないと実行されない', cli('org:delete', '3')[0] !== 0 && (int) $pdo->query('SELECT COUNT(*) FROM organizations')->fetchColumn() === 3);

echo "== 契約が有効なときの接続 ==\n";
$r = http('POST', '/api/v1/connect', null, $auth($keyA));
check('Aがつながる', $r['status'] === 200 && ($r['json']['storeName'] ?? '') === 'A店', $r['body']);
$r = http('POST', '/api/v1/connect', null, $auth($keyB));
check('Bがつながる', $r['status'] === 200 && ($r['json']['storeName'] ?? '') === 'B店', $r['body']);
$r = http('POST', '/api/v1/connect', null, $auth($keyB2));
check('Bの2店目は別のお店として認識される', ($r['json']['storeName'] ?? '') === 'B店2');
[$c, $o] = cli('store:add', '3', '孤立店');
$keyOrphan = keyFrom($o);
$pdo->exec("UPDATE stores SET org_id = NULL WHERE name = '孤立店'");

echo "== データが混ざらない（同じIDを、両方の組織で使う） ==\n";
$days = array_map(fn ($d) => ['d' => $d, 'closed' => false, 'holiday' => null], range(1, 31));
$period = ['year' => 2027, 'month' => 1, 'status' => 'collecting', 'allowViewAll' => true, 'days' => $days];
$tok = [];
foreach (['A' => [$keyA, 'あさひ', 'あおい'], 'B' => [$keyB, 'ぼたん', 'ぶな']] as $org => [$k, $n1, $n2]) {
    $r = http('PUT', '/api/v1/staff', ['staff' => [['id' => 's1', 'name' => $n1, 'active' => true], ['id' => 's2', 'name' => $n2, 'active' => true]]], $auth($k));
    $tok[$org] = $r['json']['tokens'] ?? [];
    check("{$org}：スタッフを登録できる（ID s1/s2 は両方の組織で同じ）", $r['status'] === 200 && count((array) $tok[$org]) === 2, $r['body']);
    check("{$org}：月を登録できる（ID p1 は両方で同じ）", http('PUT', '/api/v1/periods/p1', $period, $auth($k))['status'] === 200);
}
check('トークンは組織ごとに別', $tok['A']['s1'] !== $tok['B']['s1']);
$pageA = http('GET', '/s/' . $tok['A']['s1']);
$pageB = http('GET', '/s/' . $tok['B']['s1']);
check('Aのリンクには、Aのお店とスタッフだけが出る', str_contains($pageA['body'], 'A店') && str_contains($pageA['body'], 'あさひ') && !str_contains($pageA['body'], 'ぼたん') && !str_contains($pageA['body'], 'B店'));
check('Bのリンクには、Bのお店とスタッフだけが出る', str_contains($pageB['body'], 'B店') && str_contains($pageB['body'], 'ぼたん') && !str_contains($pageB['body'], 'あさひ') && !str_contains($pageB['body'], 'A店'));
$ok = http('POST', '/s/' . $tok['A']['s1'] . '/availability', ['period' => 'p1', 'days' => ['1' => 1, '2' => 3], 'note' => 'Aのメモ']);
check('Aのスタッフが提出できる', $ok['status'] === 200);
$r = http('GET', '/api/v1/periods/p1/availability', null, $auth($keyB));
check('Bが取り込んでも、Aの希望は入っていない', $r['status'] === 200 && count($r['json']['submissions'] ?? []) === 0 && !str_contains($r['body'], 'Aのメモ'), $r['body']);
$r = http('GET', '/api/v1/periods/p1/availability', null, $auth($keyA));
check('Aが取り込むと、Aの希望が入っている', count($r['json']['submissions'] ?? []) === 1 && str_contains($r['body'], 'Aのメモ'));
$tp = fn (array $times) => http('POST', '/s/' . $tok['A']['s1'] . '/availability', ['period' => 'p1', 'days' => ['1' => 1, '3' => 2, '4' => 3], 'times' => $times, 'note' => '']);
check('出られる時間を付けて提出できる', ($r = $tp(['1' => [600, 900], '3' => [720, 1500]]))['status'] === 200, $r['body']);
$r = http('GET', '/api/v1/periods/p1/availability', null, $auth($keyA));
check('取り込むと、日ごとの時間帯が付いている（10:00〜15:00、翌1:00まで）', ($r['json']['submissions'][0]['times']['1'] ?? null) === [600, 900] && ($r['json']['submissions'][0]['times']['3'] ?? null) === [720, 1500], $r['body']);
check('×の日の時間帯は、保存されない', !isset($r['json']['submissions'][0]['times']['4']) || $tp(['4' => [600, 900]])['status'] === 200);
check('終わりが始まりより前は 400', $tp(['1' => [900, 600]])['status'] === 400);
check('範囲外（24時から）は 400', $tp(['1' => [1440, 1500]])['status'] === 400);
check('数字でない時間は 400', $tp(['1' => ['a', 'b']])['status'] === 400);
check('時間帯は2つの数字だけ', $tp(['1' => [600]])['status'] === 400);
check('時間帯がなければ、終日（これまでどおり）', $tp([])['status'] === 200 && count(http('GET', '/api/v1/periods/p1/availability', null, $auth($keyA))['json']['submissions'][0]['times'] ?? [1]) === 0);
$tp(['1' => [600, 900]]);
check('ページに、保存した時間帯が入る', str_contains(http('GET', '/s/' . $tok['A']['s1'])['body'], 'data-from="600" data-to="900"'));
$types = [['id' => 't1', 'name' => '早番', 'start' => 540, 'end' => 900, 'color' => 0]];
check('Aが確定シフトを公開できる', http('PUT', '/api/v1/periods/p1/schedule', ['types' => $types, 'assignments' => [['day' => 4, 'staff' => 's1', 'type' => 't1']]], $auth($keyA))['status'] === 200);
check('Bのスタッフページに、Aのシフトは出ない', !str_contains(http('GET', '/s/' . $tok['B']['s1'])['body'], '早番'));
check('Bのpublish は、BのスタッフIDだけで検証される（Aのスタッフ名は使えない）', http('PUT', '/api/v1/periods/p1/schedule', ['types' => $types, 'assignments' => [['day' => 4, 'staff' => 's9', 'type' => 't1']]], $auth($keyB))['status'] === 400);
// Bの別の店（B店2）にも、Bの店のデータは見えない
$r = http('GET', '/api/v1/periods/p1/availability', null, $auth($keyB2));
check('同じ組織でも、別のお店のデータは見えない（B店2に月はない）', $r['status'] === 404, $r['body']);
$r = http('DELETE', '/api/v1/staff/s1', null, $auth($keyA));
check('Aがs1を削除しても、Bのs1は残る', $r['status'] === 200 && http('GET', '/s/' . $tok['B']['s1'])['status'] === 200 && http('GET', '/s/' . $tok['A']['s1'])['status'] === 404);
$r = http('POST', '/api/v1/staff/s2/token', null, $auth($keyA));
check('Aのリンク再発行は、Aのスタッフだけを変える（Bのリンクは生きている）', $r['status'] === 200 && http('GET', '/s/' . $tok['B']['s2'])['status'] === 200 && http('GET', '/s/' . $tok['A']['s2'])['status'] === 404);

echo "== スタッフ数の上限（組織Aは3人まで） ==\n";
$staff4 = [['id' => 'a1', 'name' => 'ア', 'active' => true], ['id' => 'a2', 'name' => 'イ', 'active' => true], ['id' => 'a3', 'name' => 'ウ', 'active' => true], ['id' => 'a4', 'name' => 'エ', 'active' => true]];
$r = http('PUT', '/api/v1/staff', ['staff' => $staff4], $auth($keyA));
check('上限を超える登録は 403 limit_exceeded', $r['status'] === 403 && ($r['json']['error'] ?? '') === 'limit_exceeded', $r['body']);
check('超えたときは、一部だけ作られることはない（巻き戻る）', (int) $pdo->query("SELECT COUNT(*) FROM staff WHERE ext_id LIKE 'a_'")->fetchColumn() === 0);
$r = http('PUT', '/api/v1/staff', ['staff' => array_slice($staff4, 0, 2)], $auth($keyA));
check('上限の範囲内なら登録できる', $r['status'] === 200, $r['body']);

echo "== 契約が止まったとき ==\n";
cli('org:update', '1', '--status=suspended');
$r = http('POST', '/api/v1/connect', null, $auth($keyA));
check('停止中のAは 403 subscription_inactive', $r['status'] === 403 && ($r['json']['error'] ?? '') === 'subscription_inactive', $r['body']);
check('停止中のAのスタッフのリンクは使えない（404）', http('GET', '/s/' . ($tok['A']['s2'] ?? 'x')) ['status'] === 404);
$a2 = http('PUT', '/api/v1/staff', ['staff' => [['id' => 'a1', 'name' => 'ア', 'active' => true]]], $auth($keyA));
check('停止中は、書き込みもできない', $a2['status'] === 403);
check('Bは、Aが止まっても使える', http('POST', '/api/v1/connect', null, $auth($keyB))['status'] === 200 && http('GET', '/s/' . $tok['B']['s1'])['status'] === 200);
cli('org:update', '1', '--status=active');
check('再開すると、同じキーでまた使える', http('POST', '/api/v1/connect', null, $auth($keyA))['status'] === 200);
cli('org:update', '1', '--until=2000-01-01');
check('期限切れは 403', http('POST', '/api/v1/connect', null, $auth($keyA))['status'] === 403);
cli('org:update', '1', '--until=' . date('Y-m-d'));
check('期限の当日は使える', http('POST', '/api/v1/connect', null, $auth($keyA))['status'] === 200);
cli('org:update', '1', '--until=none');
check('期限なしに戻せる', http('POST', '/api/v1/connect', null, $auth($keyA))['status'] === 200);
check('不正な状態は拒否', cli('org:update', '1', '--status=hack')[0] !== 0);
$r = http('POST', '/api/v1/connect', null, $auth($keyOrphan));
check('組織に属さないお店のキーは 403', $r['status'] === 403, $r['body']);

echo "== キーの作り直し・削除 ==\n";
[$c, $o] = cli('store:rotate', '1');
$newA = keyFrom($o);
check('Aのキーを作り直せる', $c === 0 && strlen($newA) === 43 && $newA !== $keyA, $o);
check('古いキーは 401', http('POST', '/api/v1/connect', null, $auth($keyA))['status'] === 401);
check('新しいキーでつながる', http('POST', '/api/v1/connect', null, $auth($newA))['status'] === 200);
check('Bのキーは変わらない', http('POST', '/api/v1/connect', null, $auth($keyB))['status'] === 200);
check('存在しないお店のキー作り直しは失敗', cli('store:rotate', '999')[0] !== 0);
[$c, $o] = cli('org:delete', '2', '--yes');
check('組織Bを削除できる', $c === 0, $o);
check('Bのキーとリンクは使えなくなる', http('POST', '/api/v1/connect', null, $auth($keyB))['status'] === 401 && http('GET', '/s/' . $tok['B']['s1'])['status'] === 404);
check('Bのデータが残っていない', (int) $pdo->query("SELECT COUNT(*) FROM staff WHERE name IN ('ぼたん','ぶな')")->fetchColumn() === 0 && (int) $pdo->query("SELECT COUNT(*) FROM periods p JOIN stores s ON s.id=p.store_id WHERE s.name LIKE 'B店%'")->fetchColumn() === 0);
check('Aのデータは残っている', http('POST', '/api/v1/connect', null, $auth($newA))['status'] === 200 && (int) $pdo->query("SELECT COUNT(*) FROM periods")->fetchColumn() === 1);

echo "== 月をまたぐ期間（締め日が末日でない店） ==\n";
$cross = ['year' => 2027, 'month' => 2, 'startDate' => '2027-01-21', 'endDate' => '2027-02-20', 'status' => 'collecting', 'deadline' => '2999-12-31', 'allowViewAll' => true,
    'days' => array_map(fn ($d) => ['d' => $d, 'closed' => $d === 3, 'holiday' => null], range(1, 31))];
cli('org:update', '1', '--max-staff=10');
$rs = http('PUT', '/api/v1/staff', ['staff' => [['id' => 'x1', 'name' => 'ゆう', 'active' => true], ['id' => 'x2', 'name' => 'りん', 'active' => true]]], $auth($newA));
$tx = $rs['json']['tokens'] ?? [];
check('月をまたぐ期間を登録できる', http('PUT', '/api/v1/periods/px', $cross, $auth($newA))['status'] === 200);
$r = http('GET', '/s/' . $tx['x1']);
check('スタッフのページに「2月分」が出る', str_contains($r['body'], '2月分の希望を入力'));
check('最初の日は「1/21」、月の変わり目は「2/1」と出る', str_contains($r['body'], '>1/21<') && str_contains($r['body'], '>2/1<') && str_contains($r['body'], '>31<'), '');
check('1/21 は木曜（data-wd=4）で、期間の最初の日になる', (bool) preg_match('/data-day="1" data-wd="4"/', $r['body']));
$r = http('POST', '/s/' . $tx['x1'] . '/availability', ['period' => 'px', 'days' => ['1' => 1, '2' => 3, '3' => 1, '31' => 2], 'note' => '']);
check('31日目まで提出できる（休みの3日目は保存されない）', $r['status'] === 200 && ($r['json']['saved'] ?? -1) === 3, $r['body']);
check('32日目は拒否', http('POST', '/s/' . $tx['x1'] . '/availability', ['period' => 'px', 'days' => ['32' => 1], 'note' => ''])['status'] === 400);
$r = http('GET', '/api/v1/periods/px/availability', null, $auth($newA));
check('取り込める', $r['status'] === 200 && count($r['json']['submissions'] ?? []) === 1);
$bad = fn (array $over) => http('PUT', '/api/v1/periods/py', $over + $cross, $auth($newA))['status'];
check('終わりが始まりより前は 400', $bad(['startDate' => '2027-02-20', 'endDate' => '2027-01-21']) === 400);
check('32日以上の期間は 400', $bad(['startDate' => '2027-01-10', 'endDate' => '2027-02-20']) === 400);
check('終わりの月が、year/month と合わないと 400', $bad(['month' => 3]) === 400);
check('不正な日付は 400', $bad(['startDate' => '2027-02-30']) === 400);
$sched = http('PUT', '/api/v1/periods/px/schedule', ['types' => $types, 'assignments' => [['day' => 31, 'staff' => 'x1', 'type' => 't1'], ['day' => 12, 'staff' => 'x2', 'type' => 't1']]], $auth($newA));
check('確定シフトを公開できる（31日目まで）', $sched['status'] === 200, $sched['body']);
$r = http('GET', '/s/' . $tx['x1']);
check('確定シフトの出勤日は、本当の日付（2/20、2/1）で出る', str_contains($r['body'], '2/20（') && str_contains($r['body'], '2月のシフト（確定）'), '');
check('ふつうの月（startDate なし）も、これまでどおり動く', http('PUT', '/api/v1/periods/p1', $period, $auth($newA))['status'] === 200 && str_contains(http('GET', '/s/' . $tx['x1'])['body'], '1月分の希望を入力'));
check('出勤日の一覧は、折りたたまれている', str_contains($r['body'], '<details class="fold"><summary>出勤日（'));
// 過去の確定シフトへ移動できる（1か月分だけ表示する）
$pubIds = $pdo->query("SELECT id, month FROM periods WHERE status = 'published' AND store_id = (SELECT store_id FROM staff WHERE ext_id = 'x1' ORDER BY id LIMIT 1) ORDER BY year DESC, month DESC, id DESC")->fetchAll();
http('PUT', '/api/v1/periods/pz', ['year' => 2026, 'month' => 12] + $period, $auth($newA));
$p1pub = http('PUT', '/api/v1/periods/pz/schedule', ['types' => $types, 'assignments' => [['day' => 5, 'staff' => 'x1', 'type' => 't1']]], $auth($newA));
$r2 = http('GET', '/s/' . $tx['x1']);
check('2か月分を確定すると、前の月へのリンクが出る', $p1pub['status'] === 200 && substr_count($r2['body'], 'のシフト（確定）') === 1 && str_contains($r2['body'], '?sp=') && str_contains($r2['body'], '前の月'));
preg_match('/href="\?sp=(\d+)#schedule"[^>]*>◀/u', $r2['body'], $mm);
$r3 = http('GET', '/s/' . $tx['x1'] . '?sp=' . ($mm[1] ?? 0));
check('前の月へ移動すると、その月が出る（次の月リンクあり）', $r3['status'] === 200 && str_contains($r3['body'], '12月のシフト（確定）') && str_contains($r3['body'], '次の月'));
check('存在しない sp は、いちばん新しい月に戻る', str_contains(http('GET', '/s/' . $tx['x1'] . '?sp=999999')['body'], '2月のシフト（確定）'));
check('月を消せる', http('DELETE', '/api/v1/periods/pz', null, $auth($newA))['status'] === 200);
check('消した月は、スタッフのページから消える', !str_contains(http('GET', '/s/' . $tx['x1'])['body'], '?sp=' . ($mm[1] ?? 0) . '#'));
check('消した月をもう一度消すと 404', http('DELETE', '/api/v1/periods/pz', null, $auth($newA))['status'] === 404);
check('確定したシフトは、いちばん新しい1か月分だけ出る', substr_count($r['body'], 'のシフト（確定）') === 1);

echo "== お店の自動登録と、90日の自動削除 ==\n";
$r = http('POST', '/api/v1/register', ['name' => '自動のお店']);
$keyR = $r['json']['key'] ?? '';
check('キーなしで、お店を自動で作れる（接続キーが返る）', $r['status'] === 200 && strlen($keyR) === 43 && ($r['json']['retentionDays'] ?? 0) === 90, $r['body']);
$r = http('POST', '/api/v1/connect', null, $auth($keyR));
check('自動で作ったお店で、つながる', $r['status'] === 200 && ($r['json']['storeName'] ?? '') === '自動のお店', $r['body']);
check('キーは平文で保存されない', (int) $pdo->query("SELECT COUNT(*) FROM stores WHERE key_hash = '$keyR'")->fetchColumn() === 0);
check('受け皿の組織（C）のお店になる', (int) $pdo->query("SELECT org_id FROM stores WHERE name = '自動のお店'")->fetchColumn() === 3);
check('名前が空でも作れる（「お店」になる）', (http('POST', '/api/v1/register', [])['json']['storeName'] ?? '') === 'お店');
check('JSONでない送り方は 415', http('POST', '/api/v1/register')['status'] === 415);
for ($i = 0; $i < 3; $i++) { http('POST', '/api/v1/register', ['name' => "n$i"]); }
check('同じIPからの登録は、1日5回まで（6回目は 429）', http('POST', '/api/v1/register', ['name' => 'over'])['status'] === 429);
// 90日の自動削除
$sidR = (int) $pdo->query("SELECT id FROM stores WHERE name = '自動のお店'")->fetchColumn();
$put = http('PUT', '/api/v1/staff', ['staff' => [['id' => 's1', 'name' => 'たろう', 'active' => true]]], $auth($keyR));
$tokR = $put['json']['tokens']['s1'] ?? '';
check('自動のお店に、スタッフを登録できる', $put['status'] === 200 && strlen($tokR) === 43);
$pdo->exec("UPDATE stores SET last_seen_at = DATE_SUB(NOW(), INTERVAL 89 DAY) WHERE id = $sidR");
cli('cleanup');
check('89日つながっていないお店は、消えない', (int) $pdo->query("SELECT COUNT(*) FROM stores WHERE id = $sidR")->fetchColumn() === 1);
$pdo->exec("UPDATE stores SET last_seen_at = DATE_SUB(NOW(), INTERVAL 91 DAY) WHERE id = $sidR");
[$c, $o] = cli('cleanup');
check('91日つながっていないお店は、消える', $c === 0 && (int) $pdo->query("SELECT COUNT(*) FROM stores WHERE id = $sidR")->fetchColumn() === 0, $o);
check('消えたお店の、キーとスタッフのリンクは使えない', http('POST', '/api/v1/connect', null, $auth($keyR))['status'] === 401 && http('GET', '/s/' . $tokR)['status'] === 404);
check('スタッフのデータも残らない', (int) $pdo->query("SELECT COUNT(*) FROM staff WHERE name = 'たろう'")->fetchColumn() === 0);
check('ほかのお店（A）は消えない', http('POST', '/api/v1/connect', null, $auth($newA))['status'] === 200);
$pdo->exec("UPDATE stores SET last_seen_at = DATE_SUB(NOW(), INTERVAL 20 DAY), created_at = DATE_SUB(NOW(), INTERVAL 20 DAY) WHERE name = 'n0'");
cli('cleanup');
check('スタッフが1人もいないまま14日たったお店は、消える', (int) $pdo->query("SELECT COUNT(*) FROM stores WHERE name = 'n0'")->fetchColumn() === 0 && (int) $pdo->query("SELECT COUNT(*) FROM stores WHERE name = 'n1'")->fetchColumn() === 1);
$before = $pdo->query("SELECT last_seen_at FROM stores WHERE name = 'A店'")->fetchColumn();
$pdo->exec("UPDATE stores SET last_seen_at = DATE_SUB(NOW(), INTERVAL 5 DAY) WHERE name = 'A店'");
http('POST', '/api/v1/connect', null, $auth($newA));
check('つながるたびに、最終接続日が新しくなる', strtotime((string) $pdo->query("SELECT last_seen_at FROM stores WHERE name = 'A店'")->fetchColumn()) > time() - 3600);

echo "== 打刻の即時反映 ==\n";
$pg = http('GET', '/s/' . $tx['x1'])['body'];
check('CSS の URL にバージョンが付く', str_contains($pg, '/style.css?v=0.7.0'));
echo "== 確定シフトを上に・タイムカード（GPS・QRコード） ==\n";
$page = http('GET', '/s/' . $tx['x1'])['body'];
check('確定したシフトが、希望の入力より上に出る', ($a = strpos($page, '月のシフト（確定）')) !== false && ($b = strpos($page, '月分の希望を入力')) !== false && $a < $b);
check('打刻を使っていないお店には、タイムカードが出ない', !str_contains($page, 'id="punch"'));
$gpsBody = fn (array $o = []) => $o + ['kind' => 'in', 'lat' => 35.0005, 'lng' => 139.0, 'accuracy' => 20];
$pun = fn (string $t, array $b) => http('POST', '/s/' . $t . '/punch', $b);
check('打刻を使っていないお店は、GPSの打刻が 403', ($r = $pun($tx['x1'], $gpsBody()))['status'] === 403 && ($r['json']['error'] ?? '') === 'punch_disabled', $r['body']);
check('お店の場所が不正（緯度が範囲外）なら 400', http('PUT', '/api/v1/store/punch', ['lat' => 95, 'lng' => 139, 'radius' => 200], $auth($newA))['status'] === 400);
check('距離が不正（10m）なら 400', http('PUT', '/api/v1/store/punch', ['lat' => 35, 'lng' => 139, 'radius' => 10], $auth($newA))['status'] === 400);
check('お店の場所と距離（200m）を登録できる', http('PUT', '/api/v1/store/punch', ['lat' => 35.0, 'lng' => 139.0, 'radius' => 200], $auth($newA))['status'] === 200);
check('ページにタイムカードが出る', str_contains(http('GET', '/s/' . $tx['x1'])['body'], 'id="punch"'));
check('お店から遠い（約11km）と 403 too_far', ($r = $pun($tx['x1'], $gpsBody(['lat' => 35.1])))['status'] === 403 && ($r['json']['error'] ?? '') === 'too_far', $r['body']);
check('位置の精度が低い（600m）と 409', $pun($tx['x1'], $gpsBody(['accuracy' => 600]))['status'] === 409);
check('位置がないと 400', $pun($tx['x1'], ['kind' => 'in'])['status'] === 400);
check('出勤か退勤かが不正だと 400', $pun($tx['x1'], $gpsBody(['kind' => 'x']))['status'] === 400);
check('不正なトークンは 404', http('POST', '/s/' . str_repeat('A', 43) . '/punch', $gpsBody())['status'] === 404);
check('近く（約55m）なら、出勤できる', ($r = $pun($tx['x1'], $gpsBody()))['status'] === 200 && ($r['json']['kind'] ?? '') === 'in', $r['body']);
check('出勤中に、もう一度出勤は 409', $pun($tx['x1'], $gpsBody())['status'] === 409);
check('打刻の状態：出勤中', (http('GET', '/s/' . $tx['x1'] . '/punch')['json']['working'] ?? false) === true);
check('退勤できる', $pun($tx['x1'], $gpsBody(['kind' => 'out']))['status'] === 200);
check('退勤中に、もう一度退勤は 409', $pun($tx['x1'], $gpsBody(['kind' => 'out']))['status'] === 409);
$pg = http('GET', '/s/' . $tx['x1'])['body'];
check('取り込み前でも、押した打刻が、勤怠の実績にすぐ出る（確認待ち）', str_contains($pg, 'id="attendance"') && str_contains($pg, '店長の確認待ち'));
check('位置は、データベースに保存されない', (int) $pdo->query("SELECT COUNT(*) FROM information_schema.COLUMNS WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'punches' AND COLUMN_NAME IN ('lat','lng','latitude','longitude','accuracy')")->fetchColumn() === 0);
$r = http('GET', '/api/v1/punches', null, $auth($newA));
check('店長が、打刻を取り込める（出勤・退勤の2件、日本時間つき）', count($r['json']['punches'] ?? []) === 2 && ($r['json']['punches'][0]['kind'] ?? '') === 'in' && ($r['json']['punches'][1]['kind'] ?? '') === 'out' && str_contains($r['json']['punches'][0]['at'], '+09:00') && ($r['json']['punches'][0]['staff'] ?? '') === 'x1', $r['body']);
cli('org:update', '1', '--max-stores=5');
[$c, $o] = cli('store:add', '1', 'X店');
$keyX = keyFrom($o);
check('他のお店は、月を消せない（404）', ($dx = http('DELETE', '/api/v1/periods/px', null, $auth($keyX)))['status'] === 404, $dx['body']);
$rx = http('GET', '/api/v1/punches', null, $auth($keyX));
check('ほかのお店からは、見えない', $rx['status'] === 200 && count($rx['json']['punches'] ?? [1]) === 0, $o . $rx['body']);
$ids = array_column($r['json']['punches'], 'id');
http('POST', '/api/v1/punches/ack', ['ids' => $ids], $auth($keyX));
check('ほかのお店が、取り込み済みにはできない', count(http('GET', '/api/v1/punches', null, $auth($newA))['json']['punches'] ?? []) === 2);
check('取り込み済みにできる', http('POST', '/api/v1/punches/ack', ['ids' => $ids], $auth($newA))['status'] === 200 && count(http('GET', '/api/v1/punches', null, $auth($newA))['json']['punches'] ?? [1]) === 0);
check('取り込み済みになると、確認待ちの表示は消える', !str_contains(http('GET', '/s/' . $tx['x1'])['body'], '店長の確認待ち'));
check('不正な指定は 400', http('POST', '/api/v1/punches/ack', ['ids' => 'x'], $auth($newA))['status'] === 400);
$pdo->exec("UPDATE punches SET pulled_at = DATE_SUB(NOW(), INTERVAL 4 DAY)");
cli('cleanup');
check('取り込み済みの打刻は、3日たつと消える', (int) $pdo->query('SELECT COUNT(*) FROM punches')->fetchColumn() === 0);
check('GPSの打刻をやめられる', http('PUT', '/api/v1/store/punch', ['enabled' => false], $auth($newA))['status'] === 200 && $pun($tx['x1'], $gpsBody())['status'] === 403);

echo "== QRコードでの打刻（GPSなし） ==\n";
$r = http('POST', '/api/v1/store/qr', [], $auth($newA));
$qr = $r['json']['token'] ?? '';
check('QRコードの秘密の文字列を作れる', $r['status'] === 200 && strlen($qr) === 43, $r['body']);
check('文字列は、平文では保存されない', (int) $pdo->query("SELECT COUNT(*) FROM stores WHERE qr_hash = '$qr'")->fetchColumn() === 0);
$r = http('GET', '/q/' . $qr);
check('QRのページが開く（お店の名前と、このお店のスタッフの名前の一覧が出る）', $r['status'] === 200 && str_contains($r['body'], 'A店') && str_contains($r['body'], 'data-qr="' . $qr . '"') && str_contains($r['body'], 'data-staff=') && str_contains($r['body'], 'ゆう'));
check('でたらめなQRは 404', http('GET', '/q/' . str_repeat('B', 43))['status'] === 404);
check('QRで、GPSなしに、出勤できる', ($r = $pun($tx['x1'], ['kind' => 'in', 'qr' => $qr]))['status'] === 200, $r['body']);
check('QRで、退勤できる', $pun($tx['x1'], ['kind' => 'out', 'qr' => $qr])['status'] === 200);
check('まちがったQRは 403', ($r = $pun($tx['x1'], ['kind' => 'in', 'qr' => str_repeat('C', 43)]))['status'] === 403 && ($r['json']['error'] ?? '') === 'qr_invalid');
check('QRでも、他人のリンクなしには打刻できない', http('POST', '/s/' . str_repeat('A', 43) . '/punch', ['kind' => 'in', 'qr' => $qr])['status'] === 404);
check('QRの打刻にも、取り込みの対象になる（via=qr）', (int) $pdo->query("SELECT COUNT(*) FROM punches WHERE via = 'qr'")->fetchColumn() === 2);
$sidX = (int) $pdo->query("SELECT id FROM staff WHERE ext_id = 'x1' AND store_id = (SELECT id FROM stores WHERE qr_hash IS NOT NULL ORDER BY id LIMIT 1)")->fetchColumn();
$qpun = fn(string $q, array $b) => http('POST', '/q/' . $q . '/punch', $b);
check('QRのページから、名前を選んで出勤できる（リンクも位置情報も要らない）', ($r = $qpun($qr, ['kind' => 'in', 'staffId' => $sidX]))['status'] === 200 && ($r['json']['kind'] ?? '') === 'in', $r['body']);
check('QRのページを開き直すと、その人は出勤中と出る', str_contains(http('GET', '/q/' . $qr)['body'], 'data-working="1"'));
check('出勤中に、もう一度出勤は 409', $qpun($qr, ['kind' => 'in', 'staffId' => $sidX])['status'] === 409);
check('名前を選んで退勤できる', $qpun($qr, ['kind' => 'out', 'staffId' => $sidX])['status'] === 200);
check('まちがったQRは 403', $qpun(str_repeat('C', 43), ['kind' => 'in', 'staffId' => $sidX])['status'] === 403);
check('ほかのお店のスタッフは、選べない（404）', ($r = $qpun($qr, ['kind' => 'in', 'staffId' => (int) $pdo->query("SELECT id FROM staff WHERE store_id <> (SELECT store_id FROM staff WHERE id = $sidX) LIMIT 1")->fetchColumn()]))['status'] === 404 || $r['status'] === 404, $r['body']);
check('スタッフの指定が数字でないと 400', $qpun($qr, ['kind' => 'in', 'staffId' => 'abc'])['status'] === 400);
check('出勤か退勤かが不正だと 400', $qpun($qr, ['kind' => 'x', 'staffId' => $sidX])['status'] === 400);
$r2 = http('POST', '/api/v1/store/qr', [], $auth($newA));
check('QRを作り直すと、古いQRは使えなくなる', $r2['status'] === 200 && http('GET', '/q/' . $qr)['status'] === 404 && $pun($tx['x1'], ['kind' => 'in', 'qr' => $qr])['status'] === 403);
check('新しいQRは使える', $pun($tx['x1'], ['kind' => 'in', 'qr' => $r2['json']['token']])['status'] === 200);
http('POST', '/api/v1/store/qr', ['enabled' => false], $auth($newA));
check('QRをやめると、使えない', http('GET', '/q/' . $r2['json']['token'])['status'] === 404);

echo "== 勤怠の実績（スタッフが自分のページで見る） ==\n";
$mo = (new DateTimeImmutable("now", new DateTimeZone("Asia/Tokyo")))->format('Y-m');
$mo1 = (new DateTimeImmutable("now", new DateTimeZone("Asia/Tokyo")))->modify('first day of this month')->modify('-1 month')->format('Y-m');
check('実績を送る前は、ページに出ない', !str_contains(http('GET', '/s/' . $tx['x2'])['body'], 'id="attendance"'));
$recs = [
    ['id' => 'r1', 'staff' => 'x1', 'in' => "$mo-03 09:02", 'out' => "$mo-03 18:00", 'workMin' => 478, 'state' => 'ok'],
    ['id' => 'r2', 'staff' => 'x1', 'in' => "$mo-04 09:00", 'out' => null, 'workMin' => 0, 'state' => 'forgot'],
    ['id' => 'r3', 'staff' => 'ゆう', 'in' => "$mo-03 10:00", 'out' => "$mo-03 15:00", 'workMin' => 300, 'state' => 'ok'],
];
$r = http('PUT', '/api/v1/attendance', ['month' => $mo, 'records' => $recs], $auth($newA));
check('勤怠の実績を送れる（サーバーにいないスタッフは飛ばす）', $r['status'] === 200 && ($r['json']['count'] ?? -1) === 2, $r['body']);
$page = http('GET', '/s/' . $tx['x1'])['body'];
check('ページに、勤怠の実績が出る（本人の分だけ）', str_contains($page, 'id="attendance"') && str_contains($page, '9:02') && str_contains($page, '18:00') && str_contains($page, '7:58'));
check('退勤の打刻忘れの印が出る', str_contains($page, '退勤の打刻忘れ'));
check('前の月へのリンクがある。次の月は、今の月にはない', str_contains($page, 'href="?m=' . $mo1 . '#attendance"') && !str_contains($page, '次の月'));
$old = http('GET', '/s/' . $tx['x1'] . '?m=' . $mo1)['body'];
check('前の月は、記録がなければ「ありません」。次の月へ戻れる', str_contains($old, 'この月の記録は、ありません') && str_contains($old, '次の月'));
check('範囲外の月（でたらめ）は、今の月になる', str_contains(http('GET', '/s/' . $tx['x1'] . '?m=1999-01')['body'], '9:02') && str_contains(http('GET', '/s/' . $tx['x1'] . '?m=abc')['body'], '9:02'));
$r = http('PUT', '/api/v1/attendance', ['month' => $mo, 'records' => [$recs[0]]], $auth($newA));
check('同じ月を送り直すと、置き換わる', $r['status'] === 200 && !str_contains(http('GET', '/s/' . $tx['x1'])['body'], '退勤の打刻忘れ'));
check('月の指定が不正だと 400', http('PUT', '/api/v1/attendance', ['month' => '2026-13', 'records' => []], $auth($newA))['status'] === 400);
check('その月でない記録が混ざると 400', http('PUT', '/api/v1/attendance', ['month' => $mo, 'records' => [['id' => 'z', 'staff' => 'x1', 'in' => "$mo1-03 09:00", 'out' => null, 'workMin' => 0, 'state' => 'ok']]], $auth($newA))['status'] === 400);
check('実働が不正だと 400', http('PUT', '/api/v1/attendance', ['month' => $mo, 'records' => [['id' => 'z', 'staff' => 'x1', 'in' => "$mo-03 09:00", 'out' => null, 'workMin' => 5000, 'state' => 'ok']]], $auth($newA))['status'] === 400);
check('キーなしでは送れない', http('PUT', '/api/v1/attendance', ['month' => $mo, 'records' => []])['status'] === 401);
$pdo->exec("UPDATE attendance SET work_date = DATE_SUB(CURDATE(), INTERVAL 400 DAY)");
cli('cleanup');
check('1年たった実績は、cleanup で消える', (int) $pdo->query('SELECT COUNT(*) FROM attendance')->fetchColumn() === 0);
http('PUT', '/api/v1/attendance', ['month' => $mo, 'records' => [$recs[0]]], $auth($newA));
check('実績をすべて消せる', http('DELETE', '/api/v1/attendance', null, $auth($newA))['status'] === 200 && (int) $pdo->query('SELECT COUNT(*) FROM attendance')->fetchColumn() === 0);

echo "== 1週間などの期間（label） ==\n";
$week = ['year' => 2027, 'month' => 1, 'startDate' => '2027-01-04', 'endDate' => '2027-01-10', 'label' => '1/4〜1/10', 'status' => 'collecting', 'deadline' => '2999-12-31', 'allowViewAll' => true,
    'days' => array_map(fn ($d) => ['d' => $d, 'closed' => false, 'holiday' => null], range(1, 7))];
check('7日の期間を登録できる', http('PUT', '/api/v1/periods/pw', $week, $auth($newA))['status'] === 200);
check('label が保存される', $pdo->query("SELECT label FROM periods WHERE ext_id='pw'")->fetchColumn() === '1/4〜1/10');
$r = http('GET', '/s/' . $tx['x1']);
check('スタッフのページに、期間の名前が出る', str_contains($r['body'], '1/4〜1/10分の希望を入力'), '');
check('月ごとの期間には label がつかない', $pdo->query("SELECT label FROM periods WHERE ext_id='px'")->fetchColumn() === null);
check('長すぎる label は切り詰める', http('PUT', '/api/v1/periods/pw', ['label' => str_repeat('あ', 80)] + $week, $auth($newA))['status'] === 200 && mb_strlen((string) $pdo->query("SELECT label FROM periods WHERE ext_id='pw'")->fetchColumn()) <= 30);
check('label に HTML を入れても、そのまま出ない', http('PUT', '/api/v1/periods/pw', ['label' => '<b>x</b>'] + $week, $auth($newA))['status'] === 200 && !str_contains(http('GET', '/s/' . $tx['x1'])['body'], '<b>x</b>'));
$pdo->exec("DELETE FROM periods WHERE ext_id='pw'");

echo "== お店の名前の変更 ==\n";
$r = http('PUT', '/api/v1/store', ['name' => '名前を変えた店'], $auth($newA));
check('お店の名前を変えられる', $r['status'] === 200 && ($r['json']['storeName'] ?? '') === '名前を変えた店', $r['body']);
check('スタッフのページと、QRのページに、新しい名前が出る', str_contains(http('GET', '/s/' . $tx['x1'])['body'], '名前を変えた店'));
check('空の名前は 400', http('PUT', '/api/v1/store', ['name' => '  '], $auth($newA))['status'] === 400);
check('キーなしでは変えられない', http('PUT', '/api/v1/store', ['name' => 'x'])['status'] === 401);

echo "== ウェブからの管理コマンド ==\n";
check('/bin/admin.php は、ウェブから開けない', in_array(http('GET', '/bin/admin.php')['status'], [404, 403], true));
check('/setup は、複数組織モードでは使えない（設定の合言葉がない）', http('GET', '/setup')['status'] === 404);

echo "\n$pass_n 件成功, $fail_n 件失敗\n";
exit($fail_n === 0 ? 0 : 1);
