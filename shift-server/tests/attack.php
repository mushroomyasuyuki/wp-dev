<?php
declare(strict_types=1);

// 攻撃を想定した検査。ふつうの使い方ではなく、悪意のある入力を送って、防げているかを確かめる。
//   php tests/attack.php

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

$tmp = sys_get_temp_dir() . '/shift-attack-' . bin2hex(random_bytes(4));
mkdir($tmp . '/app', 0700, true);
foreach (glob($root . '/app/*.{php,sql}', GLOB_BRACE) as $f) {
    copy($f, $tmp . '/app/' . basename($f));
}
$setupSecret = bin2hex(random_bytes(32));
file_put_contents($tmp . '/app/config.php', '<?php return ' . var_export([
    'db_dsn' => $dsn, 'db_user' => $user, 'db_pass' => $pass, 'pepper' => bin2hex(random_bytes(32)), 'setup_secret' => $setupSecret,
], true) . ';');
$pdo = new TestPdo($dsn, $user, $pass, [PDO::ATTR_ERRMODE => PDO::ERRMODE_EXCEPTION]);
if (!$wpMode) {
    $pdo->exec('SET FOREIGN_KEY_CHECKS=0');
    foreach (['attendance', 'punches', 'availability', 'submissions', 'periods', 'staff', 'stores', 'rate_limits'] as $t) {
        $pdo->exec("DROP TABLE IF EXISTS $t");
    }
    $pdo->exec('SET FOREIGN_KEY_CHECKS=1');
}

if ($wpMode) {
    $port = (int) parse_url((string) getenv('SHIFT_TEST_WPURL'), PHP_URL_PORT);
    $proc = null;
} else {
    $port = random_int(20000, 40000);
    $proc = proc_open([PHP_BINARY, '-S', "127.0.0.1:$port", '-t', $root . '/public', $root . '/public/index.php'],
        [1 => ['file', $tmp . '/s.log', 'a'], 2 => ['file', $tmp . '/s.log', 'a']], $pipes, $root . '/public',
        ['SHIFT_APP_DIR' => $tmp . '/app', 'PATH' => getenv('PATH') ?: '/usr/bin']);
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
    $ok ? $pass++ : $fail++;
    echo ($ok ? '  ok   ' : '  FAIL ') . $name . ($ok ? '' : "  $detail") . "\n";
}
function http(string $method, string $path, ?string $body = null, array $headers = []): array
{
    global $port;
    $h = [];
    foreach ($headers as $k => $v) {
        $h[] = "$k: $v";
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
    return ['status' => $status, 'body' => $res === false ? '' : $res, 'headers' => $rh];
}
$json = ['Content-Type' => 'application/json'];

// 準備
if ($wpMode) {
    $key = (string) getenv('SHIFT_TEST_KEY');
} else {
    $r = http('POST', '/setup', 'secret=' . $setupSecret . '&store=' . urlencode('攻撃テスト'), ['Content-Type' => 'application/x-www-form-urlencoded']);
    preg_match('#id="key">([A-Za-z0-9_-]{43})<#', $r['body'], $km);
    $key = $km[1];
}
$auth = ['Authorization' => 'Bearer ' . $key] + $json;
$r = http('PUT', '/api/v1/staff', json_encode(['staff' => [['id' => 'a1', 'name' => 'A', 'active' => true], ['id' => 'b1', 'name' => 'B', 'active' => true]]]), $auth);
$tokens = json_decode($r['body'], true)['tokens'];
$days = array_map(fn ($d) => ['d' => $d, 'closed' => false, 'holiday' => null], range(1, 31));
http('PUT', '/api/v1/periods/p1', json_encode(['year' => 2027, 'month' => 1, 'status' => 'collecting', 'days' => $days, 'allowViewAll' => true]), $auth);

echo "== 注入（SQL・HTML・スクリプト） ==\n";
$evil = ["'; DROP TABLE staff; --", '" OR "1"="1', '<script>alert(1)</script>', '<img src=x onerror=alert(1)>', '{{7*7}}', '${7*7}', '../../etc/passwd', "\0null", "a\r\nSet-Cookie: x=1"];
foreach ($evil as $i => $payload) {
    $ext = 'e' . $i;
    $r = http('PUT', '/api/v1/staff', json_encode(['staff' => [['id' => 'a1', 'name' => 'A', 'active' => true], ['id' => $ext, 'name' => $payload, 'active' => true]]]), $auth);
    // 名前としてなら、受け付けて、そのまま文字として保存・表示される。表示でHTMLとして動かないこと
    if ($r['status'] === 200) {
        $tok = json_decode($r['body'], true)['tokens'][$ext] ?? null;
        $page = http('GET', '/s/' . $tok)['body'];
        $name = $pdo->query("SELECT name FROM staff WHERE ext_id = '$ext'")->fetchColumn();
        // 文字として含まれるのは問題ない（エスケープされていれば無害）。実際に「タグ」や「属性」として解釈されないかを、HTMLを解析して確かめる。
        $dom = new DOMDocument();
        @$dom->loadHTML('<?xml encoding="utf-8">' . $page);
        $xp = new DOMXPath($dom);
        $dangerous = $dom->getElementsByTagName('img')->length + $xp->query('//*[@onerror or @onload or @onclick or @onmouseover]')->length
            + $xp->query('//script[not(@src)]')->length + $dom->getElementsByTagName('iframe')->length + $dom->getElementsByTagName('object')->length;
        check("名前に悪意の文字（{$i}）：HTMLのタグ・属性として解釈されない", $dangerous === 0, "危険な要素 $dangerous 個");
        check("名前に悪意の文字（{$i}）：保存はそのまま（SQLとして動かない）", (int) $pdo->query('SELECT COUNT(*) FROM stores')->fetchColumn() === 1 && is_string($name));
    } else {
        check("名前に悪意の文字（{$i}）：IDとして不正なので断られた", in_array($r['status'], [400], true));
    }
}
check('テーブルが無事（DROP されていない）', (int) $pdo->query('SELECT COUNT(*) FROM staff')->fetchColumn() >= 2);
$r = http('POST', '/s/' . $tokens['a1'] . '/availability', json_encode(['period' => 'p1', 'days' => ['1' => 1], 'note' => '<script>alert(document.cookie)</script><b>太字</b>']), $json);
$page = http('GET', '/s/' . $tokens['a1'])['body'];
$dom = new DOMDocument();
@$dom->loadHTML('<?xml encoding="utf-8">' . $page);
$inlineScripts = (new DOMXPath($dom))->query('//script[not(@src)]')->length;
$bolds = (new DOMXPath($dom))->query('//textarea//b')->length + $dom->getElementsByTagName('b')->length;
check('「ひとこと」の<script>は、画面でエスケープされる（スクリプトとして存在しない）', $r['status'] === 200 && $inlineScripts === 0 && str_contains($page, '&lt;script&gt;'));
check('「ひとこと」の<b>も、タグとして動かない', !str_contains($page, '<b>太字</b>'));

echo "== 認証の回避 ==\n";
foreach (['Bearer ', 'Bearer null', 'Bearer ' . str_repeat('A', 43), 'Basic YWRtaW46YWRtaW4=', 'bearer ' . $key, $key, 'Bearer ' . $key . 'x', 'Bearer ' . substr($key, 0, 42)] as $i => $a) {
    $r = http('POST', '/api/v1/connect', '', ['Authorization' => $a]);
    check("不正な認証ヘッダー（{$i}）は通らない", $r['status'] === 401 || $r['status'] === 429, "status {$r['status']}");
}
check('キーをURLに入れても通らない', in_array(http('POST', '/api/v1/connect?key=' . $key)['status'], [401, 429], true));
check('キーをCookieに入れても通らない', in_array(http('POST', '/api/v1/connect', '', ['Cookie' => 'key=' . $key])['status'], [401, 429], true));
check('スタッフのトークンでは、店長のAPIを使えない', in_array(http('POST', '/api/v1/connect', '', ['Authorization' => 'Bearer ' . $tokens['a1']])['status'], [401, 429], true));
check('店長のキーでは、スタッフのページが開かない', http('GET', '/s/' . $key)['status'] === 404);
check('トークンのハッシュを、そのままトークンとして使えない', (function () use ($pdo) {
    $h = (string) $pdo->query('SELECT token_hash FROM staff LIMIT 1')->fetchColumn();
    return http('GET', '/s/' . substr($h, 0, 43))['status'] === 404;
})());

echo "== 他の人のデータへのアクセス ==\n";
$r = http('POST', '/s/' . $tokens['a1'] . '/availability', json_encode(['period' => 'p1', 'days' => ['3' => 1], 'staff' => 'b1', 'staff_id' => 2, 'ext_id' => 'b1']), $json);
$bRows = (int) $pdo->query("SELECT COUNT(*) FROM availability a JOIN staff s ON s.id=a.staff_id WHERE s.ext_id='b1'")->fetchColumn();
check('提出に別のスタッフIDを混ぜても、他人の希望は書き換わらない', $r['status'] === 200 && $bRows === 0);
$p = http('GET', '/s/' . $tokens['b1'])['body'];
check('他のスタッフのページに、Aさんの希望は出ない', !str_contains($p, 'ひとこと</label><textarea') || !str_contains($p, 'alert'));

echo "== 大きな入力・形のおかしい入力 ==\n";
check('巨大なJSON（1MB）は 413', http('PUT', '/api/v1/staff', json_encode(['staff' => [], 'x' => str_repeat('a', 1000000)]), $auth)['status'] === 413);
check('深く入れ子のJSONは 400', http('PUT', '/api/v1/staff', str_repeat('[', 5000) . str_repeat(']', 5000), $auth)['status'] === 400);
check('スタッフ101人は 400', http('PUT', '/api/v1/staff', json_encode(['staff' => array_map(fn ($i) => ['id' => "x$i", 'name' => 'n', 'active' => true], range(1, 101))]), $auth)['status'] === 400);
check('日付の配列が32個は 400', http('PUT', '/api/v1/periods/p5', json_encode(['year' => 2027, 'month' => 1, 'status' => 'collecting', 'days' => array_map(fn ($d) => ['d' => 1, 'closed' => false, 'holiday' => null], range(1, 32))]), $auth)['status'] === 400);
check('希望の日が32個以上は 400', http('POST', '/s/' . $tokens['a1'] . '/availability', json_encode(['period' => 'p1', 'days' => array_fill_keys(range(1, 40), 1)]), $json)['status'] === 400);
check('希望が配列でないと 400', http('POST', '/s/' . $tokens['a1'] . '/availability', json_encode(['period' => 'p1', 'days' => 'abc']), $json)['status'] === 400);
check('JSONの中身が配列（オブジェクトでない）は 400', http('POST', '/s/' . $tokens['a1'] . '/availability', '[1,2,3]', $json)['status'] === 400);
check('ひとことが長すぎても、200文字で切って保存される', (function () use ($tokens, $json, $pdo) {
    $r = http('POST', '/s/' . $tokens['a1'] . '/availability', json_encode(['period' => 'p1', 'days' => ['1' => 1], 'note' => str_repeat('あ', 5000)]), $json);
    return $r['status'] === 200 && mb_strlen((string) $pdo->query("SELECT note FROM submissions LIMIT 1")->fetchColumn()) <= 200;
})());
check('数値が大きすぎる年は 400', http('PUT', '/api/v1/periods/p7', json_encode(['year' => 99999, 'month' => 1, 'status' => 'collecting', 'days' => []]), $auth)['status'] === 400);
check('負の月は 400', http('PUT', '/api/v1/periods/p7', json_encode(['year' => 2027, 'month' => -1, 'status' => 'collecting', 'days' => []]), $auth)['status'] === 400);

echo "== パス・ファイルの読み出し ==\n";
foreach (['/app/config.php', '/../app/config.php', '/assets/../../app/config.php', '/assets/%2e%2e/app/config.php', '/assets/..%2fapp%2fconfig.php', '/.installed', '/app/schema.sql', '/config.php', '/index.php/../app/config.php', '/assets/style.css/../../app/config.php'] as $path) {
    $r = http('GET', $path);
    check("設定ファイルなどを読めない：$path", !str_contains($r['body'], 'db_pass') && !str_contains($r['body'], 'pepper') && !str_contains($r['body'], 'CREATE TABLE'), "status {$r['status']}");
}
check('assets の許可リスト以外は返さない', http('GET', '/assets/index.php')['status'] === 404);

echo "== ヘッダー・メソッド ==\n";
check('OPTIONS は使えない（CORSで他サイトから呼べない）', !in_array(http('OPTIONS', '/api/v1/connect', '', $auth)['status'], [200, 204], true));
$r = http('POST', '/api/v1/connect', '', $auth);
check('APIの応答に、CORSの許可ヘッダーがない', !isset($r['headers']['access-control-allow-origin']));
check('APIの応答は no-store・nosniff', ($r['headers']['cache-control'] ?? '') === 'no-store' && ($r['headers']['x-content-type-options'] ?? '') === 'nosniff');
check('PATCH・TRACE は使えない', !in_array(http('PATCH', '/api/v1/connect', '', $auth)['status'], [200], true) && http('TRACE', '/')['status'] !== 200);
check('PHPの版を応答に出さない（X-Powered-By がない）', !isset($r['headers']['x-powered-by']), json_encode($r['headers']));
$page = http('GET', '/s/' . $tokens['a1']);
check('ページの応答にも X-Powered-By がない', !isset($page['headers']['x-powered-by']));
check('エラーの応答にも X-Powered-By がない', !isset(http('GET', '/nothing')['headers']['x-powered-by']));

if (!$wpMode) {
    echo "== 初期設定（/setup）の悪用 ==\n";
    check('初期設定のあとは、合言葉が合っていても使えない', http('POST', '/setup', 'secret=' . $setupSecret . '&store=x', ['Content-Type' => 'application/x-www-form-urlencoded'])['status'] === 404);
    check('初期設定のあと、/setup のGETも 404', http('GET', '/setup')['status'] === 404);
}

echo "\n結果：成功 {$pass}、失敗 {$fail}\n";
exit($fail === 0 ? 0 : 1);
