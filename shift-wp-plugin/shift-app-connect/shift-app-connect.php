<?php
/**
 * Plugin Name:       シフト作成アプリ連携
 * Plugin URI:        https://example.com/
 * Description:       シフト作成アプリ（Android）と連携して、スタッフが自分のスマホ（アプリなし）で、希望の入力と確定シフトの閲覧をできるようにするプラグイン。
 * Version:           0.1.0
 * Requires at least: 6.0
 * Requires PHP:      8.1
 * Author:            Your Company
 * License:           GPLv2 or later
 * Text Domain:       shift-app-connect
 *
 * しくみ：このプラグインは、WordPress のテーマやほかのプラグインを通さずに、/shift-app/ で始まるアクセスだけを、
 * 早い段階で受け取って処理する（shift-server と同じ中心部分 core/ を使う）。
 *   /shift-app/api/v1/...   アプリが使うAPI（接続キーで認証）
 *   /shift-app/s/{トークン}  スタッフのページ（専用リンク）
 */

if (!defined('ABSPATH')) {
    exit;
}

define('SHIFTAPP_VERSION', '0.1.0');
define('SHIFTAPP_DIR', plugin_dir_path(__FILE__));
define('SHIFTAPP_URL', plugin_dir_url(__FILE__));
define('SHIFTAPP_ROUTE', 'shift-app'); // サイトのURLの後ろにつく入口の名前

require_once SHIFTAPP_DIR . 'includes/class-wpdb-adapter.php';
require_once SHIFTAPP_DIR . 'includes/class-installer.php';
require_once SHIFTAPP_DIR . 'includes/class-router.php';
require_once SHIFTAPP_DIR . 'includes/class-admin.php';

register_activation_hook(__FILE__, ['ShiftAppConnect\\Installer', 'activate']);

// できるだけ早く、/shift-app/ のアクセスを受け取る。それ以外のアクセスには、何も影響しない。
add_action('plugins_loaded', ['ShiftAppConnect\\Router', 'maybeHandle'], 1);
add_action('plugins_loaded', ['ShiftAppConnect\\Installer', 'maybeUpgrade'], 2);

if (is_admin()) {
    ShiftAppConnect\Admin::register();
}
