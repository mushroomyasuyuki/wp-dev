<?php
/**
 * プラグインを削除したときに、預かっているデータ（テーブルと設定）をすべて消す。
 */

if (!defined('WP_UNINSTALL_PLUGIN')) {
    exit;
}

global $wpdb;
$wpdb->query('SET FOREIGN_KEY_CHECKS=0');
foreach (['availability', 'submissions', 'periods', 'staff', 'stores', 'rate_limits'] as $t) {
    $wpdb->query('DROP TABLE IF EXISTS `' . $wpdb->prefix . 'shiftapp_' . $t . '`');
}
$wpdb->query('SET FOREIGN_KEY_CHECKS=1');
delete_option('shiftapp_db_version');
