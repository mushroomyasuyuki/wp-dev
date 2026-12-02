<?php
declare(strict_types=1);

namespace ShiftServer;

require __DIR__ . '/lib.php';
require __DIR__ . '/manager_api.php';
require __DIR__ . '/staff_pages.php';
require __DIR__ . '/setup.php';

/** 設定ファイルを読み込む。ないとき・足りないときは、安全のため動かさない。 */
function loadConfig(string $appDir): void
{
    $file = $appDir . '/config.php';
    if (!is_file($file)) {
        http_response_code(503);
        echo 'not configured';
        exit;
    }
    $cfg = require $file;
    if (!is_array($cfg) || !isset($cfg['db_dsn'], $cfg['pepper']) || strlen((string) $cfg['pepper']) < 32) {
        http_response_code(503);
        echo 'bad configuration';
        exit;
    }
    Config::set($cfg);
}

function run(string $appDir): void
{
    date_default_timezone_set(TZ);
    mb_internal_encoding('UTF-8');
    ini_set('display_errors', '0'); // エラーの詳細を、画面に出さない
    loadConfig($appDir);

    $method = strtoupper((string) ($_SERVER['REQUEST_METHOD'] ?? 'GET'));
    $path = (string) parse_url((string) ($_SERVER['REQUEST_URI'] ?? '/'), PHP_URL_PATH);
    $path = '/' . trim(preg_replace('#/+#', '/', $path) ?? '/', '/');
    $isApi = str_starts_with($path, '/api/') || ($method === 'POST' && str_starts_with($path, '/s/'));

    // 静的ファイル（CSS・JS）。ふつうは Apache が直接返すが、入口がすべてを受ける環境でも動くようにする。
    if ($method === 'GET' && preg_match('#^/assets/(style\.css|staff\.js)$#', $path, $am)) {
        serveAsset($am[1]);
    }

    try {
        if ($path === '/healthz' && $method === 'GET') {
            json(200, ['ok' => true]);
        }
        if (str_starts_with($path, '/api/')) {
            if (!in_array($method, ['GET', 'POST', 'PUT', 'DELETE'], true)) {
                throw new HttpError(405, '使えない操作です。', 'method_not_allowed');
            }
            handleManager($method, $path);
        }
        if (preg_match('#^/s/([A-Za-z0-9_-]{1,64})$#', $path, $m) && $method === 'GET') {
            handleStaffPage($m[1]);
        }
        if (preg_match('#^/s/([A-Za-z0-9_-]{1,64})/availability$#', $path, $m) && $method === 'POST') {
            handleStaffSubmit($m[1]);
        }
        if ($path === '/setup' && in_array($method, ['GET', 'POST'], true)) {
            handleSetup($appDir, $method);
        }
        throw new HttpError(404, '見つかりません。', 'not_found');
    } catch (HttpError $e) {
        if ($isApi) {
            json($e->status, ['ok' => false, 'error' => $e->errorCode, 'message' => $e->getMessage()]);
        }
        if ($e->status === 404) {
            notFoundPage();
        }
        http_response_code($e->status);
        securityHeaders(true);
        header('Content-Type: text/html; charset=utf-8');
        echo pageShell('エラー', '<main class="wrap"><p>' . h($e->getMessage()) . '</p></main>');
    } catch (\Throwable $e) {
        error_log('[shift-server] ' . get_class($e) . ': ' . $e->getMessage() . ' @' . $e->getFile() . ':' . $e->getLine());
        if ($isApi) {
            json(500, ['ok' => false, 'error' => 'server_error', 'message' => 'サーバーでエラーが起きました。']);
        }
        http_response_code(500);
        securityHeaders(true);
        header('Content-Type: text/html; charset=utf-8');
        echo pageShell('エラー', '<main class="wrap"><p>エラーが起きました。少したってから、もう一度お試しください。</p></main>');
    }
}

/** 決まった2つの静的ファイルだけを返す（パスの指定を受け付けない）。 */
function serveAsset(string $name): never
{
    $types = ['style.css' => 'text/css; charset=utf-8', 'staff.js' => 'application/javascript; charset=utf-8'];
    $file = dirname(__DIR__) . '/public/assets/' . $name;
    if (!isset($types[$name]) || !is_file($file)) {
        // 本番では app/ と public/ の場所が離れるため、見つからなければ 404 にして Apache に任せる。
        http_response_code(404);
        exit;
    }
    header('Content-Type: ' . $types[$name]);
    header('X-Content-Type-Options: nosniff');
    header('Cache-Control: public, max-age=3600');
    readfile($file);
    exit;
}
