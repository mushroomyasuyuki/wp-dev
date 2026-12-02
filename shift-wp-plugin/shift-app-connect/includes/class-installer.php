<?php
/**
 * 有効化（テーブルの作成）と、設定の読み込み。
 */

namespace ShiftAppConnect;

if (!defined('ABSPATH')) {
    exit;
}

final class Installer
{
    public const DB_VERSION = '1';
    public const OPTION_VERSION = 'shiftapp_db_version';

    /** 中心部分（core/）を読み込んで、設定（DB・秘密の値・素材の場所）を渡す。 */
    public static function boot(): void
    {
        static $done = false;
        if ($done) {
            return;
        }
        $done = true;
        require_once SHIFTAPP_DIR . 'core/lib.php';
        require_once SHIFTAPP_DIR . 'core/manager_api.php';
        require_once SHIFTAPP_DIR . 'core/staff_pages.php';
        require_once SHIFTAPP_DIR . 'core/dispatch.php';

        global $wpdb;
        \ShiftServer\Config::set([
            'db_factory' => static fn () => new WpDb($wpdb),
            // 接続キーやリンクのハッシュに混ぜる、サイトだけの秘密の値。wp-config.php の AUTH_KEY などから作る。
            // （これらのキーを変えると、接続キーとスタッフのリンクは、すべて作り直しになる）
            'pepper' => hash_hmac('sha256', 'shift-app-connect/v1', wp_salt('auth') . wp_salt('secure_auth')),
            'asset_base' => rtrim(SHIFTAPP_URL, '/') . '/assets',
        ]);
    }

    public static function activate(): void
    {
        if (is_multisite() && is_network_admin()) {
            wp_die('このプラグインは、マルチサイトの「ネットワーク有効化」には対応していません。サイトごとに有効化してください。');
        }
        if (version_compare(PHP_VERSION, '8.1', '<')) {
            wp_die('このプラグインには、PHP 8.1 以上が必要です。');
        }
        self::createTables();
    }

    public static function maybeUpgrade(): void
    {
        if (get_option(self::OPTION_VERSION) !== self::DB_VERSION) {
            self::createTables();
        }
    }

    public static function createTables(): void
    {
        self::boot();
        $sql = file_get_contents(SHIFTAPP_DIR . 'core/schema.sql');
        if ($sql === false) {
            wp_die('schema.sql が読めません。');
        }
        $sql = preg_replace('/^\s*--.*$/m', '', $sql) ?? '';
        $db = \ShiftServer\db();
        foreach (array_filter(array_map('trim', explode(';', $sql))) as $stmt) {
            $db->exec($stmt);
        }
        // 自動で読み込まれる設定にする（サイトのすべてのページで、版の確認のために、毎回データベースに問い合わせないため）
        update_option(self::OPTION_VERSION, self::DB_VERSION, true);
    }

    /** すべてのテーブルと設定を消す（アンインストール、「すべて消す」ボタン）。 */
    public static function dropAll(): void
    {
        global $wpdb;
        $wpdb->query('SET FOREIGN_KEY_CHECKS=0');
        foreach (['availability', 'submissions', 'periods', 'staff', 'stores', 'rate_limits'] as $t) {
            $wpdb->query('DROP TABLE IF EXISTS `' . WpDb::tableName($wpdb, $t) . '`');
        }
        $wpdb->query('SET FOREIGN_KEY_CHECKS=1');
        delete_option(self::OPTION_VERSION);
    }
}
