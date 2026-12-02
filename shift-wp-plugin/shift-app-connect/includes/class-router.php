<?php
/**
 * /shift-app/ で始まるアクセスだけを、早い段階で受け取って、中心部分（core/）に渡す。
 * テーマやほかのプラグインの出力を通さないので、軽く、余計なものが混ざらない。
 */

namespace ShiftAppConnect;

if (!defined('ABSPATH')) {
    exit;
}

final class Router
{
    /** @return string|null /api/... や /s/... の形。入口でなければ null。 */
    public static function matchPath(string $requestUri, string $homePath): ?string
    {
        $path = (string) parse_url($requestUri, PHP_URL_PATH);
        $path = '/' . trim((string) preg_replace('#/+#', '/', $path), '/');
        $prefix = rtrim($homePath, '/') . '/' . SHIFTAPP_ROUTE;
        if ($path === $prefix) {
            return '/';
        }
        if (!str_starts_with($path, $prefix . '/')) {
            return null;
        }
        return '/' . trim(substr($path, strlen($prefix)), '/');
    }

    public static function maybeHandle(): void
    {
        $uri = (string) ($_SERVER['REQUEST_URI'] ?? '');
        if ($uri === '' || !str_contains($uri, SHIFTAPP_ROUTE)) {
            return; // ふつうのアクセスは、すぐに通す
        }
        $home = (string) wp_parse_url(home_url(), PHP_URL_PATH);
        $path = self::matchPath($uri, $home);
        if ($path === null) {
            return;
        }

        // キャッシュ系のプラグイン（WP Super Cache、W3 Total Cache、LiteSpeed Cache など）に、保存させない。
        foreach (['DONOTCACHEPAGE', 'DONOTCACHEOBJECT', 'DONOTCACHEDB', 'DONOTMINIFY', 'DONOTCDN'] as $c) {
            if (!defined($c)) {
                define($c, true);
            }
        }
        // 開発用の警告（WP_DEBUG_DISPLAY）が、JSONやHTMLの応答に混ざらないようにする。詳しい内容は、エラーログに残る。
        @ini_set('display_errors', '0');
        Installer::boot();
        $method = strtoupper((string) ($_SERVER['REQUEST_METHOD'] ?? 'GET'));
        \ShiftServer\dispatch($method, $path);
        exit;
    }
}
