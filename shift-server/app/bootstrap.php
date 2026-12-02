<?php
declare(strict_types=1);

namespace ShiftServer;

require __DIR__ . '/lib.php';
require __DIR__ . '/manager_api.php';
require __DIR__ . '/staff_pages.php';
require __DIR__ . '/dispatch.php';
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

/** 単体のPHP（さくらのレンタルサーバーに直接置く形）の入口。 */
function run(string $appDir): void
{
    date_default_timezone_set(TZ);
    mb_internal_encoding('UTF-8');
    ini_set('display_errors', '0'); // エラーの詳細を、画面に出さない
    loadConfig($appDir);

    $method = strtoupper((string) ($_SERVER['REQUEST_METHOD'] ?? 'GET'));
    $path = (string) parse_url((string) ($_SERVER['REQUEST_URI'] ?? '/'), PHP_URL_PATH);
    $path = '/' . trim(preg_replace('#/+#', '/', $path) ?? '/', '/');

    // 静的ファイル（CSS・JS）。ふつうは Apache が直接返すが、入口がすべてを受ける環境でも動くようにする。
    if ($method === 'GET' && preg_match('#^/assets/(style\.css|staff\.js)$#', $path, $am)) {
        serveAsset($am[1]);
    }

    dispatch($method, $path, function (string $method, string $path) use ($appDir): void {
        if ($path === '/setup' && in_array($method, ['GET', 'POST'], true)) {
            handleSetup($appDir, $method);
        }
    });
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
