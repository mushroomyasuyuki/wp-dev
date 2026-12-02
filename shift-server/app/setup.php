<?php
declare(strict_types=1);

// 初期設定：テーブルを作り、店の「接続キー」を作る。一度だけ使う。
// 終わったら app/.installed ができて、/setup は使えなくなる。config.php の setup_secret も空にしておく。

namespace ShiftServer;

/** schema.sql の内容を実行してテーブルを作る。 */
function createSchema(string $appDir): void
{
    $sql = file_get_contents($appDir . '/schema.sql');
    if ($sql === false) {
        throw new \RuntimeException('schema.sql が読めません');
    }
    $sql = preg_replace('/^\s*--.*$/m', '', $sql) ?? '';
    foreach (array_filter(array_map('trim', explode(';', $sql))) as $stmt) {
        db()->exec($stmt);
    }
}

/** 店を作って、接続キーを返す（キーは、このときだけ見える。保存するのはハッシュだけ）。 */
function createStore(string $name): string
{
    $key = newToken();
    db()->prepare('INSERT INTO stores (name, key_hash, created_at) VALUES (?, ?, ?)')
        ->execute([cleanString($name, 60), hashToken($key), nowSql()]);
    return $key;
}

function handleSetup(string $appDir, string $method): never
{
    $secret = (string) Config::get('setup_secret', '');
    $lock = $appDir . '/.installed';
    if ($secret === '' || strlen($secret) < 32 || is_file($lock)) {
        notFoundPage();
    }
    if (rateLimitedSafe('setup:' . clientIp(), 10, 600)) {
        throw new HttpError(429, '少したってから、もう一度お試しください。', 'rate_limited');
    }
    securityHeaders(true);
    header('Content-Type: text/html; charset=utf-8');
    $form = '<main class="wrap"><h1>初期設定</h1><form method="post" action="/setup" class="card">'
        . '<label class="field">初期設定の合言葉（config.php の setup_secret）<input type="password" name="secret" required autocomplete="off"></label>'
        . '<label class="field">お店の名前<input type="text" name="store" maxlength="60" required></label>'
        . '<button class="btn primary" type="submit">テーブルを作って、接続キーを作る</button></form></main>';
    if ($method === 'GET') {
        echo pageShell('初期設定', $form);
        exit;
    }
    $given = (string) ($_POST['secret'] ?? '');
    $store = cleanString($_POST['store'] ?? '', 60);
    if (!hash_equals($secret, $given) || $store === '') {
        http_response_code(403);
        echo pageShell('初期設定', '<main class="wrap"><p class="warn">合言葉か、お店の名前がちがいます。</p></main>' . $form);
        exit;
    }
    createSchema($appDir);
    $key = createStore($store);
    file_put_contents($lock, 'installed ' . nowSql() . "\n");
    echo pageShell('初期設定の完了', '<main class="wrap"><h1>できました</h1><section class="card">'
        . '<p>これが、アプリに入れる<b>接続キー</b>です。<b>この画面でしか見られません</b>。コピーして、アプリの設定に貼り付けてください。</p>'
        . '<p class="key" id="key">' . h($key) . '</p>'
        . '<p class="warn">このキーを知っている人は、お店のデータを操作できます。他の人には見せないでください。</p>'
        . '<p class="muted">このあと、<b>app/config.php の setup_secret を空にして</b>、public/ にある setup 関連の設定を確認してください。</p></section></main>');
    exit;
}

/** テーブルがまだないときでも使える回数制限（失敗しても、制限なしで進む）。 */
function rateLimitedSafe(string $key, int $limit, int $window): bool
{
    try {
        return rateLimited($key, $limit, $window);
    } catch (\Throwable) {
        return false;
    }
}
