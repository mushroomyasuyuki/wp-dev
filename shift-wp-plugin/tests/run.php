<?php
declare(strict_types=1);

// WordPress のプラグインの検査。本物の WordPress（とテスト用のデータベース）を動かして、確かめる。
//   php tests/run.php
// 用意するもの（環境変数）
//   SHIFT_WP_DIR   テスト用の WordPress のフォルダ（wp-config.php つき。中のデータは消される）
//   SHIFT_TEST_DSN / SHIFT_TEST_USER / SHIFT_TEST_PASS   WordPress と同じデータベース
// 検査の内容
//   1. サーバーの通しテスト（shift-server/tests/run.php）を、プラグインに対して、そのまま走らせる
//   2. 攻撃の想定テスト（shift-server/tests/attack.php）を、同じく走らせる
//   3. WordPress 固有の確認（管理画面・権限・nonce・有効化／削除・ほかのページへの影響・キャッシュの除外）

$pluginSrc = dirname(__DIR__) . '/shift-app-connect';
$wpDir = rtrim((string) (getenv('SHIFT_WP_DIR') ?: '/tmp/claude-0/wpbuild/wpsite'), '/');
$dsn = getenv('SHIFT_TEST_DSN') ?: 'mysql:unix_socket=/tmp/claude-0/mdb/sock;dbname=wptest;charset=utf8mb4';
$dbUser = getenv('SHIFT_TEST_USER') ?: 'shift';
$dbPass = getenv('SHIFT_TEST_PASS') ?: 'testpass';
$port = random_int(20000, 40000);
$url = "http://127.0.0.1:$port";
$serverTests = dirname(__DIR__, 2) . '/shift-server/tests';

if (!is_file($wpDir . '/wp-load.php')) {
    fwrite(STDERR, "テスト用の WordPress が見つかりません: $wpDir\n");
    exit(2);
}

$pass = 0;
$fail = 0;
function check(string $name, bool $ok, string $detail = ''): void
{
    global $pass, $fail;
    $ok ? $pass++ : $fail++;
    echo ($ok ? '  ok   ' : '  FAIL ') . $name . ($ok ? '' : "  $detail") . "\n";
}

function sh(string $cmd, array $env = []): array
{
    $e = array_merge(getenv(), $env);
    $p = proc_open($cmd, [1 => ['pipe', 'w'], 2 => ['pipe', 'w']], $pipes, null, $e);
    $out = stream_get_contents($pipes[1]);
    $err = stream_get_contents($pipes[2]);
    $code = proc_close($p);
    return [$code, $out . $err];
}

/** WordPress を読み込んで、PHPのコードを実行する（HTTP なし）。 */
function wp(string $code): string
{
    global $wpDir, $url;
    $file = tempnam(sys_get_temp_dir(), 'wpx');
    file_put_contents($file, "<?php\n\$_SERVER['HTTP_HOST'] = '127.0.0.1';\n\$_SERVER['REQUEST_URI'] = '/';\nrequire " . var_export($wpDir . '/wp-load.php', true) . ";\nrequire_once ABSPATH . 'wp-admin/includes/plugin.php';\n$code\n");
    [, $out] = sh(escapeshellarg(PHP_BINARY) . ' ' . escapeshellarg($file), ['WP_TEST_URL' => $url]);
    @unlink($file);
    return $out;
}

// ---- 1. 最新のプラグインを入れ直して、有効化し、データを空にする ----
echo "== 準備 ==\n";
sh('rm -rf ' . escapeshellarg($wpDir . '/wp-content/plugins/shift-app-connect'));
sh('cp -r ' . escapeshellarg($pluginSrc) . ' ' . escapeshellarg($wpDir . '/wp-content/plugins/shift-app-connect'));
wp("deactivate_plugins('shift-app-connect/shift-app-connect.php'); ");
$out = wp(<<<'PHP'
update_option('permalink_structure', '/%postname%/');
$r = activate_plugin('shift-app-connect/shift-app-connect.php');
echo is_wp_error($r) ? 'ERR ' . $r->get_error_message() : 'ok';
ShiftAppConnect\Installer::dropAll();
ShiftAppConnect\Installer::createTables();
echo "|" . ShiftAppConnect\Admin::makeKey();
PHP);
[$ok, $key] = array_pad(explode('|', trim($out)), 2, '');
check('プラグインを有効化できる（テーブルも作られる）', str_ends_with($ok, 'ok') && strlen($key) === 43, $out);

$server = proc_open([PHP_BINARY, '-S', "127.0.0.1:$port", '-t', $wpDir], [1 => ['file', '/tmp/wp-test-server.log', 'w'], 2 => ['file', '/tmp/wp-test-server.log', 'a']], $pipes, $wpDir, ['WP_TEST_URL' => $url, 'PATH' => getenv('PATH') ?: '/usr/bin']);
register_shutdown_function(function () use ($server) {
    proc_terminate($server);
});
usleep(1200000);

$env = ['SHIFT_TEST_TARGET' => 'wp', 'SHIFT_TEST_WPURL' => $url, 'SHIFT_TEST_KEY' => $key, 'SHIFT_TEST_DSN' => $dsn, 'SHIFT_TEST_USER' => $dbUser, 'SHIFT_TEST_PASS' => $dbPass];

// ---- 2. 通しテスト・攻撃テストを、プラグインに対して走らせる ----
foreach (['run.php' => '通しテスト', 'attack.php' => '攻撃の想定テスト'] as $script => $label) {
    echo "== {$label}（shift-server/tests/{$script} を、プラグインに対して実行） ==\n";
    wp("ShiftAppConnect\\Installer::dropAll(); ShiftAppConnect\\Installer::createTables(); file_put_contents('/tmp/wp-test-key.txt', ShiftAppConnect\\Admin::makeKey());");
    $env['SHIFT_TEST_KEY'] = (string) file_get_contents('/tmp/wp-test-key.txt');
    [$code, $o] = sh(escapeshellarg(PHP_BINARY) . ' ' . escapeshellarg("$serverTests/$script"), $env);
    preg_match('/結果：成功 (\d+)、失敗 (\d+)/', $o, $m);
    foreach (explode("\n", $o) as $line) {
        if (str_contains($line, 'FAIL') || str_contains($line, 'Warning') || str_contains($line, 'Fatal')) {
            echo "    $line\n";
        }
    }
    check("{$label}：すべて成功（" . ($m[1] ?? '?') . "件）", $code === 0 && isset($m[2]) && (int) $m[2] === 0, $o);
}

// ---- 3. WordPress 固有の確認 ----
echo "== WordPress 固有の確認 ==\n";

function get(string $path, array $opts = []): array
{
    global $url;
    $ch = curl_init($url . $path);
    curl_setopt_array($ch, [CURLOPT_RETURNTRANSFER => true, CURLOPT_HEADER => true, CURLOPT_FOLLOWLOCATION => false, CURLOPT_TIMEOUT => 20] + $opts);
    $res = (string) curl_exec($ch);
    $status = (int) curl_getinfo($ch, CURLINFO_RESPONSE_CODE);
    $hs = (int) curl_getinfo($ch, CURLINFO_HEADER_SIZE);
    curl_close($ch);
    return ['status' => $status, 'headers' => substr($res, 0, $hs), 'body' => substr($res, $hs)];
}

// ふつうのページに影響しない
$r = get('/');
check('WordPress のふつうのページは、いつもどおり表示される', $r['status'] === 200 && str_contains($r['body'], 'wp-'), "status {$r['status']}");
check('ふつうのページに、このプラグインの出力が混ざらない', !str_contains($r['body'], 'shift-app') && !str_contains($r['headers'], 'X-Robots-Tag: noindex, nofollow'));
$r = get('/shift-app-fan-blog/');
check('名前が似たページ（/shift-app-fan-blog/）は、プラグインが奪わない（WordPress が処理する）', $r['status'] === 404 && !str_contains($r['headers'], 'X-Robots-Tag: noindex, nofollow') && str_contains($r['body'], 'wp-'), "status {$r['status']}");
check('/wp-json/（REST API）も、いつもどおり動く', get('/wp-json/')['status'] === 200);

// ヘッダー・キャッシュ
$r = get('/shift-app/healthz');
check('入口の応答は、no-store・nosniff・DENY・no-referrer', str_contains($r['headers'], 'Cache-Control: no-store') && str_contains($r['headers'], 'X-Content-Type-Options: nosniff')
    && str_contains($r['headers'], 'X-Frame-Options: DENY') && str_contains($r['headers'], 'Referrer-Policy: no-referrer'));
check('PHPの版（X-Powered-By）は出ない', stripos($r['headers'], 'X-Powered-By') === false, $r['headers']);
$r = get('/shift-app/');
check('入口（/shift-app/）だけを開いても、情報を出さない（404。WordPressのテーマのページではない）', $r['status'] === 404 && str_contains($r['body'], 'ページが見つかりません') && !str_contains($r['body'], 'wp-includes'), "status {$r['status']}");

// 画面の素材（CSS・JS）の場所が、プラグインのフォルダの中を指す
wp("ShiftAppConnect\\Installer::boot(); ShiftServer\\db()->prepare('INSERT INTO staff (store_id, ext_id, name, token_hash, active, created_at) SELECT id, ?, ?, ?, 1, NOW() FROM stores LIMIT 1')->execute(['w1', 'テスト', ShiftServer\\hashToken(str_repeat('T', 43))]);");
$r = get('/shift-app/s/' . str_repeat('T', 43));
check('スタッフのページが開く', $r['status'] === 200 && str_contains($r['body'], 'テストさんのページ'), "status {$r['status']}");
check('CSS・JSは、プラグインのフォルダのURLから読み込まれる', str_contains($r['body'], '/wp-content/plugins/shift-app-connect/assets/style.css') && str_contains($r['body'], '/wp-content/plugins/shift-app-connect/assets/staff.js'));
check('その CSS・JS は、実際に取得できる', get('/wp-content/plugins/shift-app-connect/assets/style.css')['status'] === 200 && get('/wp-content/plugins/shift-app-connect/assets/staff.js')['status'] === 200);
$o = wp("\$_SERVER['REQUEST_URI'] = '/shift-app/healthz'; register_shutdown_function(function () { echo '#' . implode(',', array_map(fn (\$c) => defined(\$c) ? '1' : '0', ['DONOTCACHEPAGE', 'DONOTCACHEOBJECT', 'DONOTCACHEDB', 'DONOTMINIFY', 'DONOTCDN'])); }); ShiftAppConnect\\Router::maybeHandle();");
check('キャッシュ防止の指示（DONOTCACHEPAGE など5つ）が、実際に定義される', str_contains($o, '#1,1,1,1,1'), $o);
$o = wp("\$_SERVER['REQUEST_URI'] = '/ふつうのページ/'; register_shutdown_function(function () { echo '#' . (defined('DONOTCACHEPAGE') ? '1' : '0'); }); ShiftAppConnect\\Router::maybeHandle(); echo 'passed';");
check('ふつうのページでは、キャッシュを止めない', str_contains($o, 'passed') && str_contains($o, '#0'), $o);

// 管理画面：未ログイン・権限・nonce
$r = get('/wp-admin/options-general.php?page=shiftapp');
check('未ログインでは、管理画面が開けない（ログイン画面へ転送）', in_array($r['status'], [301, 302], true) && str_contains($r['headers'], 'wp-login.php'));

$login = function (string $jar, string $user, string $pw) use ($url): void {
    $ch = curl_init($url . '/wp-login.php');
    curl_setopt_array($ch, [CURLOPT_RETURNTRANSFER => true, CURLOPT_COOKIEJAR => $jar, CURLOPT_COOKIEFILE => $jar]);
    curl_exec($ch);
    curl_close($ch);
    $ch = curl_init($url . '/wp-login.php');
    curl_setopt_array($ch, [CURLOPT_RETURNTRANSFER => true, CURLOPT_POST => true, CURLOPT_COOKIEJAR => $jar, CURLOPT_COOKIEFILE => $jar,
        CURLOPT_POSTFIELDS => http_build_query(['log' => $user, 'pwd' => $pw, 'wp-submit' => 'Log In', 'redirect_to' => $url . '/wp-admin/', 'testcookie' => '1']),
        CURLOPT_HTTPHEADER => ['Cookie: wordpress_test_cookie=WP%20Cookie%20check']]);
    curl_exec($ch);
    curl_close($ch);
};

// 管理者以外のユーザー（購読者）を作る
wp("if (!username_exists('sub1')) { wp_insert_user(['user_login' => 'sub1', 'user_pass' => 'SubPass-Test-123', 'user_email' => 'sub1@example.com', 'role' => 'subscriber']); }");
$subJar = tempnam(sys_get_temp_dir(), 'jar');
$login($subJar, 'sub1', 'SubPass-Test-123');
check('（確認）購読者として、実際にログインできている', get('/wp-admin/profile.php', [CURLOPT_COOKIEFILE => $subJar])['status'] === 200);
$r = get('/wp-admin/options-general.php?page=shiftapp', [CURLOPT_COOKIEFILE => $subJar]);
check('管理者でないユーザー（購読者）は、設定画面を開けない（権限なし）', !str_contains($r['body'], '接続キーを作る') && !str_contains($r['body'], 'シフト作成アプリ連携') && in_array($r['status'], [403, 200, 302], true) && !str_contains($r['body'], 'shiftapp_nonce'), "status {$r['status']}");

$jar = tempnam(sys_get_temp_dir(), 'jar');
$login($jar, 'admin', 'AdminPass-Test-123');
check('（確認）管理者として、実際にログインできている', get('/wp-admin/profile.php', [CURLOPT_COOKIEFILE => $jar])['status'] === 200);
$r = get('/wp-admin/options-general.php?page=shiftapp', [CURLOPT_COOKIEFILE => $jar]);
check('管理者は、設定画面を開ける（URLと接続キーの案内が出る）', $r['status'] === 200 && str_contains($r['body'], 'シフト作成アプリ連携') && str_contains($r['body'], "$url/shift-app"), "status {$r['status']}");
check('設定画面は、キャッシュされない（no-cache）', stripos($r['headers'], 'Cache-Control: no-cache') !== false);
preg_match('/name="shiftapp_nonce" value="([^"]+)"/', $r['body'], $nm);
$nonce = $nm[1] ?? '';
check('設定画面のフォームに、nonce（なりすまし防止）がある', $nonce !== '');

$post = function (array $fields) use ($url, $jar): array {
    $ch = curl_init($url . '/wp-admin/options-general.php?page=shiftapp');
    curl_setopt_array($ch, [CURLOPT_RETURNTRANSFER => true, CURLOPT_HEADER => true, CURLOPT_POST => true, CURLOPT_COOKIEFILE => $jar, CURLOPT_POSTFIELDS => http_build_query($fields), CURLOPT_TIMEOUT => 30]);
    $res = (string) curl_exec($ch);
    $status = (int) curl_getinfo($ch, CURLINFO_RESPONSE_CODE);
    curl_close($ch);
    return ['status' => $status, 'body' => $res];
};
$r = $post(['shiftapp_action' => 'make_key']);
check('nonce なしの操作は、断られる（403）', $r['status'] === 403 || str_contains($r['body'], 'このリンクの有効期限が切れています') || str_contains($r['body'], 'link you followed has expired') || str_contains($r['body'], 'Are you sure'), "status {$r['status']}");
$beforeKey = (string) file_get_contents('/tmp/wp-test-key.txt');
check('nonce なしでは、接続キーは変わらない（古いキーが、まだ使える）', (function () use ($url, $beforeKey) {
    $ch = curl_init($url . '/shift-app/api/v1/connect');
    curl_setopt_array($ch, [CURLOPT_RETURNTRANSFER => true, CURLOPT_POST => true, CURLOPT_HTTPHEADER => ['X-Shift-Key: ' . $beforeKey]]);
    curl_exec($ch);
    $st = curl_getinfo($ch, CURLINFO_RESPONSE_CODE);
    curl_close($ch);
    return $st === 200;
})());
$r = $post(['shiftapp_action' => 'make_key', 'shiftapp_nonce' => 'bad-nonce-value']);
check('まちがった nonce も、断られる', $r['status'] === 403 || str_contains($r['body'], 'expired') || str_contains($r['body'], '有効期限'), "status {$r['status']}");

$r = $post(['shiftapp_action' => 'make_key', 'shiftapp_nonce' => $nonce]);
preg_match('#value="([A-Za-z0-9_-]{43})"[^>]*onclick#', $r['body'], $km);
$newKey = $km[1] ?? '';
check('正しい nonce なら、新しい接続キーが、一度だけ画面に出る', $r['status'] === 200 && strlen($newKey) === 43 && $newKey !== $beforeKey, "status {$r['status']}");
check('古いキーは、すぐに使えなくなる', (function () use ($url, $beforeKey) {
    $ch = curl_init($url . '/shift-app/api/v1/connect');
    curl_setopt_array($ch, [CURLOPT_RETURNTRANSFER => true, CURLOPT_POST => true, CURLOPT_HTTPHEADER => ['X-Shift-Key: ' . $beforeKey]]);
    curl_exec($ch);
    $st = curl_getinfo($ch, CURLINFO_RESPONSE_CODE);
    curl_close($ch);
    return $st === 401;
})());
check('新しいキーで、つながる', (function () use ($url, $newKey) {
    $ch = curl_init($url . '/shift-app/api/v1/connect');
    curl_setopt_array($ch, [CURLOPT_RETURNTRANSFER => true, CURLOPT_POST => true, CURLOPT_HTTPHEADER => ['Authorization: Bearer ' . $newKey]]);
    curl_exec($ch);
    $st = curl_getinfo($ch, CURLINFO_RESPONSE_CODE);
    curl_close($ch);
    return $st === 200;
})());
$r = get('/wp-admin/options-general.php?page=shiftapp', [CURLOPT_COOKIEFILE => $jar]);
check('もう一度画面を開いても、接続キーは表示されない', !str_contains($r['body'], $newKey));
$stored = trim(wp("global \$wpdb; echo \$wpdb->get_var('SELECT key_hash FROM `' . \$wpdb->prefix . 'shiftapp_stores` LIMIT 1');"));
check('保存されているのは、64文字のハッシュで、キーそのものではない', strlen($stored) === 64 && $stored !== $newKey);

// 保存してある内容に、WordPress の他のテーブルを汚していない
$tables = trim(wp("global \$wpdb; echo implode(',', \$wpdb->get_col(\"SHOW TABLES LIKE '{\$wpdb->prefix}shiftapp_%'\"));"));
check('テーブルは、接頭辞つきの6つだけ（wp_shiftapp_*）', count(explode(',', $tables)) === 6 && !str_contains($tables, ',,'), $tables);
$fk = trim(wp("global \$wpdb; echo \$wpdb->get_var(\"SELECT COUNT(*) FROM information_schema.TABLE_CONSTRAINTS WHERE CONSTRAINT_SCHEMA = DATABASE() AND CONSTRAINT_TYPE = 'FOREIGN KEY' AND CONSTRAINT_NAME LIKE '{\$wpdb->prefix}shiftapp_fk_%'\");"));
check('外部キーの名前にも接頭辞がつく（同じDBに複数のサイトがあっても、ぶつからない）', (int) $fk === 6, "件数 $fk");

// 削除ボタン
$r = get('/wp-admin/options-general.php?page=shiftapp', [CURLOPT_COOKIEFILE => $jar]);
preg_match('/name="shiftapp_nonce" value="([^"]+)"/', $r['body'], $nm2);
$r = $post(['shiftapp_action' => 'delete_all', 'shiftapp_nonce' => $nm2[1] ?? '']);
check('「データをすべて消す」で、データが消え、接続キーも無効になる', str_contains($r['body'], 'すべて消しました') && (function () use ($url, $newKey) {
    $ch = curl_init($url . '/shift-app/api/v1/connect');
    curl_setopt_array($ch, [CURLOPT_RETURNTRANSFER => true, CURLOPT_POST => true, CURLOPT_HTTPHEADER => ['X-Shift-Key: ' . $newKey]]);
    curl_exec($ch);
    $st = curl_getinfo($ch, CURLINFO_RESPONSE_CODE);
    curl_close($ch);
    return $st === 401;
})());

// 無効化・削除
echo "== 無効化と削除 ==\n";
wp("ShiftAppConnect\\Admin::makeKey();");
wp("deactivate_plugins('shift-app-connect/shift-app-connect.php');");
$r = get('/shift-app/healthz');
check('プラグインを無効にすると、入口は 404 になり、APIの応答は返らない', $r['status'] === 404 && !str_contains($r['body'], '"ok":true'), "status {$r['status']}");
$left = trim(wp("global \$wpdb; echo count(\$wpdb->get_col(\"SHOW TABLES LIKE '{\$wpdb->prefix}shiftapp_%'\"));"));
check('無効にしただけでは、データは消えない（テーブルが残る）', (int) $left === 6, "残り $left");
$out = wp(<<<'PHP'
define('WP_UNINSTALL_PLUGIN', 'shift-app-connect/shift-app-connect.php');
include WP_PLUGIN_DIR . '/shift-app-connect/uninstall.php';
global $wpdb;
echo count($wpdb->get_col("SHOW TABLES LIKE '{$wpdb->prefix}shiftapp_%'")), '|', var_export(get_option('shiftapp_db_version'), true);
PHP);
check('削除（アンインストール）で、テーブルと設定がすべて消える', trim($out) === '0|false', $out);

echo "\n結果：成功 {$pass}、失敗 {$fail}\n";
exit($fail === 0 ? 0 : 1);
