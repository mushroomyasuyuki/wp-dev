<?php
declare(strict_types=1);

// 振り分け。単体のPHP（bootstrap.php）も、WordPress のプラグインも、このファイルをそのまま使う。

namespace ShiftServer;

/**
 * 振り分けと、エラーの処理。単体のPHPも、WordPress のプラグインも、ここを使う。
 * $path は、入口（/shift-app など）の分を取り除いた、/api/... や /s/... の形。
 *
 * @param (callable(string,string,bool&):void)|null $extra 追加の道（単体のPHPの /setup など）。処理したら、その中で exit する。
 */
function dispatch(string $method, string $path, ?callable $extra = null): void
{
    $isApi = str_starts_with($path, '/api/') || ($method === 'POST' && str_starts_with($path, '/s/')) || ($method === 'GET' && str_ends_with($path, '/punch')) || ($method === 'POST' && str_starts_with($path, '/q/'));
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
        if (preg_match('#^/s/([A-Za-z0-9_-]{1,64})/punch$#', $path, $m)) {
            if ($method === 'POST') {
                handleStaffPunch($m[1]);
            }
            if ($method === 'GET') {
                handleStaffPunchState($m[1]);
            }
        }
        if (preg_match('#^/q/([A-Za-z0-9_-]{1,64})/punch$#', $path, $m) && $method === 'POST') {
            handleQrPunch($m[1]);
        }
        if (preg_match('#^/q/([A-Za-z0-9_-]{1,64})$#', $path, $m) && $method === 'GET') {
            handleQrPage($m[1]);
        }
        if ($extra !== null) {
            $extra($method, $path, $isApi);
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
